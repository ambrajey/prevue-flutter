import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show max;

import 'package:path/path.dart' as p;
import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

import '../compiler/asset_layout.dart';
import '../compiler/bootstrap_generator.dart';
import '../compiler/flutter_toolchain.dart';
import '../compiler/resident_compiler.dart';
import '../discovery/preview_locator.dart';
import '../discovery/project_scanner.dart';
import '../server/daemon_state.dart';

/// Manages a resident `flutter_tester` headless process and its Dart VM Service
/// connection + embedded loopback harness HTTP server.
class HeadlessSession {
  HeadlessSession({
    required this.toolchain,
    required this.packageConfigPath,
    required this.assetsDir,
    this.onLog,
  });

  final FlutterToolchain toolchain;
  final String packageConfigPath;
  final String assetsDir;
  final void Function(String line)? onLog;

  Process? _process;
  Future<void> _outputClosed = Future<void>.value();
  VmService? _vmService;
  int? _harnessPort;
  final HttpClient _http = HttpClient();
  final List<String> _recentLogs = [];

  bool get isRunning => _process != null && _harnessPort != null;

  /// The last engine output, which names the error that stopped the engine.
  String get logTail =>
      _recentLogs.skip(max(0, _recentLogs.length - 20)).join('\n');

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
      '--flutter-assets-dir=$assetsDir',
      dillPath,
    ];

    final proc = await Process.start(toolchain.flutterTester, args);
    _process = proc;

    final vmRegex = RegExp(r'listening on (http://[^\s]+)');
    final portRegex = RegExp(r'PREVUE_HARNESS_PORT:(\d+)');

    _recentLogs.clear();
    void handleLine(String line) {
      onLog?.call(line);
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

    _outputClosed = Future.wait([
      for (final stream in [proc.stdout, proc.stderr])
        stream
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .forEach(handleLine),
    ]);

    unawaited(
      proc.exitCode.then((code) {
        final msg = 'flutter_tester exited ($code): $logTail';
        if (!harnessReady.isCompleted) {
          harnessReady.completeError(StateError(msg));
        }
        if (!vmServiceReady.isCompleted) {
          vmServiceReady.completeError(StateError(msg));
        }
        // A restart can start the next process before this one reports its exit.
        if (identical(_process, proc)) {
          _process = null;
          _harnessPort = null;
        }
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
    final proc = _process;
    _process = null;
    _harnessPort = null;
    proc?.kill(ProcessSignal.sigkill);
    await _outputClosed;
    await _vmService?.dispose();
    _vmService = null;
  }

  Future<void> dispose() async {
    await stop();
    _http.close(force: true);
  }
}

typedef _SyncResult = ({bool ok, int compileMs, String? message});

/// Real `PreviewRenderBackend` powered by `ResidentCompiler` (`frontend_server`)
/// and `HeadlessSession` (`flutter_tester`).
class FlutterRenderBackend implements PreviewRenderBackend {
  FlutterRenderBackend({
    required this.toolchain,
    required this.project,
    required this.workspaceDir,
    this.harnessTimeout = const Duration(seconds: 30),
    this.onEngineLog,
    PreviewLocator? locator,
  }) : _locator = locator ?? PreviewLocator();

  final FlutterToolchain toolchain;
  final ProjectInfo project;
  final Directory workspaceDir;

  /// How long one harness call can take before the engine counts as hung.
  final Duration harnessTimeout;
  final void Function(String line)? onEngineLog;
  final PreviewLocator _locator;

  ResidentCompiler? _compiler;
  HeadlessSession? _session;
  late final _assets = AssetLayout(
    project: project,
    directory: Directory(p.join(workspaceDir.path, 'flutter_assets')),
  );

  String get _bootstrapFilePath => p.join(workspaceDir.path, 'main_preview.dart');
  String get _outputDillPath => p.join(workspaceDir.path, 'main_preview.dill');

  final Map<String, List<PreviewDefinition>> _registeredByFile = {};
  String? _bootstrapSource;

  /// Changed files that the running engine does not have. They stay here until a
  /// reload succeeds, because `frontend_server` forgets them after a rejection.
  final Set<String> _dirtyFiles = {};

  @override
  Future<RenderCardOutcome> renderPreview(RenderTarget target) async {
    final ensured = await _ensureRegistered(target.preview.filePath);
    if (!ensured.ok) {
      return RenderCardOutcome(
        ok: false,
        failure: 'COMPILE',
        message: ensured.message,
      );
    }

    final res = await _callHarness('/render', target.toJson());
    return RenderCardOutcome(
      ok: res['ok'] == true,
      hasImage: res['width'] != null,
      widthPx: (res['width'] as num?)?.toInt() ?? 0,
      heightPx: (res['height'] as num?)?.toInt() ?? 0,
      renderMs: (res['renderMs'] as num?)?.toInt() ?? 0,
      failure: res['ok'] == true
          ? null
          : (res['failure'] as String?) ?? 'EXCEPTION',
      message: (res['message'] ?? res['error'])?.toString(),
      warnings: _warningsFrom(res),
      settled: res['settled'] != false,
    );
  }

  List<Map<String, Object?>> _warningsFrom(Map<String, Object?> res) =>
      (res['warnings'] as List<Object?>? ?? const [])
          .cast<Map<String, Object?>>();

  @override
  Future<ReloadOutcome> reloadFiles(
    Map<String, List<PreviewDefinition>> previewsByFile,
  ) async {
    for (final MapEntry(key: path, value: previews) in previewsByFile.entries) {
      final file = p.normalize(path);
      _dirtyFiles.add(file);
      if (!_registeredByFile.containsKey(file)) continue;
      if (previews.isEmpty) {
        _registeredByFile.remove(file);
      } else {
        _registeredByFile[file] = previews;
      }
    }
    final synced = await _syncEngine();
    return ReloadOutcome(
      ok: synced.ok,
      compileMs: synced.compileMs,
      failure: synced.ok ? null : 'COMPILE',
      message: synced.message,
    );
  }

  @override
  Future<InteractionOutcome> touch(
    RenderTarget target, {
    String? at,
    int? x,
    int? y,
  }) => _interact('/touch', target, {
    if (at != null) 'at': at,
    if (x != null) 'x': x,
    if (y != null) 'y': y,
  });

  @override
  Future<InteractionOutcome> scroll(
    RenderTarget target, {
    double? screens,
    bool horizontal = false,
    String? at,
    String? until,
  }) => _interact('/scroll', target, {
    if (screens != null) 'screens': screens,
    'horizontal': horizontal,
    if (at != null) 'at': at,
    if (until != null) 'until': until,
  });

  @override
  Future<InteractionOutcome> type(RenderTarget target, {required String text}) =>
      _interact('/type', target, {'text': text});

  Future<InteractionOutcome> _interact(
    String path,
    RenderTarget target,
    Map<String, Object?> gesture,
  ) async {
    final ensured = await _ensureRegistered(target.preview.filePath);
    if (!ensured.ok) {
      return InteractionOutcome(
        ok: false,
        failure: 'COMPILE',
        message: ensured.message,
      );
    }
    return _interactionFromResponse(
      await _callHarness(path, {...target.toJson(), ...gesture}),
    );
  }

  /// Calls the harness. A dead or hung engine becomes a failed response, and the
  /// next render starts a new engine.
  Future<Map<String, Object?>> _callHarness(
    String path,
    Map<String, Object?> body,
  ) async {
    final session = _session;
    if (session == null) return _engineFailure('ENGINE_CRASH', 'No engine runs');
    try {
      final (_, res) = await session
          .postJson(path, body)
          .timeout(harnessTimeout);
      return res;
    } on TimeoutException {
      await session.stop();
      return _engineFailure(
        'TIMEOUT',
        'The preview gave no answer in ${harnessTimeout.inSeconds} s. '
            'Look for an endless loop in build().',
      );
    } on IOException catch (e) {
      await session.stop();
      return _engineFailure('ENGINE_CRASH', '$e\n${session.logTail}');
    } on StateError catch (e) {
      return _engineFailure('ENGINE_CRASH', '${e.message}\n${session.logTail}');
    }
  }

  Map<String, Object?> _engineFailure(String failure, String message) =>
      {'ok': false, 'failure': failure, 'message': message};

  InteractionOutcome _interactionFromResponse(Map<String, Object?> res) {
    if (res['need'] == 'choose') {
      return InteractionOutcome(
        ok: false,
        needChoose: true,
        message: res['error']?.toString(),
        matches: res['matches'] as List<Object?>?,
      );
    }
    if (res['width'] == null) {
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
      ok: res['ok'] == true,
      hasImage: true,
      failure: res['failure'] as String?,
      message: res['message'] as String?,
      warnings: _warningsFrom(res),
      settled: res['settled'] != false,
      widthPx: (res['width'] as num).toInt(),
      heightPx: (res['height'] as num).toInt(),
      renderMs: (res['renderMs'] as num?)?.toInt() ?? 0,
      remounted: res['remounted'] == true,
      aim: res['at'] as Map<String, Object?>?,
      extra: extra,
    );
  }

  /// Makes the engine run the current sources, with the previews of [filePath]
  /// registered. Does nothing when the engine already has them.
  Future<_SyncResult> _ensureRegistered(String filePath) async {
    final file = p.normalize(filePath);
    final isNew = !_registeredByFile.containsKey(file);
    final assetsChanged = _assets.refresh();
    if (assetsChanged) await _session?.stop();
    if (isNew) {
      _registeredByFile[file] = _locator.locateInFile(file);
    } else if (_dirtyFiles.isEmpty && (_session?.isRunning ?? false)) {
      return (ok: true, compileMs: 0, message: null);
    }

    var synced = await _syncEngine();
    if (!synced.ok && _registeredByFile.length > 1) {
      // Another open file can be the broken one. It registers again when shown.
      _registeredByFile.removeWhere((path, _) => path != file);
      synced = await _syncEngine();
    }
    if (!synced.ok && isNew) _registeredByFile.remove(file);
    return synced;
  }

  Future<_SyncResult> _syncEngine() async {
    await _writeBootstrap();
    final compiler = _compiler ??= ResidentCompiler(
      toolchain: toolchain,
      outputDillPath: _outputDillPath,
      packageConfigPath: project.packageConfigPath,
    );
    final session = _session ??= HeadlessSession(
      toolchain: toolchain,
      packageConfigPath: project.packageConfigPath,
      assetsDir: _assets.directory.path,
      onLog: onEngineLog,
    );

    if (session.isRunning) {
      final out = await compiler.recompile(
        mainDartPath: _bootstrapFilePath,
        invalidatedFiles: [
          for (final file in _dirtyFiles) ..._invalidatedUrisFor(file),
        ],
      );
      if (!out.ok || out.dillPath == null) return _compileFailure(out);
      final reload = await session
          .reloadSources(out.dillPath!)
          .timeout(
            harnessTimeout,
            onTimeout: () => (ok: false, error: 'Hot reload timed out'),
          );
      if (reload.ok) {
        _dirtyFiles.clear();
        return (ok: true, compileMs: out.compileMs, message: null);
      }
      // The VM cannot apply some valid changes, such as a removed const field.
      onEngineLog?.call('Restarting the engine: ${reload.error}');
    }

    final out = await compiler.compile(_bootstrapFilePath);
    if (!out.ok || out.dillPath == null) return _compileFailure(out);
    try {
      await session.start(out.dillPath!);
    } catch (e) {
      await session.stop();
      return (
        ok: false,
        compileMs: out.compileMs,
        message: 'flutter_tester did not start: $e',
      );
    }
    _dirtyFiles.clear();
    return (ok: true, compileMs: out.compileMs, message: null);
  }

  _SyncResult _compileFailure(CompileOutput out) => (
    ok: false,
    compileMs: out.compileMs,
    message: out.errorMessage ?? 'Compilation failed',
  );

  Future<void> _writeBootstrap() async {
    final source = BootstrapGenerator.generate(
      projectRoot: project.rootPath,
      previews: _registeredByFile.values.expand((e) => e).toList(),
      flutterRoot: toolchain.flutterRoot,
      assetsDir: _assets.directory.path,
    );
    if (source == _bootstrapSource) return;
    final file = File(_bootstrapFilePath);
    await file.parent.create(recursive: true);
    await file.writeAsString(source, flush: true);
    _bootstrapSource = source;
    _dirtyFiles.add(_bootstrapFilePath);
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
