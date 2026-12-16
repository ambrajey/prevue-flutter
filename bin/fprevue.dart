import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:prevue_flutter/prevue_flutter.dart';
import 'package:watcher/watcher.dart';

const int _portBase = 8891;
const int _portSpan = 100;

Future<void> main(List<String> args) async {
  if (args.isEmpty || args.first == '--help' || args.first == '-h') {
    _printUsage();
    exit(args.isEmpty ? 2 : 0);
  }

  final cmd = args.first;
  final rest = args.skip(1).toList();

  try {
    final code = switch (cmd) {
      'doctor' => await _cmdDoctor(rest),
      'daemon' => await _cmdDaemon(rest),
      'show' => await _cmdShow(rest),
      'wait' => await _cmdWait(rest),
      'status' => await _cmdGet('/status', rest),
      'board' => await _cmdGet('/board', rest),
      'selection' => await _cmdGet('/selection', rest),
      'previews' => await _cmdPreviews(rest),
      'focus' => await _cmdFocus(rest),
      'card' => await _cmdCard(rest),
      'reload' => await _cmdReload(rest),
      'touch' => await _cmdTouch(rest),
      'scroll' => await _cmdScroll(rest),
      'type' => await _cmdType(rest),
      'log' => await _cmdLog(rest),
      'paths' => await _cmdPaths(rest),
      'open' => await _cmdOpen(rest),
      'stop' => await _cmdStop(rest),
      _ => _unknownCommand(cmd),
    };
    exit(code);
  } catch (e) {
    stderr.writeln(jsonEncode({'ok': false, 'error': e.toString()}));
    exit(1);
  }
}

int _unknownCommand(String cmd) {
  stderr.writeln('Unknown command: $cmd');
  _printUsage();
  return 2;
}

void _printUsage() {
  stdout.writeln('''
fprevue — Headless Flutter Widget Previews for humans and AI agents

Commands:
  fprevue doctor [<path>]                Verify Flutter SDK artifacts & project config
  fprevue show <file|symbol> [--no-open] Open/render previews in browser viewer
  fprevue wait [--timeout <ms>]          Wait for next save hot-reload render
  fprevue status                         Show running daemon status
  fprevue board                          Show active board cards
  fprevue selection                      Show widget clicked in browser (@path#Lline)
  fprevue previews [--of <Widget>|file]  List previews in file or callers of a widget
  fprevue focus <index> --on|--off       Enter/exit interactive mode (--size WxH | --device id)
  fprevue card <index> [--force]         Render or redraw a single card on the active board
  fprevue reload <file>...               Trigger incremental recompile + VM reload
  fprevue touch (--at file:line | x y)   Tap a widget or pixel coordinate
  fprevue scroll [screens] [--horizontal] [--until text|file:line]
                                         Scroll active preview (or search until visible)
  fprevue type "<text>"                  Type into focused EditableText
  fprevue log [--lines N]                Print tail of daemon log for this repository
  fprevue paths                          Print toolchain, workspace, and artifact paths
  fprevue open                           Re-open viewer URL in default browser
  fprevue stop [--all]                   Stop daemon(s)
''');
}

String _fprevueHome() {
  final home = Platform.environment['HOME'] ?? Directory.current.path;
  return Platform.environment['FPREVUE_HOME'] ?? p.join(home, '.fprevue');
}

String _packageRoot() {
  final scriptPath = p.dirname(Platform.script.toFilePath());
  return p.normalize(p.join(scriptPath, '..'));
}

String _projectKey(String rootPath) {
  final canonical = p.canonicalize(rootPath);
  final digest = sha256.convert(utf8.encode(canonical)).toString();
  return digest.substring(0, 12);
}

int _portForProject(String rootPath) {
  final canonical = p.canonicalize(rootPath);
  final digest = sha256.convert(utf8.encode(canonical)).bytes;
  final hashInt =
      (digest[0] << 24) | (digest[1] << 16) | (digest[2] << 8) | digest[3];
  return _portBase + (hashInt.abs() % _portSpan);
}

