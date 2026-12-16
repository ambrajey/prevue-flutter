import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:prevue_flutter/src/compiler/asset_layout.dart';
import 'package:prevue_flutter/src/discovery/project_scanner.dart';
import 'package:test/test.dart';

void main() {
  late Directory temp;
  late AssetLayout layout;

  void write(String path, String content) => File(p.join(temp.path, path))
    ..createSync(recursive: true)
    ..writeAsStringSync(content);
  String read(String path) =>
      File(p.join(layout.directory.path, path)).readAsStringSync();

  setUp(() {
    temp = Directory.systemTemp.createTempSync('prevue_assets_');
    write('app/pubspec.yaml', '''
name: app
flutter:
  assets:
    - images/
    - path: config/app.json
      flavors: [dev]
    - packages/icons/extra.txt
  fonts:
    - family: Brand
      fonts:
        - asset: fonts/brand.ttf
          weight: 700
''');
    write('app/images/logo.txt', 'logo');
    write('app/images/2.0x/logo.txt', 'logo at 2x');
    write('app/images/nested/hidden.txt', 'not declared');
    write('app/config/app.json', '{}');
    write('app/fonts/brand.ttf', 'brand font');
    write('icons/pubspec.yaml', '''
name: icons
flutter:
  assets: [assets/star.txt]
  fonts:
    - family: Icons
      fonts:
        - asset: assets/icons.ttf
''');
    write('icons/assets/star.txt', 'star');
    write('icons/assets/icons.ttf', 'icon font');
    write('icons/lib/extra.txt', 'extra');
    write(
      'app/.dart_tool/package_config.json',
      jsonEncode({
        'configVersion': 2,
        'packages': [
          {'name': 'app', 'rootUri': '../', 'packageUri': 'lib/'},
          {'name': 'icons', 'rootUri': '../../icons', 'packageUri': 'lib/'},
        ],
      }),
    );
    layout = AssetLayout(
      project: ProjectScanner.findProjectRoot(p.join(temp.path, 'app'))!,
      directory: Directory(p.join(temp.path, 'out')),
    );
  });
  tearDown(() => temp.deleteSync(recursive: true));

  test('links the assets of the application and of its packages', () {
    expect(layout.refresh(), isTrue);

    expect(read('images/logo.txt'), 'logo');
    expect(read('images/2.0x/logo.txt'), 'logo at 2x');
    expect(read('config/app.json'), '{}');
    expect(read('packages/icons/assets/star.txt'), 'star');
    expect(read('packages/icons/extra.txt'), 'extra');
    final manifest = jsonDecode(read('AssetManifest.json')) as Map;
    expect(manifest['images/logo.txt'], [
      {'asset': 'images/logo.txt'},
      {'asset': 'images/2.0x/logo.txt', 'dpr': 2.0},
    ]);
  });

  test('leaves out a file that no pubspec declares', () {
    layout.refresh();

    expect(
      File(
        p.join(layout.directory.path, 'images/nested/hidden.txt'),
      ).existsSync(),
      isFalse,
    );
  });

  test('lists the fonts, with the package prefix for a dependency', () {
    layout.refresh();

    expect(jsonDecode(read('FontManifest.json')), [
      {
        'family': 'Brand',
        'fonts': [
          {'asset': 'fonts/brand.ttf', 'weight': 700},
        ],
      },
      {
        'family': 'packages/icons/Icons',
        'fonts': [
          {'asset': 'packages/icons/assets/icons.ttf'},
        ],
      },
    ]);
    expect(read('packages/icons/assets/icons.ttf'), 'icon font');
  });

  test('reports a change only when a declared file changes', () {
    layout.refresh();
    expect(layout.refresh(), isFalse);

    write('app/images/nested/hidden.txt', 'still not declared');
    expect(layout.refresh(), isFalse);

    write('app/images/logo.txt', 'a new logo');
    expect(layout.refresh(), isTrue);
    expect(read('images/logo.txt'), 'a new logo');

    write('app/images/banner.txt', 'a new file');
    expect(layout.refresh(), isTrue);
    expect(read('images/banner.txt'), 'a new file');
  });
}
