import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:prevue_flutter/src/compiler/flutter_toolchain.dart';
import 'package:test/test.dart';

import '../support/engine_project.dart';

const _reports = '''
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

Widget filePreview() => const Loader(readFiles);

Widget plainPreview() => const Text('plain');

// @Preview(widthDp: 200, heightDp: 100)
Widget overflowPreview() => const Row(children: [SizedBox(width: 900)]);

Widget missingImagePreview() => Image.asset('assets/absent.png');

Widget missingTextPreview() => Loader(() => rootBundle.loadString('absent.txt'));

Widget badLayoutPreview() =>
    const SingleChildScrollView(child: Column(children: [Expanded(child: Text('x'))]));

Widget throwingPreview() => Loader(() async => throw StateError('load failed'));

Widget pluginPreview() =>
    Loader(() async => await const MethodChannel('demo').invokeMethod<String>('get') ?? '');

Widget networkPreview() => Image.network('http://127.0.0.1:1/absent.png');

Widget delayedPreview() => const Loader(loadSlowly);

Future<String> readFiles() async {
  final dir = await Directory.systemTemp.createTemp('prevue_report_');
  for (var i = 0; i < 20; i++) {
    await File('\${dir.path}/\$i').writeAsString('part \$i', flush: true);
  }
  final last = await File('\${dir.path}/19').readAsString();
  await dir.delete(recursive: true);
  return last;
}

Future<String> loadSlowly() async {
  await Future<void>.delayed(const Duration(milliseconds: 100));
  return 'DONE';
}

Widget spinnerPreview() => const Center(child: CircularProgressIndicator());

class Loader extends StatefulWidget {
  const Loader(this.load, {super.key});
  final Future<String> Function() load;
  @override
  State<Loader> createState() => _LoaderState();
}

class _LoaderState extends State<Loader> {
  String text = 'WAITING';
  @override
  void initState() {
    super.initState();
    run();
  }

  Future<void> run() async {
    final loaded = await widget.load();
    if (mounted) setState(() => text = loaded);
  }

  @override
  Widget build(BuildContext context) => Text(text);
}
''';

const _pubspec = '''
flutter:
  assets:
    - assets/
  fonts:
    - family: Own
      fonts:
        - asset: fonts/own.ttf
''';

const _error = '''
import 'package:flutter/material.dart';

// @Preview(widthDp: 100, heightDp: 100)
Widget errorPreview() => Column(children: [
  Text('fine'),
  Expanded(child: Builder(builder: (_) => throw StateError('build failed'))),
]);
''';

const _tap = '''
import 'package:flutter/material.dart';

class Tappable extends StatefulWidget {
  const Tappable({super.key});
  @override
  State<Tappable> createState() => _TappableState();
}

class _TappableState extends State<Tappable> {
  int taps = 0;
  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () {
      setState(() => taps++);
      if (taps == 1) throw StateError('tap failed');
    },
    child: SizedBox.expand(child: Text('taps:\$taps')),
  );
}

// @Preview(widthDp: 100, heightDp: 100)
Widget tapPreview() => const Tappable();
''';

const _assets = '''
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

// @Preview(widthDp: 20, heightDp: 20)
Widget picturePreview() => Image.asset('assets/dot.png', fit: BoxFit.fill);

// @Preview(widthDp: 200, heightDp: 40)
Widget ownFontPreview() =>
    const Text('Fonts', style: TextStyle(fontFamily: 'Own', fontSize: 24));

// @Preview(widthDp: 200, heightDp: 40)
Widget defaultFontPreview() => const Text('Fonts', style: TextStyle(fontSize: 24));

Widget textPreview() => FutureBuilder<String>(
  future: rootBundle.loadString('assets/hello.txt', cache: false),
  builder: (_, snapshot) => Text(snapshot.data ?? 'WAITING'),
);
''';

final _redDot = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
);
final _blueDot = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYPgPAAEDAQAIicLsAAAAAElFTkSuQmCC',
);