ProjectInfo _requireProject(String? hintPath) {
  final start = hintPath ?? Directory.current.path;
  final project = ProjectScanner.findProjectRoot(p.absolute(start));
  if (project == null) {
    throw StateError('No pubspec.yaml found at or above $start');
  }
  return project;
}

Future<int> _cmdDoctor(List<String> args) async {
  final target = args.isNotEmpty ? args.first : Directory.current.path;
  final toolchain = FlutterToolchain.resolve();
  final check = toolchain.verify();
  final project = ProjectScanner.findProjectRoot(p.absolute(target));

  final ok = check.ok && project != null && project.hasPackageConfig;
  stdout.writeln(jsonEncode({
    'ok': ok,
    'flutterRoot': toolchain.flutterRoot,
    'toolchainOk': check.ok,
    'missing': check.missing,
    if (project != null) ...{
      'projectRoot': project.rootPath,
      'packageName': project.packageName,
      'hasPackageConfig': project.hasPackageConfig,
      'packageConfigPath': project.packageConfigPath,
    } else
      'projectRoot': null,
  }));
  return ok ? 0 : 3;
}

Future<int> _cmdDaemon(List<String> args) async {
  final parser = ArgParser()
    ..addOption('project', mandatory: true)
    ..addOption('port', mandatory: true)
    ..addOption('out', mandatory: true)
    ..addOption('workspace', mandatory: true)
    ..addOption('idle', defaultsTo: '60');
  final parsed = parser.parse(args);

  final projectRoot = parsed['project'] as String;
  final port = int.parse(parsed['port'] as String);
  final outDir = Directory(parsed['out'] as String)..createSync(recursive: true);
  final wsDir = Directory(parsed['workspace'] as String)
    ..createSync(recursive: true);
  final idleMinutes = int.parse(parsed['idle'] as String);

  final project = _requireProject(projectRoot);
  final toolchain = FlutterToolchain.resolve();
  final devicesDir = DeviceSpecs.defaultDevicesDir(packageRoot: _packageRoot());
  final devices = devicesDir != null
      ? DeviceSpecs.loadFromDirectory(devicesDir)
      : DeviceSpecs(const []);
  final viewerDir = Directory(p.join(_packageRoot(), 'plugin', 'viewer'));
  final index = await ProjectScanner().scan(project);

  final backend = FlutterRenderBackend(
    toolchain: toolchain,
    project: project,
    workspaceDir: wsDir,
    onEngineLog: (line) => stderr.writeln('[engine] $line'),
  );
  final state = DaemonState(
    project: project,
    index: index,
    devices: devices,
    outDir: outDir,
    viewerDir: viewerDir,
    backend: backend,
  );

  final shutdownCompleter = Completer<void>();
  final server = DaemonServer(
    state: state,
    port: port,
    onShutdown: ({required bool restart}) {
      if (!shutdownCompleter.isCompleted) shutdownCompleter.complete();
    },
  );
  await server.start();

  final daemonsDir = Directory(p.join(_fprevueHome(), 'daemons'))
    ..createSync(recursive: true);
  final pidFile = File(p.join(daemonsDir.path, 'daemon-$port.pid'));
  await pidFile.writeAsString('$pid\n');

  final libDir = Directory(p.join(project.rootPath, 'lib'));
  StreamSubscription<WatchEvent>? watchSub;
  Timer? debounce;
  final pendingFiles = <String>{};

  if (libDir.existsSync()) {
    watchSub = DirectoryWatcher(libDir.path).events.listen((event) {
      if (!event.path.endsWith('.dart')) return;
      pendingFiles.add(p.normalize(event.path));
      debounce?.cancel();
      debounce = Timer(const Duration(milliseconds: 90), () {
        final files = pendingFiles.toList();
        pendingFiles.clear();
        unawaited(
          state.reloadFiles(files, by: 'watcher').then<void>(
            (_) {},
            onError: (Object e, StackTrace st) =>
                stderr.writeln('[watcher] Reload failed: $e\n$st'),
          ),
        );
      });
    }, onError: (Object e) => stderr.writeln('[watcher] $e'));
  }

  final idleTimer = Timer.periodic(const Duration(minutes: 1), (_) {
    final idleFor = DateTime.now().difference(server.lastActivity);
    if (idleFor.inMinutes >= idleMinutes && !shutdownCompleter.isCompleted) {
      shutdownCompleter.complete();
    }
  });

  final sigIntSub = ProcessSignal.sigint.watch().listen((_) {
    if (!shutdownCompleter.isCompleted) shutdownCompleter.complete();
  });
  final sigTermSub = ProcessSignal.sigterm.watch().listen((_) {
    if (!shutdownCompleter.isCompleted) shutdownCompleter.complete();
  });

  await shutdownCompleter.future;

  idleTimer.cancel();
  debounce?.cancel();
  await watchSub?.cancel();
  await sigIntSub.cancel();
  await sigTermSub.cancel();
  await server.stop();
  await state.dispose();
  if (pidFile.existsSync()) {
    pidFile.deleteSync();
  }
  return 0;
}

