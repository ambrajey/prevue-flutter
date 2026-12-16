import 'package:test/test.dart';

import '../support/engine_project.dart';

const _states = '''
import 'package:flutter/material.dart';

class NameField extends StatefulWidget {
  const NameField({super.key, required this.initial});
  final String initial;
  @override
  State<NameField> createState() => _NameFieldState();
}

class _NameFieldState extends State<NameField> {
  late final controller = TextEditingController(text: widget.initial);
  @override
  Widget build(BuildContext context) => TextField(controller: controller);
}

Widget emptyPreview() => const NameField(initial: '');
Widget filledPreview() => const NameField(initial: 'Jane Doe');
Widget longPreview() => const NameField(initial: 'A very long name');
''';

const _counters = '''
import 'package:flutter/material.dart';

class Counter extends StatefulWidget {
  const Counter(this.label, {super.key});
  final String label;
  @override
  State<Counter> createState() => _CounterState();
}

class _CounterState extends State<Counter> {
  int taps = 0;
  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () => setState(() => taps++),
    child: SizedBox.expand(child: Text('\${widget.label}:\$taps')),
  );
}

// @Preview(widthDp: 100, heightDp: 100)
Widget firstPreview() => const Counter('first');
// @Preview(widthDp: 100, heightDp: 100)
Widget lastPreview() => const Counter('last');
''';

String _home(String text) =>
    '''
import 'package:flutter/material.dart';
Widget homePreview() => const Text('$text');
''';

void main() {
  late EngineProject project;

  setUpAll(() async {
    project = await EngineProject.create({
      'lib/states_previews.dart': _states,
      'lib/counter_previews.dart': _counters,
      'lib/patient/home_previews.dart': _home('patient'),
      'lib/doctor/home_previews.dart': _home('doctor'),
    });
  });
  tearDownAll(() => project.dispose());

  test('each card starts with its own widget state', () async {
    final cards = cardsOf(await project.show('lib/states_previews.dart'));

    expect(cards.map((card) => textsOf(card).single), [
      '',
      'Jane Doe',
      'A very long name',
    ]);
    expect(pngOf(cards[0]), isNot(pngOf(cards[1])));
  });

  test('two files can declare a preview with the same name', () async {
    final patient = cardsOf(
      await project.show('lib/patient/home_previews.dart'),
    ).single;
    final doctor = cardsOf(
      await project.show('lib/doctor/home_previews.dart'),
    ).single;

    expect(textsOf(patient), ['patient']);
    expect(textsOf(doctor), ['doctor']);
    expect(patient['previewId'], 'homePreview');

    final byName = await project.state.show('homePreview');
    expect(byName['failure'], 'AMBIGUOUS');
    expect(byName['message'], contains('lib/patient/home_previews.dart'));
    expect(byName['message'], contains('lib/doctor/home_previews.dart'));
  });

  test(
    'a touch acts on the selected card, not on the last drawn one',
    () async {
      final cards = cardsOf(await project.show('lib/counter_previews.dart'));
      expect(textsOf(cards[1]), ['last:0']);

      final once = await project.state.touch(x: 50, y: 50);
      expect(textsOf(once), ['first:1']);
      expect(once['remounted'], isTrue);

      final twice = await project.state.touch(x: 50, y: 50);
      expect(textsOf(twice), ['first:2']);
      expect(twice['remounted'], isFalse);
      expect(textsOf(cards[1]), ['last:0']);

      await project.save({'lib/counter_previews.dart': '$_counters// saved\n'});
      expect(textsOf(await project.state.touch(x: 50, y: 50)), ['first:1']);
    },
  );
}
