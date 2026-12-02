import 'package:prevue_flutter/src/discovery/preview_locator.dart';
import 'package:test/test.dart';

void main() {
  group('PreviewLocator', () {
    final locator = PreviewLocator();

    test('discovers top-level @Preview functions with named parameters', () {
      const source = '''
import 'package:flutter/widgets.dart';
import 'package:prevue_flutter/prevue_flutter.dart';

@Preview(
  name: 'Dark Card',
  group: 'Cards',
  widthDp: 360,
  heightDp: 640,
  device: 'ip18pro',
  showSystemUi: true,
)
Widget drinkCardDarkPreview() {
  return const DrinkCard(
    title: 'Taro Milk Tea',
    badge: StatusBadge(),
  );
}
''';

      final results = locator.locateInSource(
        source,
        filePath: '/app/lib/cards.dart',
      );

      expect(results, hasLength(1));
      final p = results.single;
      expect(p.symbolName, 'drinkCardDarkPreview');
      expect(p.displayName, 'Dark Card');
      expect(p.group, 'Cards');
      expect(p.kind, PreviewKind.function);
      expect(p.widthDp, 360.0);
      expect(p.heightDp, 640.0);
      expect(p.device, 'ip18pro');
      expect(p.showSystemUi, isTrue);
      expect(p.filePath, '/app/lib/cards.dart');
      expect(p.lineNumber, 12);
      expect(p.calls, containsAllInOrder(['DrinkCard', 'StatusBadge']));
    });

    test('discovers zero-config comment // @Preview(...) and @preview', () {
      const source = '''
import 'package:flutter/material.dart';

// @Preview(name: 'Header', widthDp: 360, heightDp: 220)
Widget pearlHeader() => const PearlHeader(child: BrandLogo());

@preview
Widget simpleBadge() => const StatusBadge();
''';

      final results = locator.locateInSource(
        source,
        filePath: '/app/lib/header.dart',
      );

      expect(results, hasLength(2));
      expect(results[0].symbolName, 'pearlHeader');
      expect(results[0].displayName, 'Header');
      expect(results[0].widthDp, 360.0);
      expect(results[0].heightDp, 220.0);
      expect(results[0].lineNumber, 4);
      expect(results[0].calls, containsAll(['PearlHeader', 'BrandLogo']));

      expect(results[1].symbolName, 'simpleBadge');
      expect(results[1].displayName, 'simpleBadge');
      expect(results[1].lineNumber, 7);
      expect(results[1].calls, contains('StatusBadge'));
    });

    test('discovers StatelessWidget and StatefulWidget preview classes', () {
      const source = '''
import 'package:flutter/material.dart';

@Preview(widthDp: 320, heightDp: 240)
class InteractiveCounterPreview extends StatefulWidget {
  const InteractiveCounterPreview({super.key});

  @override
  State<InteractiveCounterPreview> createState() => _InteractiveCounterPreviewState();
}

class _InteractiveCounterPreviewState extends State<InteractiveCounterPreview> {
  @override
  Widget build(BuildContext context) {
    return Column(children: const [PearlCounterButton(), Text('Tap')]);
  }
}

class UnannotatedCardPreview extends StatelessWidget {
  const UnannotatedCardPreview({super.key});

  @override
  Widget build(BuildContext context) => const DrinkCard();
}
''';

      final results = locator.locateInSource(
        source,
        filePath: '/app/lib/previews.dart',
      );

      expect(results, hasLength(2));

      expect(results[0].symbolName, 'InteractiveCounterPreview');
      expect(results[0].kind, PreviewKind.widgetClass);
      expect(results[0].widthDp, 320.0);
      expect(results[0].heightDp, 240.0);
      expect(results[0].lineNumber, 4);
      expect(results[0].calls, containsAll(['Column', 'PearlCounterButton', 'Text']));

      expect(results[1].symbolName, 'UnannotatedCardPreview');
      expect(results[1].kind, PreviewKind.widgetClass);
      expect(results[1].lineNumber, 18);
      expect(results[1].calls, contains('DrinkCard'));
    });

    test('supports multiple @Preview annotations on a single symbol (multipreview)', () {
      const source = '''
// @Preview(name: 'Phone', widthDp: 360, heightDp: 640)
// @Preview(name: 'Tablet', widthDp: 800, heightDp: 600)
Widget adaptiveScreen() => const AdaptiveBody();
''';

      final results = locator.locateInSource(
        source,
        filePath: '/app/lib/adaptive.dart',
      );

      expect(results, hasLength(2));
      expect(results[0].symbolName, 'adaptiveScreen');
      expect(results[0].displayName, 'Phone');
      expect(results[0].id, isNot(equals(results[1].id)));
      expect(results[1].symbolName, 'adaptiveScreen');
      expect(results[1].displayName, 'Tablet');
      expect(results[1].widthDp, 800.0);
    });

    test('ignores functions with required parameters or private classes', () {
      const source = '''
Widget buildItem(String title) => Text(title);

class _PrivatePreview extends StatelessWidget {
  @override
  Widget build(BuildContext context) => const SizedBox();
}

Widget previewWithDefaults({String label = 'Hi'}) => Text(label);
''';

      final results = locator.locateInSource(
        source,
        filePath: '/app/lib/ignored.dart',
      );

      expect(results, hasLength(1));
      expect(results.single.symbolName, 'previewWithDefaults');
    });

    test('extracts defined widgets in file for composable index', () {
      const source = '''
class DrinkCard extends StatelessWidget {
  const DrinkCard({super.key, required this.name});
  final String name;
  @override
  Widget build(BuildContext context) => Container();
}

class _InternalHelper extends StatelessWidget {
  @override
  Widget build(BuildContext context) => SizedBox();
}
''';

      final widgets = locator.locateDefinedWidgets(source);
      expect(widgets, ['DrinkCard']);
    });
  });
}
