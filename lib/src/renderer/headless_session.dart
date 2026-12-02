import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

import '../compiler/bootstrap_generator.dart';
import '../compiler/flutter_toolchain.dart';
import '../compiler/resident_compiler.dart';
import '../devices/device_specs.dart';
import '../discovery/preview_locator.dart';
import '../discovery/project_scanner.dart';
import '../server/daemon_state.dart';

/// Manages a resident `flutter_tester` headless process and its Dart VM Service
/// connection + embedded loopback harness HTTP server.
class HeadlessSession {
  HeadlessSession({
    required this.toolchain,
    required this.packageConfigPath,
  });

  final FlutterToolchain toolchain;
  final String packageConfigPath;

  Process? _process;
  VmService? _vmService;
  int? _harnessPort;
  final HttpClient _http = HttpClient();
  final List<String> _recentLogs = [];

  bool get isRunning => _process != null && _harnessPort != null;

  /// Boots `flutter_tester` running [dillPath] and waits for both the VM Service
  /// URI and the embedded `PREVUE_HARNESS_PORT:<port>` announcement.
  Future<void> start(String dillPath) async {
    await stop();

    final harnessReady = Completer<int>();
    final vmServiceReady = Completer<Uri>();

    final args = <String>[
      '--non-interactive',
      '--run-forever',
      '--enable-checked-mode',
      '--verify-entry-points',
      '--enable-software-rendering',
      '--skia-deterministic-rendering',
      '--vm-service-port=0',
      '--disable-service-auth-codes',
      '--disable-vm-service-publication',
      '--icu-data-file-path=${toolchain.icudtlDat}',
      '--packages=$packageConfigPath',
      dillPath,
    ];

    final proc = await Process.start(toolchain.flutterTester, args);
    _process = proc;

    final vmRegex = RegExp(r'listening on (http://[^\s]+)');
    final portRegex = RegExp(r'PREVUE_HARNESS_PORT:(\d+)');

    void handleLine(String line) {
      _recentLogs.add(line);
      if (_recentLogs.length > 200) _recentLogs.removeAt(0);

      final vmMatch = vmRegex.firstMatch(line);
      if (vmMatch != null && !vmServiceReady.isCompleted) {
        vmServiceReady.complete(Uri.parse(vmMatch.group(1)!));
      }
      final portMatch = portRegex.firstMatch(line);
      if (portMatch != null && !harnessReady.isCompleted) {
        harnessReady.complete(int.parse(portMatch.group(1)!));
      }
    }

    proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(handleLine);
    proc.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(handleLine);

    unawaited(
      proc.exitCode.then((code) {
        final msg =
            'flutter_tester exited ($code): ${_recentLogs.take(20).join('\n')}';
        if (!harnessReady.isCompleted) {
          harnessReady.completeError(StateError(msg));
        }
        if (!vmServiceReady.isCompleted) {
          vmServiceReady.completeError(StateError(msg));
        }
        _process = null;
        _harnessPort = null;
      }),
    );

    _harnessPort = await harnessReady.future.timeout(
      const Duration(seconds: 30),
    );
    final httpVmUri = await vmServiceReady.future.timeout(
      const Duration(seconds: 30),
    );
    final wsUri = httpVmUri
        .replace(
          scheme: 'ws',
          path: httpVmUri.path.endsWith('/')
              ? '${httpVmUri.path}ws'
              : '${httpVmUri.path}/ws',
        )
        .toString();
    _vmService = await vmServiceConnectUri(wsUri);
  }

