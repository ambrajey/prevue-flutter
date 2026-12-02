import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:prevue_flutter/src/discovery/project_scanner.dart';
import 'package:test/test.dart';

void main() {
  group('ProjectScanner', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('prevue_scanner_test_');
      await File(p.join(tempDir.path, 'pubspec.yaml')).writeAsString('''
name: pearl_sample
version: 0.1.0
environment:
  sdk: ^3.10.0
dependencies:
  flutter:
    sdk: flutter
''');
      final dartTool = Directory(p.join(tempDir.path, '.dart_tool'));
      await dartTool.create(recursive: true);
      await File(p.join(dartTool.path, 'package_config.json')).writeAsString('''
{"configVersion": 2, "packages": []}
''');

      final libDir = Directory(p.join(tempDir.path, 'lib', 'ui'));
      await libDir.create(recursive: true);

      await File(p.join(tempDir.path, 'lib', 'ui', 'drink_card.dart')).writeAsString('''
import 'package:flutter/material.dart';

class DrinkCard extends StatelessWidget {
  const DrinkCard({super.key});
  @override
  Widget build(BuildContext context) => const Text('Drink');
}
''');

      await File(p.join(tempDir.path, 'lib', 'pearl_previews.dart')).writeAsString('''
import 'package:flutter/material.dart';
import 'ui/drink_card.dart';

// @Preview(name: 'Card0', widthDp: 250, heightDp: 290)
Widget card0Preview() => const DrinkCard();

class Card1Preview extends StatelessWidget {
  const Card1Preview({super.key});
  @override
  Widget build(BuildContext context) => const DrinkCard();
}
''');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('finds project root from nested file path', () {
      final nestedFile = p.join(tempDir.path, 'lib', 'ui', 'drink_card.dart');
      final project = ProjectScanner.findProjectRoot(nestedFile);

      expect(project, isNotNull);
      expect(p.canonicalize(project!.rootPath), p.canonicalize(tempDir.path));
      expect(project.packageName, 'pearl_sample');
      expect(
        p.canonicalize(project.packageConfigPath),
        p.canonicalize(p.join(tempDir.path, '.dart_tool', 'package_config.json')),
      );
    });

    test('scans project files and preview files matching Prevue contract', () async {
      final project = ProjectScanner.findProjectRoot(tempDir.path)!;
      final scanner = ProjectScanner();
      final index = await scanner.scan(project);

      final projectFiles = index.toProjectFilesJson();
      expect(projectFiles['root'], project.rootPath);
      expect(projectFiles['roots'], ['lib']);
      final filesMap = projectFiles['files'] as Map<String, List<String>>;
      expect(filesMap['drink_card.dart'], ['lib/ui/drink_card.dart']);
      expect(filesMap['pearl_previews.dart'], ['lib/pearl_previews.dart']);

      final previewFiles = index.toPreviewFilesJson();
      expect(previewFiles['ready'], isTrue);
      final filesList = previewFiles['files'] as List<Map<String, Object?>>;
      expect(filesList, hasLength(1));
      expect(filesList.single['rel'], 'lib/pearl_previews.dart');
      expect(filesList.single['module'], 'lib');
      expect(
        filesList.single['functions'],
        ['card0Preview', 'Card1Preview'],
      );
      final previews = filesList.single['previews'] as List<Map<String, Object?>>;
      expect(previews, [
        {'fn': 'card0Preview', 'calls': ['DrinkCard']},
        {'fn': 'Card1Preview', 'calls': ['DrinkCard']},
      ]);

      final composables = previewFiles['composables'] as List<Map<String, Object?>>;
      expect(
        composables.map((c) => c['name']),
        containsAll(['DrinkCard', 'Card1Preview']),
      );
    });
  });
}
