import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'flutter_toolchain.dart';

/// Result of an initial `compile` or incremental `recompile` from `frontend_server`.
class CompileOutput {
  const CompileOutput({
    required this.ok,
    this.dillPath,
    this.errorCount = 0,
    this.errorMessage,
    this.compileMs = 0,
  });

  final bool ok;
  final String? dillPath;
  final int errorCount;
  final String? errorMessage;
  final int compileMs;
}

enum _ParseState { collectDiagnostic, collectDependencies }

/// Wraps a persistent `frontend_server` process with `--incremental` and
/// `--track-widget-creation` for sub-second hot reload compilation.
class ResidentCompiler {
  ResidentCompiler({
    required this.toolchain,
    required this.outputDillPath,
    required this.packageConfigPath,
  });

  final FlutterToolchain toolchain;
  final String outputDillPath;
  final String packageConfigPath;

  Process? _process;
  StreamSubscription<String>? _stdoutSub;
  StreamSubscription<String>? _stderrSub;

  String? _boundaryKey;
  _ParseState _parseState = _ParseState.collectDiagnostic;
  Completer<CompileOutput>? _pending;
  Stopwatch? _pendingTimer;
  final StringBuffer _errorBuf = StringBuffer();
  int _recompileSeq = 0;

  bool get isRunning => _process != null;

  /// Compiles [mainDartPath] initially, starting the resident `frontend_server`.
  Future<CompileOutput> compile(String mainDartPath) async {
    await _ensureStarted();
    final mainUri = Uri.file(mainDartPath).toString();
    final out = await _runCommand('compile $mainUri');
    if (out.ok) {
      accept();
    } else {
      await reject();
    }
    return out;
  }

  /// Incrementally recompiles [invalidatedFiles] against the active resident state.
  Future<CompileOutput> recompile({
    required String mainDartPath,
    required List<String> invalidatedFiles,
  }) async {
    if (_process == null) {
      return compile(mainDartPath);
    }
    final mainUri = Uri.file(mainDartPath).toString();
    final key = 'prevue-recompile-${++_recompileSeq}';
    final buf = StringBuffer()..writeln('recompile $mainUri $key');
    for (final file in invalidatedFiles) {
      final uri = (file.startsWith('file://') || file.startsWith('package:'))
          ? file
          : Uri.file(file).toString();
      buf.writeln(uri);
    }
    buf.write(key);

    final out = await _runCommand(buf.toString());
    if (out.ok) {
      accept();
    } else {
      await reject();
    }
    return out;
  }

  void accept() {
    _process?.stdin.writeln('accept');
  }

  Future<void> reject() async {
    if (_process == null) return;
    // The answer to `reject` has no source list, so it ends at its first key.
    _resetParser(state: _ParseState.collectDependencies);
    _process!.stdin.writeln('reject');
    try {
      await _pending!.future.timeout(const Duration(seconds: 5));
    } catch (_) {
      // Ignore timeout if compiler already terminated.
    }
  }

  Future<void> dispose() async {
    final proc = _process;
    _process = null;
    if (proc != null) {
      try {
        proc.stdin.writeln('quit');
        await proc.stdin.flush();
      } catch (_) {}
      proc.kill();
    }
    await _stdoutSub?.cancel();
    await _stderrSub?.cancel();
  }

  Future<void> _ensureStarted() async {
    if (_process != null) return;
    await File(outputDillPath).parent.create(recursive: true);

    final args = <String>[
      toolchain.frontendServerSnapshot,
      '--sdk-root',
      toolchain.flutterPatchedSdk,
      '--incremental',
      '--no-print-incremental-dependencies',
      '--target=flutter',
      '-Ddart.vm.profile=false',
      '-Ddart.vm.product=false',
      '--enable-asserts',
      '--output-dill',
      outputDillPath,
      '--packages',
      packageConfigPath,
      '--track-widget-creation',
      '--verbosity=error',
    ];

    final proc = await Process.start(toolchain.dartAotRuntime, args);
    _process = proc;

    _stdoutSub = proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_handleStdoutLine);

    _stderrSub = proc.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      if (_pending != null) {
        _errorBuf.writeln(line);
      }
    });

    unawaited(
      proc.exitCode.then((code) {
        _process = null;
        final pending = _pending;
        if (pending != null && !pending.isCompleted) {
          pending.complete(
            CompileOutput(
              ok: false,
              errorCount: 1,
              errorMessage: _errorBuf.isNotEmpty
                  ? _errorBuf.toString().trim()
                  : 'frontend_server exited with code $code',
              compileMs: _pendingTimer?.elapsedMilliseconds ?? 0,
            ),
          );
        }
      }),
    );
  }

  Future<CompileOutput> _runCommand(String command) async {
    _resetParser();
    _process!.stdin.writeln(command);
    return _pending!.future;
  }

  void _resetParser({_ParseState state = _ParseState.collectDiagnostic}) {
    _boundaryKey = null;
    _parseState = state;
    _errorBuf.clear();
    _pendingTimer = Stopwatch()..start();
    _pending = Completer<CompileOutput>();
  }

  void _handleStdoutLine(String line) {
    final pending = _pending;
    if (pending == null || pending.isCompleted) return;

    const resultPrefix = 'result ';
    if (_boundaryKey == null && line.startsWith(resultPrefix)) {
      _boundaryKey = line.substring(resultPrefix.length).trim();
      return;
    }

    final key = _boundaryKey;
    if (key != null && line.startsWith(key)) {
      if (line.length <= key.length) {
        if (_parseState == _ParseState.collectDiagnostic) {
          _parseState = _ParseState.collectDependencies;
          return;
        }
        pending.complete(
          CompileOutput(
            ok: false,
            errorCount: 1,
            errorMessage: _errorBuf.toString().trim(),
            compileMs: _pendingTimer?.elapsedMilliseconds ?? 0,
          ),
        );
        return;
      }

      final lastSpace = line.lastIndexOf(' ');
      if (lastSpace <= key.length) {
        pending.complete(
          CompileOutput(
            ok: false,
            errorCount: 1,
            errorMessage: _errorBuf.toString().trim(),
            compileMs: _pendingTimer?.elapsedMilliseconds ?? 0,
          ),
        );
        return;
      }

      final dillFile = line.substring(key.length + 1, lastSpace).trim();
      final errorCount =
          int.tryParse(line.substring(lastSpace + 1).trim()) ?? 1;
      pending.complete(
        CompileOutput(
          ok: errorCount == 0 && dillFile.isNotEmpty,
          dillPath: dillFile.isEmpty ? null : dillFile,
          errorCount: errorCount,
          errorMessage:
              _errorBuf.isNotEmpty ? _errorBuf.toString().trim() : null,
          compileMs: _pendingTimer?.elapsedMilliseconds ?? 0,
        ),
      );
      return;
    }

    if (_parseState == _ParseState.collectDiagnostic) {
      _errorBuf.writeln(line);
    }
  }
}
