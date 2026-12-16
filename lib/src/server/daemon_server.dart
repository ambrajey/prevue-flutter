import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'daemon_state.dart';

/// HTTP + Server-Sent Events daemon server compatible with `plugin/viewer`
/// and the `fprevue` CLI.
class DaemonServer {
  DaemonServer({
    required this.state,
    int port = 0,
    this.onShutdown,
  }) : _requestedPort = port;

  final DaemonState state;
  final int _requestedPort;
  final void Function({required bool restart})? onShutdown;

  HttpServer? _server;
  final List<HttpResponse> _sseClients = [];
  final List<HttpResponse> _streamClients = [];
  final Map<String, HttpResponse> _streamByViewer = {};
  StreamSubscription<Map<String, Object?>>? _stateSub;
  StreamSubscription<List<int>>? _frameSub;
  DateTime lastActivity = DateTime.now();

  int get port => _server?.port ?? _requestedPort;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, _requestedPort);
    _stateSub = state.events.listen(_broadcastSse);
    _frameSub = state.frameStream.listen(_broadcastFrame);
    unawaited(_serveRequests());
  }

  Future<void> stop() async {
    await _stateSub?.cancel();
    await _frameSub?.cancel();
    for (final res in List<HttpResponse>.from(_sseClients)) {
      await res.close();
    }
    _sseClients.clear();
    for (final res in List<HttpResponse>.from(_streamClients)) {
      await res.close();
    }
    _streamClients.clear();
    _streamByViewer.clear();
    await _server?.close(force: true);
    _server = null;
  }

  Future<void> _serveRequests() async {
    final srv = _server;
    if (srv == null) return;
    await for (final request in srv) {
      unawaited(_handle(request));
    }
  }

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;
    final method = req.method;

    try {
      if (path == '/daemon') {
        req.response.statusCode = 200;
        await req.response.close();
        return;
      }

      lastActivity = DateTime.now();

      if (path == '/shutdown' && method == 'POST') {
        final body = await _readJson(req);
        _sendJson(req, 200, const {'ok': true});
        onShutdown?.call(restart: body['restart'] == true);
        return;
      }

      if (await _routeBrowser(req, path, method)) return;
      if (await _routeCli(req, path, method)) return;
      if (method == 'GET') {
        await _serveStatic(req, path);
        return;
      }

      _sendJson(req, 404, {'ok': false, 'error': 'No route $method $path'});
    } catch (e) {
      try {
        _sendJson(req, 500, {'ok': false, 'error': e.toString()});
      } catch (_) {}
    }
  }

  Future<bool> _routeBrowser(HttpRequest req, String path, String method) async {
    if (method == 'GET') {
      switch (path) {
        case '/events':
          await _attachSse(req);
          return true;
        case '/stream':
          await _attachStream(req);
          return true;
        case '/project-files.json':
          _sendJson(req, 200, state.index.toProjectFilesJson());
          return true;
        case '/preview-files.json':
          _sendJson(req, 200, state.toPreviewFilesJson());
          return true;
        case '/viewer/state':
          _sendJson(req, 200, state.toViewerStateJson());
          return true;
        case '/app.json':
          _sendJson(req, 200, {
            'name': state.project.packageName,
            'icon': false,
            'prevue': '0.1.0',
            'reveal': true,
          });
          return true;
        case '/gallery/card':
          final file = req.uri.queryParameters['file'];
          final card = file != null ? await state.galleryCard(file) : null;
          if (card == null) {
            _sendJson(req, 404, const {'ok': false});
          } else {
            _sendJson(req, 200, card);
          }
          return true;
      }
      if (path.startsWith('/gallery/shot/') && path.endsWith('.png')) {
        final name = path.substring('/gallery/shot/'.length);
        final file = File(p.join(state.outDir.path, name));
        if (file.existsSync()) {
          await _sendBytes(req, file.readAsBytesSync(), 'image/png',
              cacheControl: 'max-age=31536000, immutable');
        } else {
          req.response.statusCode = 404;
          await req.response.close();
        }
        return true;
      }
      return false;
    }

    if (method == 'POST' && path == '/stream/viewport') {
      await _readJson(req);
      _sendJson(req, 200, const {'ok': true});
      return true;
    }

    if (method == 'POST' && path.startsWith('/viewer/')) {
      final intent = path.substring('/viewer/'.length);
      final body = await _readJson(req);
      switch (intent) {
        case 'focus':
          await state.setFocus(
            indexArg: (body['index'] as num).toInt(),
            enterInteractive: true,
            by: 'viewer',
          );
          _sendJson(req, 200, const {'ok': true});
          return true;
        case 'exit':
          await state.setFocus(
            indexArg: state.focusIndex,
            enterInteractive: false,
            by: 'viewer',
          );
          _sendJson(req, 200, const {'ok': true});
          return true;
        case 'resize':
          await state.resize(
            size: body['size'] as String?,
            device: body['device'] as String?,
            folded: body['folded'] == true,
            landscape: body['landscape'] == true,
            orientation: body['orientation'] as String?,
          );
          _sendJson(req, 200, const {'ok': true});
          return true;
        case 'systemUi':
          await state.setSystemUi((body['systemUi'] as String?) ?? 'auto');
          _sendJson(req, 200, const {'ok': true});
          return true;
        case 'touch':
          await state.touch(
            x: (body['x'] as num?)?.toInt(),
            y: (body['y'] as num?)?.toInt(),
            by: 'viewer',
          );
          _sendJson(req, 200, const {'ok': true});
          return true;
        case 'wheel':
          final dy = (body['dy'] as num?)?.toDouble() ?? 0.0;
          await state.scroll(
            screens: dy >= 0 ? 0.5 : -0.5,
            by: 'viewer',
          );
          _sendJson(req, 200, const {'ok': true});
          return true;
        case 'tab':
          final key = body['key'] as String?;
          if (key != null) await state.switchTab(key);
          _sendJson(req, 200, const {'ok': true});
          return true;
        case 'close':
          final key = body['key'] as String?;
          if (key != null) state.closeTab(key, by: 'viewer');
          _sendJson(req, 200, const {'ok': true});
          return true;
        case 'cancel':
          state.cancelChoice();
          _sendJson(req, 200, const {'ok': true});
          return true;
        case 'point':
          final res = state.point(
            fileName: body['fileName'] as String,
            line: (body['line'] as num).toInt(),
            node: body['node'] as String?,
            chain: _stringList(body['chain']),
            userChain: _stringList(body['userChain']),
            bounds: (body['bounds'] as List<Object?>?)
                ?.map((e) => (e as num).toInt())
                .toList(),
            previewId: body['previewId'] as String?,
          );
          _sendJson(req, 200, res);
          return true;
        case 'choose':
          _sendJson(req, 200, state.choosePath(body['path'] as String));
          return true;
        case 'open':
          final file = body['file'] as String;
          final showRes = await state.show(file, by: 'viewer');
          _sendJson(
            req,
            200,
            showRes['ok'] == true
                ? const {'ok': true}
                : {'ok': false, 'kind': 'none', 'message': showRes['message']},
          );
          return true;
        case 'catchup':
          final cards = state.toCliBoardJson()?['cards'] as List<Object?>?;
          final card = (cards != null && state.focusIndex < cards.length)
              ? cards[state.focusIndex] as Map<String, Object?>
              : null;
          _sendJson(req, 200, {
            'ok': true,
            'treeUrl': card?['treeUrl'],
          });
          return true;
        case 'reveal':
          if (Platform.isMacOS) {
            await Process.start('open', [state.project.rootPath]);
          }
          _sendJson(req, 200, const {'ok': true});
          return true;
      }
    }

    return false;
  }

  Future<bool> _routeCli(HttpRequest req, String path, String method) async {
    if (method == 'GET') {
      switch (path) {
        case '/status':
          _sendJson(req, 200, state.toCliStatusJson(port));
          return true;
        case '/identity':
          _sendJson(req, 200, {'root': state.project.rootPath});
          return true;
        case '/board':
          final board = state.toCliBoardJson();
          _sendJson(
            req,
            200,
            board ?? const {'ok': false, 'error': 'No active board'},
          );
          return true;
        case '/selection':
          final sel = state.selection;
          _sendJson(
            req,
            sel == null ? 404 : 200,
            sel ?? const {'ok': false, 'error': 'No active selection'},
          );
          return true;
      }
    }

    if (method == 'POST') {
      final body = await _readJson(req);
      switch (path) {
        case '/show':
          final target = (body['target'] ?? body['file'] ?? body['fqn']) as String;
          final res = await state.show(
            target,
            indexArg: (body['index'] as num?)?.toInt(),
            by: (body['by'] as String?) ?? 'cli',
          );
          _sendJson(req, res['ok'] == true ? 200 : 422, res);
          return true;
        case '/close':
          final target = (body['target'] ?? body['file']) as String;
          _sendJson(
            req,
            200,
            state.closeTab(target, by: (body['by'] as String?) ?? 'cli'),
          );
          return true;
        case '/card':
          final res = await state.drawCard(
            (body['index'] as num).toInt(),
            force: body['force'] == true,
            by: (body['by'] as String?) ?? 'viewer',
          );
          _sendJson(req, res['ok'] == true ? 200 : 422, res);
          return true;
        case '/focus':
          final res = await state.setFocus(
            indexArg: (body['index'] as num).toInt(),
            enterInteractive: body['interactive'] == true,
            size: body['size'] as String?,
            device: body['device'] as String?,
            folded: body['folded'] == true,
            landscape: body['landscape'] == true,
            orientation: body['orientation'] as String?,
            systemUi: body['systemUi'] as String?,
            by: (body['by'] as String?) ?? 'cli',
          );
          _sendJson(req, res['ok'] == true ? 200 : 422, res);
          return true;
        case '/reload':
          final files = _stringList(body['files']);
          final res = await state.reloadFiles(
            files,
            by: (body['by'] as String?) ?? 'cli',
          );
          _sendJson(req, res['ok'] == true ? 200 : 422, res);
          return true;
        case '/wait':
          final timeoutMs = (body['timeoutMs'] as num?)?.toInt() ?? 30000;
          final res = await state.awaitRender(
            files: _stringList(body['files']),
            timeout: Duration(milliseconds: timeoutMs),
          );
          _sendJson(req, res['ok'] == true ? 200 : 422, res);
          return true;
        case '/touch':
          final res = await state.touch(
            at: body['at'] as String?,
            x: (body['x'] as num?)?.toInt(),
            y: (body['y'] as num?)?.toInt(),
            by: (body['by'] as String?) ?? 'cli',
          );
          final code = res['need'] == 'choose'
              ? 409
              : (res['ok'] == true ? 200 : 422);
          _sendJson(req, code, res);
          return true;
        case '/scroll':
          final res = await state.scroll(
            screens: (body['screens'] as num?)?.toDouble(),
            horizontal: body['horizontal'] == true,
            at: body['at'] as String?,
            until: body['until'] as String?,
            by: (body['by'] as String?) ?? 'cli',
          );
          _sendJson(req, res['ok'] == true ? 200 : 422, res);
          return true;
        case '/type':
          final res = await state.type(
            text: (body['text'] as String?) ?? '',
            by: (body['by'] as String?) ?? 'cli',
          );
          _sendJson(req, res['ok'] == true ? 200 : 422, res);
          return true;
        case '/selection':
          final res = state.point(
            fileName: p.basename(body['file'] as String),
            line: (body['line'] as num).toInt(),
            by: (body['by'] as String?) ?? 'cli',
          );
          _sendJson(req, 200, res);
          return true;
        case '/previews':
          final of = body['of'] as String?;
          if (of != null && of.isNotEmpty) {
            final matches = state.index.findPreviewsCalling(of);
            _sendJson(req, 200, {
              'of': of,
              'previews': [
                for (var i = 0; i < matches.length; i++)
                  matches[i].toJson(index: i),
              ],
            });
            return true;
          }
          final file = body['file'] as String?;
          if (file != null) {
            final matches = state.index.entries
                .where((e) => p.normalize(e.path) == p.normalize(file))
                .expand((e) => e.previews)
                .toList();
            _sendJson(req, 200, {
              'file': file,
              'previews': [
                for (var i = 0; i < matches.length; i++)
                  matches[i].toJson(index: i),
              ],
            });
            return true;
          }
          _sendJson(req, 400, const {'ok': false, 'error': 'file or of required'});
          return true;
      }
    }

    return false;
  }

  Future<void> _attachStream(HttpRequest req) async {
    final viewerId = req.uri.queryParameters['v'];
    if (viewerId != null && viewerId.isNotEmpty) {
      final old = _streamByViewer.remove(viewerId);
      if (old != null) {
        _streamClients.remove(old);
        unawaited(old.close().catchError((_) {}));
      }
    }

    final res = req.response;
    res.bufferOutput = false;
    res.statusCode = 200;
    res.headers.set(
      'Content-Type',
      'multipart/x-mixed-replace; boundary=prevueframe',
    );
    res.headers.set('Cache-Control', 'no-store');
    res.headers.set('Connection', 'keep-alive');

    _streamClients.add(res);
    if (viewerId != null && viewerId.isNotEmpty) {
      _streamByViewer[viewerId] = res;
    }

    final initial = state.lastFrameBytes;
    if (initial != null) {
      _writeFramePart(res, initial);
    }
  }

  void _broadcastFrame(List<int> pngBytes) {
    if (_streamClients.isEmpty) return;
    for (final client in List<HttpResponse>.from(_streamClients)) {
      _writeFramePart(client, pngBytes);
    }
  }

  void _writeFramePart(HttpResponse client, List<int> pngBytes) {
    try {
      client.add(
        utf8.encode(
          '--prevueframe\r\nContent-Type: image/png\r\nContent-Length: ${pngBytes.length}\r\n\r\n',
        ),
      );
      client.add(pngBytes);
      client.add(const [13, 10]); // \r\n
      unawaited(client.flush().catchError((_) {}));
    } catch (_) {
      _streamClients.remove(client);
    }
  }

  Future<void> _attachSse(HttpRequest req) async {
    final res = req.response;
    res.bufferOutput = false;
    res.statusCode = 200;
    res.headers.set('Content-Type', 'text/event-stream; charset=utf-8');
    res.headers.set('Cache-Control', 'no-store');
    res.headers.set('Connection', 'keep-alive');
    _sseClients.add(res);

    // Send initial state snapshot immediately on subscribe.
    final initial = jsonEncode({
      'type': 'state',
      'state': state.toViewerStateJson(),
    });
    res.add(utf8.encode('data: $initial\n\n'));
    await res.flush();
  }

  void _broadcastSse(Map<String, Object?> event) {
    if (_sseClients.isEmpty) return;
    final bytes = utf8.encode('data: ${jsonEncode(event)}\n\n');
    for (final client in List<HttpResponse>.from(_sseClients)) {
      try {
        client.add(bytes);
        unawaited(client.flush());
      } catch (_) {
        _sseClients.remove(client);
      }
    }
  }

  Future<void> _serveStatic(HttpRequest req, String path) async {
    final rel = path.replaceFirst(RegExp(r'^/+'), '');
    final targetRel = rel.isEmpty ? 'index.html' : rel;

    for (final root in [state.outDir, state.viewerDir]) {
      final rootCanonical = p.canonicalize(root.path);
      final candidate = p.canonicalize(p.join(rootCanonical, targetRel));
      if (!p.isWithin(rootCanonical, candidate) && candidate != rootCanonical) {
        continue;
      }
      final file = File(candidate);
      if (file.existsSync()) {
        final ext = p.extension(file.path).toLowerCase();
        final contentType = _contentTypes[ext] ?? 'application/octet-stream';
        await _sendBytes(
          req,
          file.readAsBytesSync(),
          contentType,
          cacheControl: 'no-store',
        );
        return;
      }
    }

    _sendJson(req, 404, {'ok': false, 'error': 'Not found: $targetRel'});
  }

  Future<Map<String, Object?>> _readJson(HttpRequest req) async {
    final text = await utf8.decoder.bind(req).join();
    if (text.trim().isEmpty) return const {};
    final decoded = jsonDecode(text);
    return decoded is Map<String, Object?> ? decoded : const {};
  }

  List<String> _stringList(Object? value) =>
      value is List ? value.whereType<String>().toList() : const [];

  void _sendJson(HttpRequest req, int status, Map<String, Object?> payload) {
    final bytes = utf8.encode(jsonEncode(payload));
    req.response.statusCode = status;
    req.response.headers.set('Content-Type', 'application/json; charset=utf-8');
    req.response.headers.set('Cache-Control', 'no-store');
    req.response.add(bytes);
    unawaited(req.response.close());
  }

  Future<void> _sendBytes(
    HttpRequest req,
    List<int> bytes,
    String contentType, {
    required String cacheControl,
  }) async {
    req.response.statusCode = 200;
    req.response.headers.set('Content-Type', contentType);
    req.response.headers.set('Cache-Control', cacheControl);
    req.response.add(bytes);
    await req.response.close();
  }

  static const _contentTypes = {
    '.html': 'text/html; charset=utf-8',
    '.js': 'text/javascript; charset=utf-8',
    '.css': 'text/css; charset=utf-8',
    '.json': 'application/json; charset=utf-8',
    '.png': 'image/png',
    '.svg': 'image/svg+xml',
  };
}
