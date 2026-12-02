import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:prevue_flutter/src/compiler/flutter_toolchain.dart';
import 'package:prevue_flutter/src/devices/device_specs.dart';
import 'package:prevue_flutter/src/discovery/project_scanner.dart';
import 'package:prevue_flutter/src/renderer/headless_session.dart';
import 'package:prevue_flutter/src/server/daemon_state.dart';
import 'package:test/test.dart';

(int, int) _readPngDimensions(List<int> bytes) {
  // PNG magic (8 bytes) + IHDR length (4 bytes) + "IHDR" (4 bytes) + width (4) + height (4)
  int readUint32(int offset) =>
      (bytes[offset] << 24) |
      (bytes[offset + 1] << 16) |
      (bytes[offset + 2] << 8) |
      bytes[offset + 3];
  return (readUint32(16), readUint32(20));
}

List<Map<String, Object?>> _flattenTree(List<Object?> nodes) {
  final out = <Map<String, Object?>>[];
  void walk(List<Object?> list) {
    for (final item in list) {
      final map = item as Map<String, Object?>;
      out.add(map);
      walk((map['children'] as List<Object?>?) ?? const []);
    }
  }
  walk(nodes);
  return out;
}

void main() {
  group('Headless Flutter engine integration', () {
    late Directory tempRoot;
    late Directory projectDir;
    late Directory outDir;
    late Directory workspaceDir;
    late FlutterToolchain toolchain;
    late FlutterRenderBackend backend;
    late DaemonState daemonState;
    late String previewsPath;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('prevue_integration_');
      projectDir = Directory(p.join(tempRoot.path, 'pearl_app'));
      outDir = Directory(p.join(tempRoot.path, 'out'));
      workspaceDir = Directory(p.join(tempRoot.path, 'workspace'));
      await projectDir.create(recursive: true);
      await outDir.create(recursive: true);
      await workspaceDir.create(recursive: true);

      // Copy pearl_flutter fixture into isolated temp project so hot-reload edits stay local.
      final fixtureDir =
          p.join(Directory.current.path, 'fixtures', 'pearl_flutter');
      await File(p.join(fixtureDir, 'pubspec.yaml'))
          .copy(p.join(projectDir.path, 'pubspec.yaml'));
      await Directory(p.join(projectDir.path, 'lib')).create(recursive: true);
      previewsPath = p.join(projectDir.path, 'lib', 'pearl_previews.dart');
      await File(p.join(fixtureDir, 'lib', 'pearl_previews.dart'))
          .copy(previewsPath);

      // Reuse the resolved package_config.json by updating its rootUri or copying .dart_tool.
      final fixturePackageConfig = File(
        p.join(fixtureDir, '.dart_tool', 'package_config.json'),
      );
      final targetDartTool = Directory(p.join(projectDir.path, '.dart_tool'));
      await targetDartTool.create(recursive: true);
      final configJson = jsonDecode(fixturePackageConfig.readAsStringSync())
          as Map<String, Object?>;
      final packages = (configJson['packages'] as List<Object?>)
          .cast<Map<String, Object?>>();
      for (final pkg in packages) {
        if (pkg['name'] == 'pearl_flutter') {
          pkg['rootUri'] = '../';
        }
      }
      await File(p.join(targetDartTool.path, 'package_config.json'))
          .writeAsString(jsonEncode(configJson));

      toolchain = FlutterToolchain.resolve();
      final project = ProjectScanner.findProjectRoot(projectDir.path)!;
      final index = await ProjectScanner().scan(project);
      final devices = DeviceSpecs.loadFromDirectory(
        p.join(Directory.current.path, 'plugin', 'devices'),
      );
      backend = FlutterRenderBackend(
        toolchain: toolchain,
        project: project,
        workspaceDir: workspaceDir,
      );
      daemonState = DaemonState(
        project: project,
        index: index,
        devices: devices,
        outDir: outDir,
        viewerDir: Directory(p.join(Directory.current.path, 'plugin', 'viewer')),
        backend: backend,
      );
    });

    tearDown(() async {
      await daemonState.dispose();
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test(
      'renders real PNGs, extracts creationLocation trees, hot-reloads in memory, and handles touch --at',
      () async {
        // 1. Real PNG rendering for all 3 previews
        final showRes = await daemonState.show(previewsPath);
        expect(
          showRes['ok'],
          isTrue,
          reason: 'Show failed: ${jsonEncode(showRes)}',
        );

        final board = showRes['board'] as Map<String, Object?>;
        final cards = (board['cards'] as List<Object?>).cast<Map<String, Object?>>();
        expect(cards, hasLength(4));

        final expectedSizes = [
          (720, 440), // 360x220 @ 2x
          (500, 580), // 250x290 @ 2x
          (640, 480), // 320x240 @ 2x
          (1206, 2622), // ip18pro @ 3x
        ];
        for (var i = 0; i < expectedSizes.length; i++) {
          final pngPath = cards[i]['image'] as String;
          final bytes = await File(pngPath).readAsBytes();
          expect(
            bytes.sublist(0, 8),
            [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
            reason: 'Card $i did not write valid PNG header',
          );
          expect(_readPngDimensions(bytes), expectedSizes[i]);
        }

        // 2. Point-at-it / --track-widget-creation source mapping
        final card1TreePath = cards[1]['tree'] as String;
        final treeJson =
            jsonDecode(await File(card1TreePath).readAsString()) as Map<String, Object?>;
        final flatNodes = _flattenTree(
          treeJson['composeViewInfo'] as List<Object?>,
        );
        expect(flatNodes, isNotEmpty);

        final drinkCardNode = flatNodes.firstWhere(
          (n) => n['name'] == 'DrinkCard',
          orElse: () => fail('DrinkCard node missing in tree: $flatNodes'),
        );
        expect(drinkCardNode['fileName'], 'pearl_previews.dart');
        expect((drinkCardNode['lineNumber'] as int), greaterThan(0));
        final bounds = (drinkCardNode['bounds'] as List<Object?>).cast<int>();
        expect(bounds[2] - bounds[0], greaterThan(0));
        expect(bounds[3] - bounds[1], greaterThan(0));

        final taroTextNode = flatNodes.firstWhere(
          (n) =>
              n['name'] == 'Text' &&
              ((n['modifiers'] as List<Object?>?) ?? const []).any(
                (m) => (m as Map)['value'] == '"Taro Milk Tea"',
              ),
          orElse: () => fail('Text("Taro Milk Tea") node missing in tree'),
        );
        expect(taroTextNode['fileName'], 'pearl_previews.dart');
        expect((taroTextNode['lineNumber'] as int), greaterThan(0));

        // 3. Fast incremental hot reload via frontend_server + VM Service reloadSources
        final card1PngBefore = await File(cards[1]['image'] as String).readAsBytes();
        final originalSource = await File(previewsPath).readAsString();
        await File(previewsPath).writeAsString(
          originalSource.replaceAll('Taro Milk Tea', 'Matcha Oat Latte'),
        );

        final sw = Stopwatch()..start();
        final reloadRes = await daemonState.reloadFiles([previewsPath]);
        sw.stop();
        expect(reloadRes['ok'], isTrue, reason: 'Reload failed: $reloadRes');
        expect(sw.elapsedMilliseconds, lessThan(5000));

        final card1TreeAfter = jsonDecode(
          await File(cards[1]['tree'] as String).readAsString(),
        ) as Map<String, Object?>;
        final nodesAfterReload = _flattenTree(
          card1TreeAfter['composeViewInfo'] as List<Object?>,
        );
        expect(
          nodesAfterReload.any(
            (n) =>
                n['name'] == 'Text' &&
                ((n['modifiers'] as List<Object?>?) ?? const []).any(
                  (m) => (m as Map)['value'] == '"Matcha Oat Latte"',
                ),
          ),
          isTrue,
          reason: 'Hot reload should update DrinkCard Text to Matcha Oat Latte. reloadRes=$reloadRes nodes=$nodesAfterReload',
        );

        final card1PngAfter = await File(cards[1]['image'] as String).readAsBytes();
        expect(card1PngAfter, isNot(equals(card1PngBefore)));

        // 4. Interactive touch --at pearl_previews.dart:<line>
        await daemonState.setFocus(indexArg: 2, enterInteractive: true);
        final card2PngBefore = await File(cards[2]['image'] as String).readAsBytes();

        // Find ElevatedButton line in pearl_previews.dart dynamically.
        final lines = (await File(previewsPath).readAsString()).split('\n');
        final buttonLine =
            lines.indexWhere((l) => l.contains('ElevatedButton(')) + 1;
        expect(buttonLine, greaterThan(0));

        final touchRes = await daemonState.touch(
          at: 'pearl_previews.dart:$buttonLine',
          by: 'cli',
        );
        expect(touchRes['ok'], isTrue, reason: 'Touch failed: $touchRes');

        final card2PngAfter = await File(cards[2]['image'] as String).readAsBytes();
        expect(card2PngAfter, isNot(equals(card2PngBefore)));

        final card2TreeAfter = jsonDecode(
          await File(cards[2]['tree'] as String).readAsString(),
        ) as Map<String, Object?>;
        final nodesAfter = _flattenTree(
          card2TreeAfter['composeViewInfo'] as List<Object?>,
        );
        expect(
          nodesAfter.any(
            (n) =>
                n['name'] == 'Text' &&
                ((n['modifiers'] as List<Object?>?) ?? const []).any(
                  (m) => (m as Map)['value'] == '"Cups: 1"',
                ),
          ),
          isTrue,
        );

        // 5. Device chrome + scroll --until + type into TextField on MenuListPreview (card 3)
        await daemonState.setFocus(indexArg: 3, enterInteractive: true);
        final card3PngBeforeScroll =
            await File(cards[3]['image'] as String).readAsBytes();

        final scrollRes = await daemonState.scroll(
          until: 'Drink Item 22',
          by: 'cli',
        );
        expect(scrollRes['ok'], isTrue, reason: 'Scroll failed: $scrollRes');
        expect(scrollRes['moved'], isTrue);
        final found = scrollRes['found'] as Map<String, Object?>?;
        expect(found, isNotNull, reason: 'Expected Drink Item 22 to be found');
        expect(found!['text'], 'Drink Item 22');
        expect(found['name'], 'Text');
        expect((scrollRes['appeared'] as List), isNotEmpty);
        expect(
          (scrollRes['disappeared'] as List),
          isNotEmpty,
          reason: 'Expected disappeared items in scrollRes: $scrollRes',
        );

        final card3PngAfterScroll =
            await File(cards[3]['image'] as String).readAsBytes();
        expect(card3PngAfterScroll, isNot(equals(card3PngBeforeScroll)));

        final typeRes = await daemonState.type(text: 'Less ice', by: 'cli');
        expect(typeRes['ok'], isTrue, reason: 'Type failed: $typeRes');
        final card3PngAfterType =
            await File(cards[3]['image'] as String).readAsBytes();
        expect(card3PngAfterType, isNot(equals(card3PngAfterScroll)));

        final card3TreeAfterType = jsonDecode(
          await File(cards[3]['tree'] as String).readAsString(),
        ) as Map<String, Object?>;
        final nodesAfterType = _flattenTree(
          card3TreeAfterType['composeViewInfo'] as List<Object?>,
        );
        expect(
          nodesAfterType.any(
            (n) =>
                n['name'] == 'EditableText' &&
                ((n['modifiers'] as List<Object?>?) ?? const []).any(
                  (m) => (m as Map)['value'] == '"Less ice"',
                ),
          ),
          isTrue,
          reason: 'Expected EditableText node with "Less ice" in tree',
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });
}
