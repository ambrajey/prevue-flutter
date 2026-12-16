import 'dart:io';

import 'package:test/test.dart';

import '../support/engine_project.dart';

String _widget(String name, String textExpression, {String imports = ''}) =>
    '''
import 'package:flutter/material.dart';
$imports
class $name extends StatelessWidget {
  const $name({super.key});
  @override
  Widget build(BuildContext context) => Text($textExpression);
}
''';

const _pair = '''
import 'package:flutter/material.dart';
import 'package:pearl_flutter/card_a.dart';
import 'package:pearl_flutter/card_b.dart';

Widget pairPreview() => const Column(children: [CardA(), CardB()]);
''';

const _importB = "import 'package:pearl_flutter/card_b.dart';";

void main() {
  late EngineProject project;

  setUp(() async {
    project = await EngineProject.create({
      'lib/card_a.dart': _widget('CardA', "'a1'"),
      'lib/card_b.dart': _widget('CardB', "'b1'"),
      'lib/pair_previews.dart': _pair,
    });
  });
  tearDown(() => project.dispose());

  List<String> pairTexts(Json result) => textsOf(cardsOf(result).single);

  test('a save of several files compiles every one', () async {
    expect(pairTexts(await project.show('lib/pair_previews.dart')), [
      'a1',
      'b1',
    ]);

    final saved = await project.save({
      'lib/card_a.dart': _widget('CardA', "'a2'"),
      'lib/card_b.dart': _widget('CardB', "'b2'"),
    });

    expect(saved['ok'], isTrue, reason: '$saved');
    expect(pairTexts(saved), ['a2', 'b2']);
  });

  test('a fix in another file keeps the change that did not compile', () async {
    await project.show('lib/pair_previews.dart');

    final clock = Stopwatch()..start();
    final broken = await project.save({
      'lib/card_a.dart': _widget('CardA', 'labelOfB()', imports: _importB),
    });
    expect(broken['failure'], 'COMPILE');
    expect(broken['message'], contains('labelOfB'));
    expect(clock.elapsed, lessThan(const Duration(seconds: 3)));

    final board = project.state.toCliBoardJson()!;
    final outdated = cardsOf({'board': board}).single;
    expect(outdated['stale'], isTrue);
    expect(outdated['ok'], isFalse);

    final fixed = await project.save({
      'lib/card_b.dart':
          "${_widget('CardB', "'b2'")}\nString labelOfB() => 'a2 from b';\n",
    });
    expect(fixed['ok'], isTrue, reason: '$fixed');
    expect(pairTexts(fixed), ['a2 from b', 'b2']);
    expect(cardsOf(fixed).single['stale'], isFalse);
  });

  test('a new broken file reports COMPILE and renders after the fix', () async {
    await project.show('lib/pair_previews.dart');

    const file = 'lib/new_previews.dart';
    String source(String expression) =>
        "import 'package:flutter/material.dart';\n"
        'Widget newPreview() => const Text($expression);\n';

    await project.save({file: source('undefinedName')});
    for (var i = 0; i < 2; i++) {
      final broken = await project.show(file);
      expect(broken['failure'], 'COMPILE');
      expect(broken['message'], contains('undefinedName'));
    }

    final fixed = await project.save({file: source("'new'")});
    expect(fixed['ok'], isTrue, reason: '$fixed');
    expect(textsOf(cardsOf(fixed).single), ['new']);
  });

  test('a broken or deleted file does not block the other files', () async {
    const other = 'lib/other_previews.dart';
    await project.write(
      other,
      "import 'package:flutter/material.dart';\n"
      "Widget otherPreview() => const Text('other');\n",
    );
    await project.show(other);
    await project.save({other: 'Widget otherPreview() => broken;'});

    expect(pairTexts(await project.show('lib/pair_previews.dart')), [
      'a1',
      'b1',
    ]);

    File(project.path(other)).deleteSync();
    await project.state.reloadFiles([project.path(other)]);
    final saved = await project.save({
      'lib/card_a.dart': _widget('CardA', "'a2'"),
    });
    expect(pairTexts(saved), ['a2', 'b1']);
  });

  test('a tab that was not redrawn after a save redraws when opened', () async {
    const other = 'lib/other_previews.dart';
    await project.write(
      other,
      "import 'package:flutter/material.dart';\n"
      "Widget otherPreview() => const Text('other');\n",
    );
    await project.show('lib/pair_previews.dart');
    await project.show(other);
    await project.save({'lib/card_a.dart': _widget('CardA', "'a2'")});

    await project.state.switchTab(project.path('lib/pair_previews.dart'));

    final card = cardsOf({'board': project.state.toCliBoardJson()}).single;
    expect(card['stale'], isFalse);
    expect(textsOf(card), ['a2', 'b1']);
  });

  test(
    'a change that the VM cannot reload still reaches the picture',
    () async {
      const file = 'lib/label_previews.dart';
      const head = "import 'package:flutter/material.dart';";
      await project.write(file, '''
$head
class Label {
  const Label(this.text, this.size);
  final String text;
  final int size;
}
const label = Label('before', 1);
Widget labelPreview() => Text(label.text);
''');
      expect((await project.show(file))['ok'], isTrue);

      final saved = await project.save({
        file:
            '''
$head
class Label {
  const Label(this.text);
  final String text;
}
const label = Label('after');
Widget labelPreview() => Text(label.text);
''',
      });

      expect(saved['ok'], isTrue, reason: '$saved');
      expect(textsOf(cardsOf(saved).single), ['after']);
    },
  );
}
