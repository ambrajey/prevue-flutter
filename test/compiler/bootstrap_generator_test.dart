import 'package:prevue_flutter/src/compiler/bootstrap_generator.dart';
import 'package:prevue_flutter/src/compiler/flutter_toolchain.dart';
import 'package:prevue_flutter/src/discovery/preview_locator.dart';
import 'package:test/test.dart';

void main() {
  group('FlutterToolchain', () {
    test('resolves Flutter SDK artifacts on host machine', () {
      final toolchain = FlutterToolchain.resolve();

      expect(toolchain.flutterRoot, isNotEmpty);
      expect(toolchain.dartBin, endsWith('/dart'));
      expect(toolchain.dartAotRuntime, endsWith('/dartaotruntime'));
      expect(
        toolchain.frontendServerSnapshot,
        contains('frontend_server_aot.dart.snapshot'),
      );
      expect(toolchain.flutterPatchedSdk, contains('flutter_patched_sdk'));
      expect(toolchain.flutterTester, endsWith('/flutter_tester'));
      expect(toolchain.icudtlDat, endsWith('/icudtl.dat'));

      final check = toolchain.verify();
      expect(check.ok, isTrue, reason: 'Missing artifacts: ${check.missing}');
      expect(check.missing, isEmpty);
    });
  });

  group('BootstrapGenerator', () {
    test('generates self-contained harness with registry, render, touch, scroll, type, and reassemble handlers', () {
      const previews = [
        PreviewDefinition(
          id: 'HeaderPreview',
          symbolName: 'headerPreview',
          displayName: 'Header',
          group: 'Header',
          filePath: '/repo/lib/pearl_previews.dart',
          lineNumber: 10,
          kind: PreviewKind.function,
          widthDp: 360,
          heightDp: 220,
        ),
        PreviewDefinition(
          id: 'DrinkCardPreview',
          symbolName: 'DrinkCardPreview',
          displayName: 'Taro Milk Tea',
          group: 'Cards',
          filePath: '/repo/lib/pearl_previews.dart',
          lineNumber: 25,
          kind: PreviewKind.widgetClass,
          widthDp: 250,
          heightDp: 290,
        ),
      ];

      final source = BootstrapGenerator.generate(
        projectRoot: '/repo',
        previews: previews,
      );

      expect(source, contains("import 'file:///repo/lib/pearl_previews.dart' as prevue_target_0;"));
      expect(source, contains("'${previews[0].key}': () => prevue_target_0.headerPreview()"));
      expect(source, contains("'${previews[1].key}': () => prevue_target_0.DrinkCardPreview()"));
      expect(source, contains('PREVUE_HARNESS_PORT:'));
      expect(source, contains('RenderRepaintBoundary'));
      expect(source, contains('toImage('));
      expect(source, contains('InspectorSerializationDelegate'));
      expect(source, contains('composeViewInfo'));
      expect(source, contains("'/render'"));
      expect(source, contains("'/touch'"));
      expect(source, contains("'/scroll'"));
      expect(source, contains("'/type'"));
      expect(source, contains("'/reassemble'"));
      expect(source, contains('performReassemble'));
      expect(source, contains('_SystemChromePainter'));
      expect(source, contains('_loadProjectFonts'));
      expect(source, contains('PLATFORM_CHANNEL'));
      expect(source, contains('canScrollForward'));
      expect(source, contains('canScrollBackward'));
      expect(source, contains("'found'"));
      expect(source, contains("'appeared'"));
      expect(source, contains("'disappeared'"));
      expect(source, contains("'passed'"));
    });

    test('deduplicates imports across multiple preview files and escapes paths cleanly', () {
      const previews = [
        PreviewDefinition(
          id: 'One',
          symbolName: 'onePreview',
          displayName: 'One',
          group: 'One',
          filePath: '/repo/lib/a.dart',
          lineNumber: 5,
          kind: PreviewKind.function,
        ),
        PreviewDefinition(
          id: 'Two',
          symbolName: 'twoPreview',
          displayName: 'Two',
          group: 'Two',
          filePath: '/repo/lib/a.dart',
          lineNumber: 12,
          kind: PreviewKind.function,
        ),
        PreviewDefinition(
          id: 'Three',
          symbolName: 'ThreePreview',
          displayName: 'Three',
          group: 'Three',
          filePath: '/repo/lib/b.dart',
          lineNumber: 8,
          kind: PreviewKind.widgetClass,
        ),
      ];

      final source = BootstrapGenerator.generate(
        projectRoot: '/repo',
        previews: previews,
      );

      expect(
        "import 'file:///repo/lib/a.dart'".allMatches(source).length,
        1,
      );
      expect(
        source,
        contains("import 'file:///repo/lib/b.dart' as prevue_target_1;"),
      );
    });
  });
}
