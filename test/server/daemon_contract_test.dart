import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:prevue_flutter/src/devices/device_specs.dart';
import 'package:prevue_flutter/src/discovery/preview_locator.dart';
import 'package:prevue_flutter/src/discovery/project_scanner.dart';
import 'package:prevue_flutter/src/server/daemon_server.dart';
import 'package:prevue_flutter/src/server/daemon_state.dart';
import 'package:test/test.dart';

class FakeRenderBackend implements PreviewRenderBackend {
  int renderCalls = 0;
  int touchCalls = 0;
  int scrollCalls = 0;
  int typeCalls = 0;
  String? lastTouchAt;
  String? lastScrollUntil;
  bool? lastShowSystemUi;
  String? lastLookBar;
  double? lastWidthDp;
  double? lastHeightDp;

  static final List<int> fakePngBytes = [
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  ];

  @override
  Future<RenderCardOutcome> renderPreview({
    required PreviewDefinition preview,
    required String imagePath,
    required String treePath,
    required double widthDp,
    required double heightDp,
    required double pixelRatio,
    InsetEdges? padding,
    bool showSystemUi = false,
    String lookBar = 'aosp',
  }) async {
    renderCalls++;
    lastWidthDp = widthDp;
    lastHeightDp = heightDp;
    lastShowSystemUi = showSystemUi;
    lastLookBar = lookBar;
    await _writeFakeArtifacts(
      previewId: preview.id,
      filePath: preview.filePath,
      imagePath: imagePath,
      treePath: treePath,
      widthPx: (widthDp * pixelRatio).round(),
      heightPx: (heightDp * pixelRatio).round(),
    );
    return RenderCardOutcome(
      ok: true,
      widthPx: (widthDp * pixelRatio).round(),
      heightPx: (heightDp * pixelRatio).round(),
      renderMs: 12,
    );
  }

  @override
  Future<ReloadOutcome> reloadFile({
    required String filePath,
    required List<PreviewDefinition> previews,
  }) async {
    return const ReloadOutcome(ok: true, compileMs: 45);
  }

  @override
  Future<InteractionOutcome> touch({
    required String previewId,
    required String filePath,
    required String imagePath,
    required String treePath,
    required double widthDp,
    required double heightDp,
    required double pixelRatio,
    String? at,
    int? x,
    int? y,
  }) async {
    touchCalls++;
    lastTouchAt = at;
    await _writeFakeArtifacts(
      previewId: previewId,
      filePath: filePath,
      imagePath: imagePath,
      treePath: treePath,
      widthPx: (widthDp * pixelRatio).round(),
      heightPx: (heightDp * pixelRatio).round(),
    );
    return InteractionOutcome(
      ok: true,
      widthPx: (widthDp * pixelRatio).round(),
      heightPx: (heightDp * pixelRatio).round(),
      renderMs: 8,
      aim: at == null
          ? null
          : {
              'at': at,
              'index': 1,
              'of': 1,
              'name': 'ElevatedButton',
              'bounds': [10, 20, 110, 60],
              'point': [60, 40],
            },
    );
  }

  @override
  Future<InteractionOutcome> scroll({
    required String previewId,
    required String filePath,
    required String imagePath,
    required String treePath,
    required double widthDp,
    required double heightDp,
    required double pixelRatio,
    double? screens,
    bool horizontal = false,
    String? at,
    String? until,
  }) async {
    scrollCalls++;
    lastScrollUntil = until;
    await _writeFakeArtifacts(
      previewId: previewId,
      filePath: filePath,
      imagePath: imagePath,
      treePath: treePath,
      widthPx: (widthDp * pixelRatio).round(),
      heightPx: (heightDp * pixelRatio).round(),
    );
    return InteractionOutcome(
      ok: true,
      widthPx: (widthDp * pixelRatio).round(),
      heightPx: (heightDp * pixelRatio).round(),
      renderMs: 9,
      extra: {
        'moved': true,
        'appeared': const [
          {'text': 'Drink', 'name': 'Text', 'at': 'pearl_previews.dart:12'}
        ],
        'disappeared': const <Object?>[],
        'passed': const <Object?>[],
        if (until != null)
          'found': {
            'text': until,
            'name': 'Text',
            'at': 'pearl_previews.dart:12',
          },
        'container': {
          'axis': horizontal ? 'horizontal' : 'vertical',
          'pixels': 240.0,
          'canScrollForward': true,
          'canScrollBackward': true,
        },
      },
    );
  }