void main() {
  late EngineProject project;

  setUpAll(() async {
    project = await EngineProject.create({
      'lib/report_previews.dart': _reports,
      'lib/tap_previews.dart': _tap,
      'lib/asset_previews.dart': _assets,
      'assets/hello.txt': 'hello from a file',
      'lib/error_previews.dart': _error,
    }, pubspecFlutterSection: _pubspec);
    final sdkFonts = p.join(
      FlutterToolchain.resolve().flutterRoot,
      'bin/cache/artifacts/material_fonts',
    );
    await project.writeBytes(
      'fonts/own.ttf',
      File(p.join(sdkFonts, 'RobotoCondensed-Regular.ttf')).readAsBytesSync(),
    );
    await project.writeBytes('assets/dot.png', _redDot);
  });
  tearDownAll(() => project.dispose());

  Json cardNamed(Json result, String name) =>
      cardsOf(result).firstWhere((card) => card['previewId'] == name);
  List<Json> warningsOf(Json card) =>
      (card['warnings']! as List<Object?>).cast<Json>();

  group('a render result', () {
    late Json result;
    setUpAll(
      () async => result = await project.show('lib/report_previews.dart'),
    );

    test('is clean for a preview without problems', () {
      final card = cardNamed(result, 'plainPreview');
      expect(card['ok'], isTrue);
      expect(card['warnings'], isEmpty);
      expect(card['settled'], isTrue);
    });

    test('warns about an overflow', () {
      final card = cardNamed(result, 'overflowPreview');
      expect(card['ok'], isTrue);
      expect(warningsOf(card).single['kind'], 'OVERFLOW');
      expect(
        (result['warnings']! as List<Object?>).cast<Json>(),
        contains(containsPair('previewId', 'overflowPreview')),
      );
    });

    for (final (name, failure, message, hasPicture) in [
      ('missingImagePreview', 'ASSET', 'assets/absent.png', true),
      ('missingTextPreview', 'ASSET', 'absent.txt', true),
      ('badLayoutPreview', 'EXCEPTION', 'unbounded', false),
      ('throwingPreview', 'EXCEPTION', 'load failed', true),
    ]) {
      test('fails for $name', () {
        final card = cardNamed(result, name);
        expect(card['ok'], isFalse);
        expect(card['failure'], failure);
        expect(card['message'], contains(message));
        expect(card['image'], hasPicture ? isNotNull : isNull);
      });
    }

    test('warns about a plugin that has no implementation', () {
      final card = cardNamed(result, 'pluginPreview');
      expect(card['ok'], isTrue, reason: '$card');
      expect(warningsOf(card).single['kind'], 'PLATFORM_CHANNEL');
    });

    test('shows the state after the async work', () {
      final card = cardNamed(result, 'delayedPreview');
      expect(textsOf(card), ['DONE']);
      expect(card['settled'], isTrue);
    });

    test('warns about a network image that does not load', () {
      final card = cardNamed(result, 'networkPreview');
      expect(card['ok'], isTrue, reason: '$card');
      expect(warningsOf(card).single['kind'], 'NETWORK');
    });

    // The first preview of an engine: Flutter builds it outside of a frame.
    test('shows the state after a chain of file operations', () {
      final card = cardNamed(result, 'filePreview');
      expect(textsOf(card), ['part 19']);
      expect(card['settled'], isTrue);
    });

    test('is not settled while an animation runs', () {
      final card = cardNamed(result, 'spinnerPreview');
      expect(card['ok'], isTrue);
      expect(card['settled'], isFalse);
    });
  });

  test('a gesture that throws fails, and the next one can pass', () async {
    await project.show('lib/tap_previews.dart');

    final failed = await project.state.touch(x: 50, y: 50);
    expect(failed['ok'], isFalse);
    expect(failed['failure'], 'EXCEPTION');
    expect(failed['error'], contains('tap failed'));
    expect(textsOf(failed), ['taps:1']);

    final passed = await project.state.touch(x: 50, y: 50);
    expect(passed['ok'], isTrue, reason: '$passed');
    expect(textsOf(passed), ['taps:2']);
  });

  test(
    'a gesture does not hide an error that is still on the screen',
    () async {
      await project.show('lib/error_previews.dart');

      final result = await project.state.touch(x: 10, y: 10);

      expect(result['ok'], isFalse);
      expect(result['error'], contains('build failed'));
    },
  );

  test(
    'project assets and fonts load, and a changed asset is redrawn',
    () async {
      final result = await project.show('lib/asset_previews.dart');
      expect(result['ok'], isTrue, reason: '$result');
      final redPicture = pngOf(cardNamed(result, 'picturePreview'));
      expect(textsOf(cardNamed(result, 'textPreview')), ['hello from a file']);
      expect(
        pngOf(cardNamed(result, 'ownFontPreview')),
        isNot(pngOf(cardNamed(result, 'defaultFontPreview'))),
      );

      await project.writeBytes('assets/dot.png', _blueDot);
      await project.write('assets/hello.txt', 'changed');
      final changed = await project.show('lib/asset_previews.dart');

      expect(pngOf(cardNamed(changed, 'picturePreview')), isNot(redPicture));
      expect(textsOf(cardNamed(changed, 'textPreview')), ['changed']);
    },
  );
}