Future<int> _ensureDaemon(ProjectInfo project) async {
  final port = _portForProject(project.rootPath);
  if (await _isDaemonReachable(port)) {
    return port;
  }

  final check = FlutterToolchain.resolve().verify();
  if (!check.ok) {
    throw StateError('Missing Flutter toolchain artifacts: ${check.missing.join(', ')}');
  }
  if (!project.hasPackageConfig) {
    throw StateError(
      'Missing .dart_tool/package_config.json in ${project.rootPath}. Run "flutter pub get" first.',
    );
  }

  final key = _projectKey(project.rootPath);
  final home = _fprevueHome();
  final daemonsDir = Directory(p.join(home, 'daemons'))..createSync(recursive: true);
  final outDir = Directory(p.join(home, 'projects', key, 'out'))
    ..createSync(recursive: true);
  final wsDir = Directory(p.join(home, 'projects', key, 'workspace'))
    ..createSync(recursive: true);
  final logFile = File(p.join(daemonsDir.path, 'daemon-$port.log'));

  final scriptPath = Platform.script.toFilePath();
  final pkgRoot = _packageRoot();
  final cmdArgs = [
    'run',
    '--packages=${p.join(pkgRoot, '.dart_tool', 'package_config.json')}',
    scriptPath,
    'daemon',
    '--project',
    project.rootPath,
    '--port',
    '$port',
    '--out',
    outDir.path,
    '--workspace',
    wsDir.path,
  ];

  // Spawn detached daemon process redirecting stdout/stderr to daemon log.
  final shellCmd =
      'nohup "${Platform.resolvedExecutable}" ${cmdArgs.map((a) => "'${a.replaceAll("'", "'\\''")}'").join(' ')} > "${logFile.path}" 2>&1 < /dev/null &';
  await Process.run('/bin/sh', ['-c', shellCmd]);

  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (DateTime.now().isBefore(deadline)) {
    if (await _isDaemonReachable(port)) return port;
    await Future<void>.delayed(const Duration(milliseconds: 120));
  }
  final tail = logFile.existsSync() ? logFile.readAsStringSync() : '';
  throw StateError('Daemon failed to start on port $port.\n$tail');
}

