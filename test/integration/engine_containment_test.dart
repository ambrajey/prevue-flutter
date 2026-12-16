import 'package:test/test.dart';

import '../support/engine_project.dart';

const _plugin = '''
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class PluginUserPreview extends StatefulWidget {
  const PluginUserPreview({super.key});
  @override
  State<PluginUserPreview> createState() => _PluginUserPreviewState();
}

class _PluginUserPreviewState extends State<PluginUserPreview> {
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() =>
      const MethodChannel('demo/plugin').invokeMethod<void>('get');

  @override
  Widget build(BuildContext context) => const Text('uses a plugin');
}

Widget plainPreview() => const Text('plain');
''';

const _exit = '''
import 'dart:io';
import 'package:flutter/material.dart';

Widget killerPreview() {
  exit(7);
}

Widget survivorPreview() => const Text('survivor');
''';

const _loop = '''
import 'package:flutter/material.dart';

Widget loopPreview() {
  while (true) {}
}
''';

String _label(String name) =>
    '''
import 'package:flutter/material.dart';
Widget ${name}Preview() => const Text('$name');
''';

void main() {
  late EngineProject project;

  setUpAll(() async {
    project = await EngineProject.create({
      'lib/plugin_previews.dart': _plugin,
      'lib/exit_previews.dart': _exit,
      'lib/loop_previews.dart': _loop,
      for (final name in ['one', 'two', 'three'])
        'lib/${name}_previews.dart': _label(name),
    }, harnessTimeout: const Duration(seconds: 5));
  });
  tearDownAll(() => project.dispose());

  test('an uncaught async error does not stop the engine', () async {
    for (var i = 0; i < 2; i++) {
      final cards = cardsOf(await project.show('lib/plugin_previews.dart'));
      expect(textsOf(cards[0]), ['uses a plugin']);
      expect(textsOf(cards[1]), ['plain']);
    }
  });

  test('a dead engine fails its own card and the next card renders', () async {
    final cards = cardsOf(await project.show('lib/exit_previews.dart'));

    expect(cards[0]['ok'], isFalse);
    expect(cards[0]['failure'], 'ENGINE_CRASH');
    expect(cards[1]['ok'], isTrue, reason: '${cards[1]}');
    expect(textsOf(cards[1]), ['survivor']);

    final fixed = await project.save({
      'lib/exit_previews.dart': _exit.replaceFirst(
        'exit(7);',
        "return const Text('fixed');",
      ),
    });
    expect(fixed['ok'], isTrue, reason: '$fixed');
    expect(textsOf(cardsOf(fixed)[0]), ['fixed']);
  });

  test('an endless build fails in time and frees the engine', () async {
    final stuck = cardsOf(await project.show('lib/loop_previews.dart')).single;
    expect(stuck['ok'], isFalse);
    expect(stuck['failure'], 'TIMEOUT');

    final next = cardsOf(await project.show('lib/one_previews.dart')).single;
    expect(textsOf(next), ['one']);
  });

  test('parallel show requests each get their own file', () async {
    final names = ['one', 'two', 'three'];
    final results = await Future.wait([
      for (final name in names) project.show('lib/${name}_previews.dart'),
    ]);

    for (var i = 0; i < names.length; i++) {
      final card = cardsOf(results[i]).single;
      expect(card['ok'], isTrue, reason: '$card');
      expect(textsOf(card), [names[i]]);
    }
  });
}