  @override
  Future<InteractionOutcome> type({
    required String previewId,
    required String filePath,
    required String imagePath,
    required String treePath,
    required double widthDp,
    required double heightDp,
    required double pixelRatio,
    required String text,
  }) async {
    typeCalls++;
    await _writeFakeArtifacts(
      previewId: previewId,
      filePath: filePath,
      imagePath: imagePath,
      treePath: treePath,
      widthPx: (widthDp * pixelRatio).round(),
      heightPx: (heightDp * pixelRatio).round(),
    );
    return InteractionOutcome(
      ok: true,
      widthPx: (widthDp * pixelRatio).round(),
      heightPx: (heightDp * pixelRatio).round(),
      renderMs: 7,
    );
  }

  Future<void> _writeFakeArtifacts({
    required String previewId,
    required String filePath,
    required String imagePath,
    required String treePath,
    required int widthPx,
    required int heightPx,
  }) async {
    await File(imagePath).parent.create(recursive: true);
    await File(imagePath).writeAsBytes(fakePngBytes, flush: true);
    await File(treePath).writeAsString(
      jsonEncode({
        'previewId': previewId,
        'image': imagePath,
        'imageSize': [widthPx, heightPx],
        'composeViewInfo': [
          {
            'name': 'DrinkCard',
            'fileName': p.basename(filePath),
            'file': filePath,
            'lineNumber': 12,
            'origin': 'project',
            'bounds': [0, 0, widthPx, heightPx],
            'modifiers': [
              {'name': 'padding', 'value': 'EdgeInsets.all(12.0)'},
            ],
            'children': [],
          },
        ],
      }),
      flush: true,
    );
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  group('DaemonServer HTTP & SSE contracts', () {
    late Directory repoDir;
    late Directory outDir;
    late FakeRenderBackend backend;
    late DaemonState state;
    late DaemonServer server;
    late HttpClient client;
    late String previewFile;

    setUp(() async {
      repoDir = await Directory.systemTemp.createTemp('prevue_daemon_repo_');
      outDir = await Directory.systemTemp.createTemp('prevue_daemon_out_');
      await File(p.join(repoDir.path, 'pubspec.yaml')).writeAsString('''
name: pearl_flutter
version: 0.1.0
''');
      await Directory(p.join(repoDir.path, '.dart_tool')).create();
      await File(p.join(repoDir.path, '.dart_tool', 'package_config.json'))
          .writeAsString('{"configVersion": 2, "packages": []}');
      await Directory(p.join(repoDir.path, 'lib')).create();

      previewFile = p.join(repoDir.path, 'lib', 'pearl_previews.dart');
      await File(previewFile).writeAsString('''
// @Preview(name: 'Card0', widthDp: 250, heightDp: 290)
Widget card0Preview() => const DrinkCard();

// @Preview(name: 'Card1', widthDp: 320, heightDp: 240)
Widget card1Preview() => const InteractiveCup();
''');

      final project = ProjectScanner.findProjectRoot(repoDir.path)!;
      final index = await ProjectScanner().scan(project);
      final devices = DeviceSpecs.loadFromDirectory(
        p.join(Directory.current.path, 'plugin', 'devices'),
      );
      backend = FakeRenderBackend();
      state = DaemonState(
        project: project,
        index: index,
        devices: devices,
        outDir: outDir,
        viewerDir: Directory(p.join(Directory.current.path, 'plugin', 'viewer')),
        backend: backend,
      );
      server = DaemonServer(state: state, port: 0);
      await server.start();
      client = HttpClient();
    });

    tearDown(() async {
      client.close(force: true);
      await server.stop();
      if (await repoDir.exists()) await repoDir.delete(recursive: true);
      if (await outDir.exists()) await outDir.delete(recursive: true);
    });

    Future<(int, Map<String, Object?>)> postJson(
      String path,
      Map<String, Object?> body,
    ) async {
      final req = await client.post('127.0.0.1', server.port, path);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
      final res = await req.close();
      final text = await utf8.decoder.bind(res).join();
      return (res.statusCode, jsonDecode(text) as Map<String, Object?>);
    }

    Future<(int, String)> getRaw(String path) async {
      final req = await client.get('127.0.0.1', server.port, path);
      final res = await req.close();
      final text = await utf8.decoder.bind(res).join();
      return (res.statusCode, text);
    }

    test('serves health, identity, app, static viewer, and file indexes', () async {
      final (daemonCode, _) = await getRaw('/daemon');
      expect(daemonCode, 200);

      final (idCode, idRaw) = await getRaw('/identity');
      expect(idCode, 200);
      expect((jsonDecode(idRaw) as Map)['root'], state.project.rootPath);

      final (appCode, appRaw) = await getRaw('/app.json');
      expect(appCode, 200);
      final appJson = jsonDecode(appRaw) as Map<String, Object?>;
      expect(appJson['name'], 'pearl_flutter');
      expect(appJson['prevue'], isNotEmpty);

      final (pfCode, pfRaw) = await getRaw('/project-files.json');
      expect(pfCode, 200);
      final pfJson = jsonDecode(pfRaw) as Map<String, Object?>;
      expect((pfJson['files'] as Map)['pearl_previews.dart'], ['lib/pearl_previews.dart']);

      final (prvCode, prvRaw) = await getRaw('/preview-files.json');
      expect(prvCode, 200);
      final prvJson = jsonDecode(prvRaw) as Map<String, Object?>;
      expect(prvJson['ready'], isTrue);
      expect((prvJson['files'] as List), hasLength(1));

      final (htmlCode, htmlBody) = await getRaw('/index.html');
      expect(htmlCode, 200);
      expect(htmlBody.toLowerCase(), contains('<!doctype html>'));
    });

    test('POST /show opens board, renders cards, broadcasts SSE, and serves PNG + viewinfo', () async {
      final sseReq = await client.get('127.0.0.1', server.port, '/events');
      final sseRes = await sseReq.close();
      expect(sseRes.statusCode, 200);
      expect(sseRes.headers.contentType?.mimeType, 'text/event-stream');

      final sseEvents = <Map<String, Object?>>[];
      final sub = sseRes
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
        (line) {
          if (line.startsWith('data: ')) {
            sseEvents.add(jsonDecode(line.substring(6)) as Map<String, Object?>);
          }
        },
        onError: (_) {},
      );

      final (code, showRes) = await postJson('/show', {
        'target': previewFile,
        'by': 'cli',
      });
      expect(code, 200);
      expect(showRes['ok'], isTrue);
      expect(backend.renderCalls, 2);

      final board = showRes['board'] as Map<String, Object?>;
      final cards = board['cards'] as List<Object?>;
      expect(cards, hasLength(2));

      final (stateCode, stateRaw) = await getRaw('/viewer/state');
      expect(stateCode, 200);
      final viewerState = jsonDecode(stateRaw) as Map<String, Object?>;
      expect(viewerState['screen'], 'board');
      expect((viewerState['tabs'] as List), hasLength(1));

      final firstCard = ((viewerState['board'] as Map)['groups'] as List)[0] as Map;
      final imageUrl = ((firstCard['cards'] as List)[0] as Map)['imageUrl'] as String;
      final treeUrl = ((firstCard['cards'] as List)[0] as Map)['treeUrl'] as String;

      final imgReq = await client.get('127.0.0.1', server.port, imageUrl);
      final imgRes = await imgReq.close();
      expect(imgRes.statusCode, 200);
      expect(imgRes.headers.contentType?.mimeType, 'image/png');

      final (treeCode, treeRaw) = await getRaw(treeUrl);
      expect(treeCode, 200);
      final treeJson = jsonDecode(treeRaw) as Map<String, Object?>;
      expect(treeJson['composeViewInfo'], isA<List<Object?>>());

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        sseEvents.any(
          (e) =>
              e['type'] == 'state' &&
              (e['state'] as Map)['screen'] == 'board',
        ),
        isTrue,
      );
      await sub.cancel();
    });

    test('POST /viewer/point and GET /selection track pointed widget', () async {
      await postJson('/show', {'target': previewFile});

      final (missingCode, _) = await getRaw('/selection');
      expect(missingCode, 404);

      final (pointCode, pointRes) = await postJson('/viewer/point', {
        'fileName': 'pearl_previews.dart',
        'line': 12,
        'node': 'DrinkCard',
        'chain': ['MaterialApp', 'DrinkCard'],
        'userChain': ['DrinkCard'],
        'bounds': [0, 0, 500, 580],
        'previewId': 'card0Preview',
      });
      expect(pointCode, 200);
      expect(pointRes['ok'], isTrue);
      expect(pointRes['ref'], '@$previewFile#L12');
      expect(pointRes['file'], previewFile);
      expect(pointRes['line'], 12);

      final (selCode, selRaw) = await getRaw('/selection');
      expect(selCode, 200);
      final selJson = jsonDecode(selRaw) as Map<String, Object?>;
      expect(selJson['ref'], '@$previewFile#L12');
    });

    test('focus, resize to device, touch, scroll, type, and exit focus work end-to-end', () async {
      await postJson('/show', {'target': previewFile});

      final (focusCode, focusRes) = await postJson('/focus', {
        'index': 1,
        'interactive': true,
        'device': 'ip18pro',
      });
      expect(focusCode, 200);
      expect(focusRes['ok'], isTrue);
      expect(focusRes['interactive'], isTrue);
      expect(backend.lastWidthDp, closeTo(402.0, 0.1));
      expect(backend.lastHeightDp, closeTo(874.0, 0.1));

      final (_, viewerRaw) = await getRaw('/viewer/state');
      final viewerState = jsonDecode(viewerRaw) as Map<String, Object?>;
      expect(viewerState['screen'], 'focus');
      final focusObj = viewerState['focus'] as Map<String, Object?>;
      expect((focusObj['size'] as Map)['device'], 'ip18pro');
      expect(focusObj['deviceInsets'], isA<Map<String, Object?>>());

      final (touchCode, touchRes) = await postJson('/touch', {
        'at': 'pearl_previews.dart:5',
      });
      expect(touchCode, 200);
      expect(touchRes['ok'], isTrue);
      expect(backend.touchCalls, 1);
      expect(backend.lastTouchAt, 'pearl_previews.dart:5');

      final (scrollCode, scrollRes) = await postJson('/scroll', {
        'screens': 1.0,
      });
      expect(scrollCode, 200);
      expect(scrollRes['moved'], isTrue);
      expect(backend.scrollCalls, 1);

      final (typeCode, typeRes) = await postJson('/type', {
        'text': 'Matcha',
      });
      expect(typeCode, 200);
      expect(typeRes['ok'], isTrue);
      expect(backend.typeCalls, 1);

      final (exitCode, exitRes) = await postJson('/focus', {
        'index': 1,
        'interactive': false,
      });
      expect(exitCode, 200);
      expect(exitRes['interactive'], isFalse);

      final (galleryCode, galleryRaw) = await getRaw(
        '/gallery/card?file=${Uri.encodeQueryComponent(previewFile)}',
      );
      expect(galleryCode, 200);
      final galleryJson = jsonDecode(galleryRaw) as Map<String, Object?>;
      expect(galleryJson['sheets'], 2);
      expect((galleryJson['front'] as List), hasLength(2));
    });

    test('streams live multipart PNG frames on /stream, handles /stream/viewport, /card, and scroll --until', () async {
      await postJson('/show', {'target': previewFile});
      final initialRenders = backend.renderCalls;

      final (cardCode, cardRes) = await postJson('/card', {
        'index': 0,
        'force': true,
      });
      expect(cardCode, 200);
      expect(cardRes['ok'], isTrue);
      expect(backend.renderCalls, initialRenders + 1);

      await postJson('/focus', {
        'index': 1,
        'interactive': true,
        'device': 'ip18pro',
        'systemUi': 'on',
      });
      expect(backend.lastShowSystemUi, isTrue);
      expect(backend.lastLookBar, 'ios');

      final (_, viewerRaw) = await getRaw('/viewer/state');
      final viewerState = jsonDecode(viewerRaw) as Map<String, Object?>;
      final focusObj = viewerState['focus'] as Map<String, Object?>;
      expect(focusObj['streamUrl'], startsWith('/stream?t='));

      final (vpCode, vpRes) = await postJson('/stream/viewport', {
        'width': 400,
        'viewer': 'testviewer',
      });
      expect(vpCode, 200);
      expect(vpRes['ok'], isTrue);

      final streamReq = await client.get('127.0.0.1', server.port, '/stream?v=testviewer');
      final streamRes = await streamReq.close();
      expect(streamRes.statusCode, 200);
      expect(
        streamRes.headers.value(HttpHeaders.contentTypeHeader),
        contains('multipart/x-mixed-replace; boundary=prevueframe'),
      );

      final chunks = <int>[];
      final gotFrame = Completer<void>();
      final sub = streamRes.listen((data) {
        chunks.addAll(data);
        if (!gotFrame.isCompleted &&
            utf8.decode(chunks, allowMalformed: true).contains('--prevueframe')) {
          gotFrame.complete();
        }
      });

      await postJson('/touch', {'at': 'pearl_previews.dart:5'});
      await gotFrame.future.timeout(const Duration(seconds: 2));
      await sub.cancel();

      final (scrollCode, scrollRes) = await postJson('/scroll', {
        'until': 'Drink',
      });
      expect(scrollCode, 200);
      expect(backend.lastScrollUntil, 'Drink');
      expect((scrollRes['found'] as Map)['text'], 'Drink');
      expect(scrollRes['appeared'], isA<List<Object?>>());
      expect(scrollRes['disappeared'], isA<List<Object?>>());
      expect(scrollRes['passed'], isA<List<Object?>>());
    });
  });
}