Future<bool> _isDaemonReachable(int port) async {
  final client = HttpClient()..connectionTimeout = const Duration(milliseconds: 500);
  try {
    final req = await client.get('127.0.0.1', port, '/daemon');
    final res = await req.close();
    await res.drain<void>();
    return res.statusCode == 200;
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}

Future<int> _cmdShow(List<String> args) async {
  final parser = ArgParser()
    ..addOption('index')
    ..addFlag('no-open', negatable: false);
  final parsed = parser.parse(args);
  if (parsed.rest.isEmpty) {
    throw ArgumentError('Usage: fprevue show <file|symbol> [--index N] [--no-open]');
  }
  final target = parsed.rest.first;
  final absTarget = File(target).existsSync() ? p.absolute(target) : target;
  final project = _requireProject(File(absTarget).existsSync() ? absTarget : null);
  final port = await _ensureDaemon(project);

  final (code, res) = await _httpPost(port, '/show', {
    'target': absTarget,
    if (parsed['index'] != null) 'index': int.parse(parsed['index'] as String),
    'by': 'cli',
  });

  final viewerUrl = 'http://127.0.0.1:$port/';
  if (parsed['no-open'] != true && code == 200 && Platform.isMacOS) {
    unawaited(Process.start('open', [viewerUrl]));
  }
  stdout.writeln(jsonEncode({...res, 'viewer': viewerUrl}));
  return code == 200 ? 0 : 1;
}

Future<int> _cmdWait(List<String> args) async {
  final parser = ArgParser()..addOption('timeout', defaultsTo: '30000');
  final parsed = parser.parse(args);
  final hint = parsed.rest.isNotEmpty ? parsed.rest.first : null;
  final project = _requireProject(hint);
  final port = _portForProject(project.rootPath);
  if (!await _isDaemonReachable(port)) return 3;

  final (code, res) = await _httpPost(port, '/wait', {
    'timeoutMs': int.parse(parsed['timeout'] as String),
  });
  stdout.writeln(jsonEncode(res));
  return code == 200 ? 0 : 1;
}

Future<int> _cmdGet(String path, List<String> args) async {
  final project = _requireProject(args.isNotEmpty ? args.first : null);
  final port = _portForProject(project.rootPath);
  if (!await _isDaemonReachable(port)) return 3;

  final (code, res) = await _httpGet(port, path);
  stdout.writeln(jsonEncode(res));
  return code == 200 ? 0 : 1;
}

Future<int> _cmdPreviews(List<String> args) async {
  final parser = ArgParser()..addOption('of');
  final parsed = parser.parse(args);
  final fileHint = parsed.rest.isNotEmpty ? p.absolute(parsed.rest.first) : null;
  final project = _requireProject(fileHint);
  final port = _portForProject(project.rootPath);
  if (await _isDaemonReachable(port)) {
    final (code, res) = await _httpPost(port, '/previews', {
      if (parsed['of'] != null) 'of': parsed['of'],
      if (fileHint != null) 'file': fileHint,
    });
    stdout.writeln(jsonEncode(res));
    return code == 200 ? 0 : 1;
  }

  final index = await ProjectScanner().scan(project);
  final of = parsed['of'] as String?;
  final list = of != null
      ? index.findPreviewsCalling(of)
      : (fileHint != null
          ? index.entries
              .where((e) => p.normalize(e.path) == p.normalize(fileHint))
              .expand((e) => e.previews)
              .toList()
          : index.entries.expand((e) => e.previews).toList());
  stdout.writeln(jsonEncode({
    'previews': [
      for (var i = 0; i < list.length; i++) list[i].toJson(index: i),
    ],
  }));
  return 0;
}

Future<int> _cmdFocus(List<String> args) async {
  final parser = ArgParser()
    ..addFlag('on', negatable: false)
    ..addFlag('off', negatable: false)
    ..addOption('size')
    ..addOption('device')
    ..addFlag('folded', negatable: false)
    ..addFlag('landscape', negatable: false)
    ..addOption('orientation');
  final parsed = parser.parse(args);
  if (parsed.rest.isEmpty) {
    throw ArgumentError('Usage: fprevue focus <index> --on|--off [...]');
  }
  final indexArg = int.parse(parsed.rest.first);
  final project = _requireProject(null);
  final port = _portForProject(project.rootPath);
  if (!await _isDaemonReachable(port)) return 3;

  final enter = parsed['off'] != true;
  final (code, res) = await _httpPost(port, '/focus', {
    'index': indexArg,
    'interactive': enter,
    if (parsed['size'] != null) 'size': parsed['size'],
    if (parsed['device'] != null) 'device': parsed['device'],
    if (parsed['folded'] == true) 'folded': true,
    if (parsed['landscape'] == true) 'landscape': true,
    if (parsed['orientation'] != null) 'orientation': parsed['orientation'],
    'by': 'cli',
  });
  stdout.writeln(jsonEncode(res));
  return code == 200 ? 0 : 1;
}

Future<int> _cmdTouch(List<String> args) async {
  final parser = ArgParser()..addOption('at');
  final parsed = parser.parse(args);
  final project = _requireProject(null);
  final port = _portForProject(project.rootPath);
  if (!await _isDaemonReachable(port)) return 3;

  final (code, res) = await _httpPost(port, '/touch', {
    if (parsed['at'] != null) 'at': parsed['at'],
    if (parsed['at'] == null && parsed.rest.length >= 2) ...{
      'x': int.parse(parsed.rest[0]),
      'y': int.parse(parsed.rest[1]),
    },
    'by': 'cli',
  });
  stdout.writeln(jsonEncode(res));
  if (code == 409) return 2;
  return code == 200 ? 0 : 1;
}

Future<int> _cmdScroll(List<String> args) async {
  final parser = ArgParser()
    ..addFlag('horizontal', negatable: false)
    ..addOption('at')
    ..addOption('until');
  final parsed = parser.parse(args);
  final project = _requireProject(null);
  final port = _portForProject(project.rootPath);
  if (!await _isDaemonReachable(port)) return 3;

  final screens =
      parsed.rest.isNotEmpty ? double.parse(parsed.rest.first) : 1.0;
  final (code, res) = await _httpPost(port, '/scroll', {
    'screens': screens,
    'horizontal': parsed['horizontal'] == true,
    if (parsed['at'] != null) 'at': parsed['at'],
    if (parsed['until'] != null) 'until': parsed['until'],
    'by': 'cli',
  });
  stdout.writeln(jsonEncode(res));
  return code == 200 ? 0 : 1;
}

Future<int> _cmdCard(List<String> args) async {
  final parser = ArgParser()..addFlag('force', negatable: false);
  final parsed = parser.parse(args);
  if (parsed.rest.isEmpty) {
    throw ArgumentError('Usage: fprevue card <index> [--force]');
  }
  final indexArg = int.parse(parsed.rest.first);
  final project = _requireProject(null);
  final port = _portForProject(project.rootPath);
  if (!await _isDaemonReachable(port)) return 3;

  final (code, res) = await _httpPost(port, '/card', {
    'index': indexArg,
    'force': parsed['force'] == true,
    'by': 'cli',
  });
  stdout.writeln(jsonEncode(res));
  return code == 200 ? 0 : 1;
}

Future<int> _cmdReload(List<String> args) async {
  if (args.isEmpty) {
    throw ArgumentError('Usage: fprevue reload <file>...');
  }
  final files = args.map(p.absolute).toList();
  final project = _requireProject(files.first);
  final port = _portForProject(project.rootPath);
  if (!await _isDaemonReachable(port)) return 3;

  final (code, res) = await _httpPost(port, '/reload', {
    'files': files,
    'by': 'cli',
  });
  stdout.writeln(jsonEncode(res));
  return code == 200 ? 0 : 1;
}

Future<int> _cmdLog(List<String> args) async {
  final parser = ArgParser()..addOption('lines', defaultsTo: '100');
  final parsed = parser.parse(args);
  final maxLines = int.parse(parsed['lines'] as String);
  final hint = parsed.rest.isNotEmpty ? parsed.rest.first : null;
  final project = _requireProject(hint);
  final port = _portForProject(project.rootPath);
  final logFile = File(p.join(_fprevueHome(), 'daemons', 'daemon-$port.log'));
  if (!logFile.existsSync()) {
    stdout.writeln(jsonEncode({
      'ok': false,
      'log': logFile.path,
      'error': 'No daemon log found for port $port',
    }));
    return 1;
  }
  final lines = logFile.readAsLinesSync();
  final tail = lines.length > maxLines
      ? lines.sublist(lines.length - maxLines)
      : lines;
  for (final l in tail) {
    stdout.writeln(l);
  }
  return 0;
}

Future<int> _cmdPaths(List<String> args) async {
  final hint = args.isNotEmpty ? args.first : null;
  final project = ProjectScanner.findProjectRoot(
    p.absolute(hint ?? Directory.current.path),
  );
  final toolchain = FlutterToolchain.resolve();
  final home = _fprevueHome();
  final daemonsDir = p.join(home, 'daemons');
  String? projectKey;
  int? port;
  if (project != null) {
    projectKey = _projectKey(project.rootPath);
    port = _portForProject(project.rootPath);
  }
  stdout.writeln(jsonEncode({
    'ok': true,
    'home': home,
    'daemonsDir': daemonsDir,
    if (project != null) ...{
      'projectRoot': project.rootPath,
      'port': port,
      'logFile': p.join(daemonsDir, 'daemon-$port.log'),
      'outDir': p.join(home, 'projects', projectKey, 'out'),
      'workspaceDir': p.join(home, 'projects', projectKey, 'workspace'),
    },
    'flutterRoot': toolchain.flutterRoot,
    'flutterTester': toolchain.flutterTester,
    'frontendServerSnapshot': toolchain.frontendServerSnapshot,
  }));
  return 0;
}

Future<int> _cmdType(List<String> args) async {
  if (args.isEmpty) throw ArgumentError('Usage: fprevue type "<text>"');
  final project = _requireProject(null);
  final port = _portForProject(project.rootPath);
  if (!await _isDaemonReachable(port)) return 3;

  final (code, res) = await _httpPost(port, '/type', {
    'text': args.join(' '),
    'by': 'cli',
  });
  stdout.writeln(jsonEncode(res));
  return code == 200 ? 0 : 1;
}

Future<int> _cmdOpen(List<String> args) async {
  final project = _requireProject(args.isNotEmpty ? args.first : null);
  final port = _portForProject(project.rootPath);
  if (!await _isDaemonReachable(port)) return 3;
  final url = 'http://127.0.0.1:$port/';
  if (Platform.isMacOS) {
    await Process.start('open', [url]);
  }
  stdout.writeln(jsonEncode({'ok': true, 'viewer': url}));
  return 0;
}

Future<int> _cmdStop(List<String> args) async {
  final all = args.contains('--all');
  if (all) {
    final daemonsDir = Directory(p.join(_fprevueHome(), 'daemons'));
    if (daemonsDir.existsSync()) {
      for (final file in daemonsDir.listSync().whereType<File>()) {
        final match =
            RegExp(r'daemon-(\d+)\.pid$').firstMatch(p.basename(file.path));
        if (match != null) {
          final port = int.parse(match.group(1)!);
          if (await _isDaemonReachable(port)) {
            await _httpPost(port, '/shutdown', const {});
          }
        }
      }
    }
    stdout.writeln(jsonEncode({'ok': true, 'stopped': 'all'}));
    return 0;
  }

  final project = _requireProject(args.isNotEmpty ? args.first : null);
  final port = _portForProject(project.rootPath);
  if (!await _isDaemonReachable(port)) {
    stdout.writeln(jsonEncode({'ok': true, 'stopped': false}));
    return 0;
  }
  await _httpPost(port, '/shutdown', const {});
  stdout.writeln(jsonEncode({'ok': true, 'stopped': true, 'port': port}));
  return 0;
}

Future<(int, Map<String, Object?>)> _httpGet(int port, String path) async {
  final client = HttpClient();
  try {
    final req = await client.get('127.0.0.1', port, path);
    final res = await req.close();
    final text = await utf8.decoder.bind(res).join();
    return (res.statusCode, jsonDecode(text) as Map<String, Object?>);
  } finally {
    client.close(force: true);
  }
}

Future<(int, Map<String, Object?>)> _httpPost(
  int port,
  String path,
  Map<String, Object?> body,
) async {
  final client = HttpClient();
  try {
    final req = await client.post('127.0.0.1', port, path);
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(body));
    final res = await req.close();
    final text = await utf8.decoder.bind(res).join();
    return (res.statusCode, jsonDecode(text) as Map<String, Object?>);
  } finally {
    client.close(force: true);
  }
}
