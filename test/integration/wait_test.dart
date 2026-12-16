import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/engine_project.dart';

const _file = 'lib/a_previews.dart';

String _preview(String text) =>
    '''
import 'package:flutter/material.dart';
import 'label.dart';

Widget aPreview() => const Column(children: [Text('$text'), Text(label)]);
''';

String _label(String text) => "const label = '$text';\n";

const _shortTimeout = Duration(milliseconds: 300);

void main() {
  late EngineProject project;

  setUpAll(() async {
    project = await EngineProject.create({
      _file: _preview('start'),
      'lib/label.dart': _label('label'),
      'assets/hello.txt': 'hello',
    }, pubspecFlutterSection: 'flutter:\n  assets: [assets/]\n');
  });
  tearDownAll(() => project.dispose());

  setUp(() async {
    await project.write(_file, _preview('before'));
    await project.write('lib/label.dart', _label('label'));
    final result = await project.show(_file);
    expect(textsOf(cardsOf(result).single), ['before', 'label']);
  });

  Future<Json> waitFor(List<String> files) => project.state.awaitRender(
    files: [for (final file in files) project.path(file)],
    timeout: _shortTimeout,
  );

  test('renders a save that the watcher has not seen yet', () async {
    await project.write(_file, _preview('after'));

    final result = await waitFor([_file]);

    expect(result['ok'], isTrue, reason: '$result');
    expect(textsOf(cardsOf(result).single), ['after', 'label']);
  });

  test('includes every other file that changed on the disk', () async {
    await project.write(_file, _preview('after'));
    await project.write('lib/label.dart', _label('new label'));

    final result = await waitFor([_file]);

    expect(textsOf(cardsOf(result).single), ['after', 'new label']);
  });

  test('gives the result of a save that the watcher has rendered', () async {
    await project.write(_file, _preview('after'));
    await project.state.syncDisk();

    final result = await waitFor([]);
    expect(result['ok'], isTrue, reason: '$result');
    expect(textsOf(cardsOf(result).single), ['after', 'label']);

    expect((await waitFor([]))['failure'], 'TIMEOUT');
  });

  test('does not block for a saved file that was already rendered', () async {
    await project.write(_file, _preview('after'));
    await project.show(_file);

    final result = await waitFor([_file]);

    expect(result['ok'], isTrue, reason: '$result');
    expect(result['unchanged'], isTrue);
    expect(textsOf(cardsOf(result).single), ['after', 'label']);
  });

  test('without a file it blocks until the next save', () async {
    final waiting = project.state.awaitRender(
      timeout: const Duration(seconds: 30),
    );
    await project.write(_file, _preview('after'));
    await project.state.syncDisk();

    final result = await waiting;
    expect(textsOf(cardsOf(result).single), ['after', 'label']);
  });

  test('without a file it times out when nobody saves', () async {
    final result = await waitFor([]);

    expect(result['ok'], isFalse);
    expect(result['failure'], 'TIMEOUT');
  });

  test('gives the compile error of a save, then the fixed picture', () async {
    await project.write(_file, 'Widget aPreview() => Broken(');
    await project.state.syncDisk();

    final broken = await waitFor([_file]);
    expect(broken['ok'], isFalse);
    expect(broken['failure'], 'COMPILE');
    expect((await waitFor([_file]))['ok'], isFalse);

    await project.write(_file, _preview('fixed'));
    final fixed = await waitFor([_file]);
    expect(fixed['ok'], isTrue, reason: '$fixed');
    expect(textsOf(cardsOf(fixed).single), ['fixed', 'label']);
  });

  test('redraws the board for a saved asset', () async {
    await project.write('assets/hello.txt', 'changed');
    final generation = project.state.boardGen;

    final result = await waitFor(['assets/hello.txt']);

    expect(result['ok'], isTrue, reason: '$result');
    // The engine restarts for an asset and must keep the current code.
    expect(textsOf(cardsOf(result).single), ['before', 'label']);
    expect(project.state.boardGen, greaterThan(generation));
  });

  test('fails for a file that does not exist', () async {
    final result = await waitFor(['lib/no_such_file.dart']);

    expect(result['ok'], isFalse);
    expect(result['failure'], 'NOT_FOUND');
  });

  test('a late watcher event does not draw the same save again', () async {
    await project.write(_file, _preview('after'));
    await waitFor([_file]);
    final generation = project.state.boardGen;

    await project.state.syncDisk();

    expect(project.state.boardGen, generation);
  });

  test('show renders a save that the watcher has not seen yet', () async {
    await project.write('lib/label.dart', _label('new label'));

    final result = await project.show(_file);

    expect(textsOf(cardsOf(result).single), ['before', 'new label']);
  });

  test('the command line renders a save', () async {
    final environment = {'FPREVUE_HOME': p.join(project.tempRoot.path, 'home')};
    Future<Json> fprevue(List<String> args) async {
      final result = await Process.run(
        Platform.resolvedExecutable,
        [p.absolute('bin', 'fprevue.dart'), ...args],
        workingDirectory: project.root.path,
        environment: environment,
      );
      expect(result.stdout, isNotEmpty, reason: '${result.stderr}');
      return jsonDecode(result.stdout as String) as Json;
    }

    addTearDown(() => fprevue(['stop']));
    await fprevue(['show', _file, '--no-open']);

    await project.write(_file, _preview('at once'));
    final atOnce = await fprevue(['wait', _file]);
    expect(textsOf(cardsOf(atOnce).single), ['at once', 'label']);

    await project.write(_file, _preview('later'));
    await Future<void>.delayed(const Duration(seconds: 2));
    final later = await fprevue(['wait']);
    expect(textsOf(cardsOf(later).single), ['later', 'label']);
  });
}