  /// Hot-reloads an incremental `.dill` file into the running VM isolate and
  /// reassembles the Flutter widget tree.
  Future<({bool ok, String? error})> reloadSources(
    String incrementalDillPath,
  ) async {
    final vm = _vmService;
    if (vm == null) {
      return (ok: false, error: 'VM Service not connected');
    }
    try {
      final vmInfo = await vm.getVM();
      final isolates = vmInfo.isolates ?? const <IsolateRef>[];
      if (isolates.isEmpty) {
        return (ok: false, error: 'No active Dart isolates in flutter_tester');
      }
      final report = await vm.reloadSources(
        isolates.first.id!,
        pause: false,
        rootLibUri: Uri.file(incrementalDillPath).toString(),
      );
      final details = report.json?['details'];
      if (report.success != true) {
        return (
          ok: false,
          error: 'VM reloadSources rejected: ${report.json}',
        );
      }
      if (details is Map && (details['loadedLibraryCount'] as num?) == 0) {
        return (
          ok: false,
          error: 'VM reloadSources loaded 0 libraries ($incrementalDillPath): ${report.json}',
        );
      }
      await postJson('/reassemble', const {});
      return (ok: true, error: null);
    } catch (e) {
      return (ok: false, error: e.toString());
    }
  }

  /// Calls a JSON endpoint on the embedded harness inside `flutter_tester`.
  Future<(int, Map<String, Object?>)> postJson(
    String path,
    Map<String, Object?> body,
  ) async {
    final port = _harnessPort;
    if (port == null) {
      throw StateError('flutter_tester harness port not active');
    }
    final req = await _http.post('127.0.0.1', port, path);
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(body));
    final res = await req.close();
    final text = await utf8.decoder.bind(res).join();
    final parsed = text.trim().isEmpty
        ? <String, Object?>{}
        : jsonDecode(text) as Map<String, Object?>;
    return (res.statusCode, parsed);
  }

  Future<void> stop() async {
    await _vmService?.dispose();
    _vmService = null;
    _harnessPort = null;
    final proc = _process;
    _process = null;
    proc?.kill(ProcessSignal.sigkill);
  }

  Future<void> dispose() async {
    await stop();
    _http.close(force: true);
  }
}

/// Real `PreviewRenderBackend` powered by `ResidentCompiler` (`frontend_server`)
/// and `HeadlessSession` (`flutter_tester`).
class FlutterRenderBackend implements PreviewRenderBackend {
  FlutterRenderBackend({
    required this.toolchain,
    required this.project,
    required this.workspaceDir,
    PreviewLocator? locator,
  }) : _locator = locator ?? PreviewLocator();

  final FlutterToolchain toolchain;
  final ProjectInfo project;
  final Directory workspaceDir;
  final PreviewLocator _locator;

  ResidentCompiler? _compiler;
  HeadlessSession? _session;

  String get _bootstrapFilePath => p.join(workspaceDir.path, 'main_preview.dart');
  String get _outputDillPath => p.join(workspaceDir.path, 'main_preview.dill');

  final Map<String, List<PreviewDefinition>> _registeredByFile = {};
  List<PreviewDefinition> _lastAllPreviews = [];

