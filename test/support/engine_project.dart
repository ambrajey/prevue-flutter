import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:prevue_flutter/src/compiler/flutter_toolchain.dart';
import 'package:prevue_flutter/src/devices/device_specs.dart';
import 'package:prevue_flutter/src/discovery/project_scanner.dart';
import 'package:prevue_flutter/src/renderer/headless_session.dart';
import 'package:prevue_flutter/src/server/daemon_state.dart';

typedef Json = Map<String, Object?>;

/// A throwaway Flutter project that the real compiler and engine render.
///
/// It borrows the resolved packages of `fixtures/pearl_flutter`, so a test can
/// write any `lib/` file without a `pub get` of its own.
class EngineProject {
  EngineProject._(this.tempRoot, this.root, this.state);

  final Directory tempRoot;
  final Directory root;
  final DaemonState state;

  static final _fixture = Directory(
    p.join(Directory.current.path, 'fixtures', 'pearl_flutter'),
  );

  static Future<EngineProject> create(
    Map<String, String> files, {
    String pubspecFlutterSection = '',
    Duration harnessTimeout = const Duration(seconds: 30),
  }) async {
    final toolchain = FlutterToolchain.resolve();
    await _resolveFixturePackages(toolchain);

    final tempRoot = await Directory.systemTemp.createTemp('prevue_engine_');
    final root = Directory(
      p.join(tempRoot.resolveSymbolicLinksSync(), 'pearl_app'),
    );
    final outDir = Directory(p.join(tempRoot.path, 'out'));
    await outDir.create(recursive: true);
    await _write(
      root,
      'pubspec.yaml',
      'name: pearl_flutter\n$pubspecFlutterSection',
    );
    await _write(root, '.dart_tool/package_config.json', _packageConfig());
    for (final MapEntry(:key, :value) in files.entries) {
      await _write(root, key, value);
    }

    final project = ProjectScanner.findProjectRoot(root.path)!;
    final state = DaemonState(
      project: project,
      index: await ProjectScanner().scan(project),
      devices: DeviceSpecs.loadFromDirectory(
        p.join(Directory.current.path, 'plugin', 'devices'),
      ),
      outDir: outDir,
      viewerDir: Directory(p.join(Directory.current.path, 'plugin', 'viewer')),
      backend: FlutterRenderBackend(
        toolchain: toolchain,
        project: project,
        workspaceDir: Directory(p.join(tempRoot.path, 'workspace')),
        harnessTimeout: harnessTimeout,
      ),
    );
    return EngineProject._(tempRoot, root, state);
  }

  static String fixtureSource(String relativePath) =>
      File(p.join(_fixture.path, relativePath)).readAsStringSync();

  String path(String relativePath) => p.join(root.path, relativePath);

  Future<void> write(String relativePath, String content) =>
      _write(root, relativePath, content);

  Future<void> writeBytes(String relativePath, List<int> bytes) async {
    final file = File(path(relativePath));
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
  }

  Future<Json> show(String relativePath) => state.show(path(relativePath));

  Future<Json> save(Map<String, String> files) async {
    for (final MapEntry(:key, :value) in files.entries) {
      await write(key, value);
    }
    return state.reloadFiles([for (final f in files.keys) path(f)]);
  }

  Future<void> dispose() async {
    await state.dispose();
    if (tempRoot.existsSync()) await tempRoot.delete(recursive: true);
  }

  static Future<void> _write(Directory root, String rel, String content) async {
    final file = File(p.join(root.path, rel));
    await file.parent.create(recursive: true);
    await file.writeAsString(content, flush: true);
  }

  static File get _fixtureConfig =>
      File(p.join(_fixture.path, '.dart_tool', 'package_config.json'));

  static Future<void> _resolveFixturePackages(FlutterToolchain sdk) async {
    if (_fixtureConfig.existsSync()) return;
    final result = await Process.run(
      p.join(sdk.flutterRoot, 'bin', 'flutter'),
      ['pub', 'get'],
      workingDirectory: _fixture.path,
    );
    if (result.exitCode != 0) {
      throw StateError(
        'flutter pub get failed in the fixture: ${result.stderr}',
      );
    }
  }

  static String _packageConfig() {
    final config = jsonDecode(_fixtureConfig.readAsStringSync()) as Json;
    for (final package in (config['packages']! as List<Object?>).cast<Json>()) {
      if (package['name'] == 'pearl_flutter') package['rootUri'] = '../';
    }
    return jsonEncode(config);
  }
}

/// The cards of a `show`, `reload` or `wait` result.
List<Json> cardsOf(Json result) {
  final board = result['board'] as Json?;
  return ((board?['cards'] ?? result['cards'])! as List<Object?>).cast<Json>();
}

/// Every widget node of the tree file that [card] points at.
List<Json> nodesOf(Json card) {
  final tree =
      jsonDecode(File(card['tree']! as String).readAsStringSync()) as Json;
  final nodes = <Json>[];
  void walk(List<Object?> list) {
    for (final node in list.cast<Json>()) {
      nodes.add(node);
      walk((node['children'] as List<Object?>?) ?? const []);
    }
  }

  walk(tree['composeViewInfo']! as List<Object?>);
  return nodes;
}

/// The strings that the `Text` and `EditableText` widgets of [card] show.
List<String> textsOf(Json card) => [
  for (final node in nodesOf(card))
    if (node['name'] == 'Text' || node['name'] == 'EditableText')
      for (final mod in (node['modifiers']! as List<Object?>).cast<Json>())
        if (mod['name'] == 'text')
          (mod['value']! as String).replaceAll(RegExp(r'^"|"$'), ''),
];

List<int> pngOf(Json card) => File(card['image']! as String).readAsBytesSync();