  @override
  Future<RenderCardOutcome> renderPreview({
    required PreviewDefinition preview,
    required String imagePath,
    required String treePath,
    required double widthDp,
    required double heightDp,
    required double pixelRatio,
    InsetEdges? padding,
    bool showSystemUi = false,
    String lookBar = 'aosp',
  }) async {
    final ensured = await _ensureCompiledAndRunning(preview.filePath);
    if (!ensured.ok) {
      return RenderCardOutcome(
        ok: false,
        failure: 'COMPILE',
        message: ensured.message,
      );
    }

    final (status, res) = await _session!.postJson('/render', {
      'previewId': preview.id,
      'imagePath': imagePath,
      'treePath': treePath,
      'widthDp': widthDp,
      'heightDp': heightDp,
      'pixelRatio': pixelRatio,
      if (padding != null) 'padding': padding.toJson(),
      'showSystemUi': showSystemUi,
      'lookBar': lookBar,
    });

    if (status != 200 || res['ok'] != true) {
      return RenderCardOutcome(
        ok: false,
        failure: (res['failure'] as String?) ?? 'EXCEPTION',
        message: (res['message'] ?? res['error'])?.toString(),
      );
    }

    return RenderCardOutcome(
      ok: true,
      widthPx: (res['width'] as num).toInt(),
      heightPx: (res['height'] as num).toInt(),
      renderMs: (res['renderMs'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  Future<ReloadOutcome> reloadFile({
    required String filePath,
    required List<PreviewDefinition> previews,
  }) async {
    final normalized = p.normalize(filePath);
    final prevIds = (_registeredByFile[normalized] ?? const <PreviewDefinition>[])
        .map((e) => '${e.id}:${e.symbolName}')
        .toList();
    final newIds = previews.map((e) => '${e.id}:${e.symbolName}').toList();
    final registryChanged = prevIds.join(',') != newIds.join(',');

    if (previews.isNotEmpty) {
      _registeredByFile[normalized] = previews;
    }

    final compiler = _compiler;
    final session = _session;
    if (compiler == null || session == null || !session.isRunning) {
      final boot = await _ensureCompiledAndRunning(normalized);
      return ReloadOutcome(
        ok: boot.ok,
        compileMs: boot.compileMs,
        failure: boot.ok ? null : 'COMPILE',
        message: boot.message,
      );
    }

    final invalidated = <String>[..._invalidatedUrisFor(normalized)];
    if (registryChanged || !_registeredByFile.containsKey(normalized)) {
      await _writeBootstrap();
      invalidated.add(_bootstrapFilePath);
    }

    final compileOut = await compiler.recompile(
      mainDartPath: _bootstrapFilePath,
      invalidatedFiles: invalidated,
    );
    if (!compileOut.ok || compileOut.dillPath == null) {
      return ReloadOutcome(
        ok: false,
        compileMs: compileOut.compileMs,
        failure: 'COMPILE',
        message: compileOut.errorMessage ?? 'Compilation failed',
      );
    }

    final vmReload = await session.reloadSources(compileOut.dillPath!);
    if (!vmReload.ok) {
      return ReloadOutcome(
        ok: false,
        compileMs: compileOut.compileMs,
        failure: 'LINKAGE',
        message: vmReload.error,
      );
    }

    return ReloadOutcome(ok: true, compileMs: compileOut.compileMs);
  }

  @override
  Future<InteractionOutcome> touch({
    required String previewId,
    required String filePath,
    required String imagePath,
    required String treePath,
    required double widthDp,
    required double heightDp,
    required double pixelRatio,
    String? at,
    int? x,
    int? y,
  }) async {
    final (status, res) = await _session!.postJson('/touch', {
      'previewId': previewId,
      'imagePath': imagePath,
      'treePath': treePath,
      if (at != null) 'at': at,
      if (x != null) 'x': x,
      if (y != null) 'y': y,
    });
    return _interactionFromResponse(status, res);
  }

  @override
  Future<InteractionOutcome> scroll({
    required String previewId,
    required String filePath,
    required String imagePath,
    required String treePath,
    required double widthDp,
    required double heightDp,
    required double pixelRatio,
    double? screens,
    bool horizontal = false,
    String? at,
    String? until,
  }) async {
    final (status, res) = await _session!.postJson('/scroll', {
      'previewId': previewId,
      'imagePath': imagePath,
      'treePath': treePath,
      if (screens != null) 'screens': screens,
      'horizontal': horizontal,
      if (at != null) 'at': at,
      if (until != null) 'until': until,
    });
    return _interactionFromResponse(status, res);
  }

  @override
  Future<InteractionOutcome> type({
    required String previewId,
    required String filePath,
    required String imagePath,
    required String treePath,
    required double widthDp,
    required double heightDp,
    required double pixelRatio,
    required String text,
  }) async {
    final (status, res) = await _session!.postJson('/type', {
      'previewId': previewId,
      'imagePath': imagePath,
      'treePath': treePath,
      'text': text,
    });
    return _interactionFromResponse(status, res);
  }

  InteractionOutcome _interactionFromResponse(
    int status,
    Map<String, Object?> res,
  ) {
    if (status == 409 && res['need'] == 'choose') {
      return InteractionOutcome(
        ok: false,
        needChoose: true,
        message: res['error']?.toString(),
        matches: res['matches'] as List<Object?>?,
      );
    }
    if (status != 200 || res['ok'] != true) {
      return InteractionOutcome(
        ok: false,
        failure: res['failure'] as String?,
        message: (res['error'] ?? res['message'])?.toString(),
      );
    }
    final extra = <String, Object?>{};
    for (final key in [
      'moved',
      'container',
      'appeared',
      'disappeared',
      'passed',
      'found',
    ]) {
      if (res.containsKey(key)) extra[key] = res[key];
    }
    return InteractionOutcome(
      ok: true,
      widthPx: (res['width'] as num).toInt(),
      heightPx: (res['height'] as num).toInt(),
      renderMs: (res['renderMs'] as num?)?.toInt() ?? 0,
      aim: res['at'] as Map<String, Object?>?,
      extra: extra,
    );
  }

  Future<({bool ok, int compileMs, String? message})> _ensureCompiledAndRunning(
    String targetFilePath,
  ) async {
    final normalized = p.normalize(targetFilePath);
    final fileAlreadyRegistered = _registeredByFile.containsKey(normalized);

    if (!fileAlreadyRegistered) {
      final discovered = _locator.locateInFile(normalized);
      _registeredByFile[normalized] = discovered;
    }

    if (_compiler != null && _session != null && _session!.isRunning) {
      if (fileAlreadyRegistered) {
        return (ok: true, compileMs: 0, message: null);
      }
      // A newly opened file needs to be added to main_preview.dart and reloaded.
      await _writeBootstrap();
      final out = await _compiler!.recompile(
        mainDartPath: _bootstrapFilePath,
        invalidatedFiles: [_bootstrapFilePath, normalized],
      );
      if (!out.ok || out.dillPath == null) {
        return (
          ok: false,
          compileMs: out.compileMs,
          message: out.errorMessage ?? 'Compilation failed',
        );
      }
      final reload = await _session!.reloadSources(out.dillPath!);
      return (
        ok: reload.ok,
        compileMs: out.compileMs,
        message: reload.error,
      );
    }

    await _writeBootstrap();
    _compiler ??= ResidentCompiler(
      toolchain: toolchain,
      outputDillPath: _outputDillPath,
      packageConfigPath: project.packageConfigPath,
    );
    final compileOut = await _compiler!.compile(_bootstrapFilePath);
    if (!compileOut.ok || compileOut.dillPath == null) {
      return (
        ok: false,
        compileMs: compileOut.compileMs,
        message: compileOut.errorMessage ?? 'Initial compile failed',
      );
    }

    _session ??= HeadlessSession(
      toolchain: toolchain,
      packageConfigPath: project.packageConfigPath,
    );
    await _session!.start(compileOut.dillPath!);
    return (ok: true, compileMs: compileOut.compileMs, message: null);
  }

  Future<void> _writeBootstrap() async {
    _lastAllPreviews = _registeredByFile.values.expand((e) => e).toList();
    final source = BootstrapGenerator.generate(
      projectRoot: project.rootPath,
      previews: _lastAllPreviews,
      flutterRoot: toolchain.flutterRoot,
    );
    final file = File(_bootstrapFilePath);
    await file.parent.create(recursive: true);
    await file.writeAsString(source, flush: true);
  }

  List<String> _invalidatedUrisFor(String filePath) {
    final uris = <String>{Uri.file(filePath).toString()};
    final file = File(filePath);
    if (file.existsSync()) {
      uris.add(Uri.file(file.resolveSymbolicLinksSync()).toString());
    }
    final libRoot = p.canonicalize(p.join(project.rootPath, 'lib'));
    final canonicalFile = p.canonicalize(filePath);
    if (p.isWithin(libRoot, canonicalFile)) {
      final rel = p.relative(canonicalFile, from: libRoot).replaceAll('\\', '/');
      uris.add('package:${project.packageName}/$rel');
    }
    return uris.toList();
  }

  @override
  Future<void> dispose() async {
    await _session?.dispose();
    await _compiler?.dispose();
  }
}
