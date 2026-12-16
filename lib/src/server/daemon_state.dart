import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../devices/device_specs.dart';
import '../discovery/preview_locator.dart';
import '../discovery/project_scanner.dart';

/// One card as the engine draws it: the preview, its geometry and the files that
/// receive the picture and the widget tree.
class RenderTarget {
  const RenderTarget({
    required this.preview,
    required this.imagePath,
    required this.treePath,
    required this.widthDp,
    required this.heightDp,
    required this.pixelRatio,
    this.padding,
    this.showSystemUi = false,
    this.lookBar = 'aosp',
  });

  final PreviewDefinition preview;
  final String imagePath;
  final String treePath;
  final double widthDp;
  final double heightDp;
  final double pixelRatio;
  final InsetEdges? padding;
  final bool showSystemUi;
  final String lookBar;

  Map<String, Object?> toJson() => {
        'preview': preview.key,
        'previewId': preview.id,
        'imagePath': imagePath,
        'treePath': treePath,
        'widthDp': widthDp,
        'heightDp': heightDp,
        'pixelRatio': pixelRatio,
        if (padding != null) 'padding': padding!.toJson(),
        'showSystemUi': showSystemUi,
        'lookBar': lookBar,
      };
}

/// Outcome of rendering one preview card.
class RenderCardOutcome {
  const RenderCardOutcome({
    required this.ok,
    this.widthPx = 0,
    this.heightPx = 0,
    this.renderMs = 0,
    this.failure,
    this.message,
    this.warnings = const [],
    this.settled = true,
    bool? hasImage,
  }) : hasImage = hasImage ?? ok;

  /// The picture shows the current code and the preview reported no error.
  final bool ok;

  /// A failed preview can still have a picture that shows the failure.
  final bool hasImage;
  final int widthPx;
  final int heightPx;
  final int renderMs;
  final String? failure;
  final String? message;

  /// Problems that leave the picture usable, each with a `kind` and a `message`.
  final List<Map<String, Object?>> warnings;

  /// False when the picture was taken during an animation or unfinished work.
  final bool settled;
}

/// Outcome of compiling/reloading changed Dart files.
class ReloadOutcome {
  const ReloadOutcome({
    required this.ok,
    this.compileMs = 0,
    this.failure,
    this.message,
  });

  final bool ok;
  final int compileMs;
  final String? failure;
  final String? message;
}

/// Outcome of an interactive gesture (`touch`, `scroll`, `type`).
class InteractionOutcome extends RenderCardOutcome {
  const InteractionOutcome({
    required super.ok,
    super.widthPx,
    super.heightPx,
    super.renderMs,
    super.failure,
    super.message,
    super.warnings,
    super.settled,
    super.hasImage,
    this.needChoose = false,
    this.remounted = false,
    this.aim,
    this.matches,
    this.extra = const {},
  });

  final bool needChoose;

  /// The gesture started from the initial widget state, because another card or
  /// a reload had replaced this one in the engine.
  final bool remounted;
  final Map<String, Object?>? aim;
  final List<Object?>? matches;
  final Map<String, Object?> extra;
}

/// Abstract backend connecting `DaemonState` to either the real Flutter engine
/// or a deterministic fake in unit/contract tests.
abstract class PreviewRenderBackend {
  Future<RenderCardOutcome> renderPreview(RenderTarget target);

  /// Loads the changed files, each with the previews that it declares now.
  Future<ReloadOutcome> reloadFiles(
    Map<String, List<PreviewDefinition>> previewsByFile,
  );

  Future<InteractionOutcome> touch(
    RenderTarget target, {
    String? at,
    int? x,
    int? y,
  });

  Future<InteractionOutcome> scroll(
    RenderTarget target, {
    double? screens,
    bool horizontal = false,
    String? at,
    String? until,
  });

  Future<InteractionOutcome> type(RenderTarget target, {required String text});

  Future<void> dispose();
}

/// Active screen size override for interactive focus mode.
sealed class ActiveScreenSize {
  const ActiveScreenSize();
  double get widthDp;
  double get heightDp;
  double get pxPerDp;
  InsetEdges? get padding => null;
  Map<String, Object?>? toSizeJson();
  Map<String, Object?>? toDeviceInsetsJson() => null;
  Map<String, Object?>? toBarInsetsJson() => null;
  String? get lookBar => null;
}

class CustomDpSize extends ActiveScreenSize {
  const CustomDpSize({
    required this.wDp,
    required this.hDp,
    this.preset,
  });

  final int wDp;
  final int hDp;
  final String? preset;

  @override
  double get widthDp => wDp.toDouble();

  @override
  double get heightDp => hDp.toDouble();

  @override
  double get pxPerDp => 2.0;

  @override
  Map<String, Object?> toSizeJson() => {
        'kind': preset != null ? 'preset' : 'custom',
        'preset': preset,
        'widthDp': wDp,
        'heightDp': hDp,
      };
}

class DeviceScreenSize extends ActiveScreenSize {
  const DeviceScreenSize(this.posture);

  final DevicePosture posture;

  @override
  double get widthDp => posture.widthDp;

  @override
  double get heightDp => posture.heightDp;

  @override
  double get pxPerDp => posture.pxPerDp;

  @override
  InsetEdges get padding => posture.deviceInsets.safeArea;

  @override
  String get lookBar => posture.model.lookBar;

  @override
  Map<String, Object?> toSizeJson() => posture.toSizeJson();

  @override
  Map<String, Object?> toDeviceInsetsJson() => posture.toDeviceInsetsJson();

  @override
  Map<String, Object?> toBarInsetsJson() => posture.toBarInsetsJson();
}

/// Rendered snapshot state for one preview card.
class CardRenderState {
  CardRenderState({
    required this.index,
    required this.definition,
    this.ok,
    this.rendered = false,
    this.stale = false,
    this.widthPx = 0,
    this.heightPx = 0,
    this.widthDp = 390.0,
    this.heightDp = 844.0,
    this.pxPerDp = 2.0,
    this.renderMs,
    this.revision = 0,
    this.failure,
    this.message,
    this.warnings = const [],
    this.settled = true,
  });

  final int index;
  PreviewDefinition definition;
  bool? ok;
  bool rendered;
  bool stale;
  int widthPx;
  int heightPx;
  double widthDp;
  double heightDp;
  double pxPerDp;
  int? renderMs;
  int revision;
  String? failure;
  String? message;
  List<Map<String, Object?>> warnings;
  bool settled;

  String get previewId => definition.id;
  String get key => definition.key;
  String get imageUrl => '/$key-0.png?t=$revision';
  String get treeUrl => '/$key-0.viewinfo.json?t=$revision';

  Map<String, Object?> toBoardCardJson({required bool isFocus}) => {
        'index': index,
        'previewId': previewId,
        'label': definition.displayName == definition.symbolName
            ? ''
            : definition.displayName,
        'title': '${definition.symbolName}\n${definition.displayName}',
        'args': '',
        'specs': [
          {'kind': 'size', 'text': '${widthDp.round()}×${heightDp.round()}'},
        ],
        'ok': ok,
        'rendered': rendered,
        'stale': stale,
        'isFocus': isFocus,
        'imageUrl': rendered ? imageUrl : null,
        'treeUrl': rendered ? treeUrl : null,
        'failure': failure == null
            ? null
            : (message != null ? '$failure — $message' : failure),
        'widthDp': widthDp,
        'heightDp': heightDp,
        'dpGuess': false,
      };

  Map<String, Object?> toCliCardJson(Directory outDir) => {
        'index': index,
        'previewId': previewId,
        'fqn': '${definition.filePath}::$previewId',
        'name': definition.displayName,
        'params': const <String, Object?>{},
        'gen': revision,
        'stale': stale,
        'rendered': rendered,
        'paramIndex': 0,
        'paramCount': 1,
        'paramLabel': null,
        'ok': stale ? false : ok,
        'failure': failure,
        'message': message,
        'warnings': warnings,
        'settled': settled,
        'width': rendered ? widthPx : null,
        'height': rendered ? heightPx : null,
        'imageUrl': rendered ? imageUrl : null,
        'treeUrl': rendered ? treeUrl : null,
        'image': rendered ? p.join(outDir.path, '$key-0.png') : null,
        'tree': rendered ? p.join(outDir.path, '$key-0.viewinfo.json') : null,
        'taskMs': renderMs,
        'renderMs': renderMs,
        'phases': const <String, Object?>{},
      };
}

/// Central mutable state for the running `fprevue` daemon, shared by both
/// the browser viewer (`plugin/viewer`) and CLI commands.
class DaemonState {
  DaemonState({
    required this.project,
    required this.index,
    required this.devices,
    required this.outDir,
    required this.viewerDir,
    required this.backend,
    PreviewLocator? locator,
    ProjectScanner? scanner,
    this.maxOutBytes = 64 * 1024 * 1024,
  })  : _locator = locator ?? PreviewLocator(),
        _scanner = scanner ?? ProjectScanner() {
    for (final entry in index.entries) {
      if (entry.previews.isNotEmpty) {
        _syncCardsForFile(entry.path, entry.previews);
      }
    }
    _takeChangedFiles();
  }

  final ProjectInfo project;
  ProjectIndex index;
  final DeviceSpecs devices;
  final Directory outDir;
  final Directory viewerDir;
  final PreviewRenderBackend backend;
  final PreviewLocator _locator;
  final ProjectScanner _scanner;
  final int maxOutBytes;

  int version = 0;
  int boardGen = 0;
  int _revisionSeq = 1;
  String? activeFile;
  final List<String> openTabs = [];
  final Map<String, List<CardRenderState>> _cardsByFile = {};

  bool interactive = false;
  int focusIndex = 0;
  int? focusAttachedAt;
  ActiveScreenSize? focusSize;
  String systemUiChoice = 'auto';
  bool busy = false;
  bool buildPending = false;
  Map<String, Object?>? selection;
  Map<String, Object?>? choice;
  String? lastError;
  Map<String, Object?>? lastResult;
  List<int>? lastFrameBytes;

  final _eventsController = StreamController<Map<String, Object?>>.broadcast();
  final _frameController = StreamController<List<int>>.broadcast();
  final _waiters = <Completer<Map<String, Object?>>>[];

  /// A watcher result that no `wait` has returned yet.
  Map<String, Object?>? _undelivered;

  /// The state of each file when its last compile started.
  final _stamps = <String, String>{};

  Future<void> _lastOperation = Future<void>.value();

  /// Runs [operation] after every earlier one ends. The engine holds one mounted
  /// preview, so overlapping operations would draw into each other's files.
  /// Not reentrant: an operation must not start another one.
  Future<T> _exclusive<T>(Future<T> Function() operation) {
    final result = _lastOperation.then((_) => operation()).whenComplete(() {
      if (!busy) return;
      busy = false;
      _emitState();
    });
    _lastOperation = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Stream<Map<String, Object?>> get events => _eventsController.stream;
  Stream<List<int>> get frameStream => _frameController.stream;

  File imageFile(CardRenderState card) =>
      File(p.join(outDir.path, '${card.key}-0.png'));
  File treeFile(CardRenderState card) =>
      File(p.join(outDir.path, '${card.key}-0.viewinfo.json'));

  /// Opens [target] (file path or preview symbol) and renders its cards.
  Future<Map<String, Object?>> show(
    String target, {
    int? indexArg,
    String by = 'cli',
  }) => _exclusive(() async {
    final matches = _findTargetFiles(target);
    if (matches.length > 1) {
      return {
        'ok': false,
        'failure': 'AMBIGUOUS',
        'message': 'More than one file matches $target. Pass the path of one: '
            '${matches.join(', ')}',
      };
    }
    final resolvedFile = matches.firstOrNull;
    if (resolvedFile == null) {
      return {
        'ok': false,
        'failure': 'NOT_FOUND',
        'message': 'Preview target not found: $target',
      };
    }

    final discovered = _locator.locateInFile(resolvedFile);
    if (discovered.isEmpty) {
      return {
        'ok': false,
        'failure': 'NOT_FOUND',
        'message': 'No previews found in ${p.basename(resolvedFile)}',
      };
    }

    final changed = _takeChangedFiles();
    _stamps[resolvedFile] = _stampOf(resolvedFile);
    if (changed.isNotEmpty) await _compile(changed);

    _syncCardsForFile(resolvedFile, discovered);
    final openedNew = !openTabs.contains(resolvedFile);
    if (openedNew) {
      openTabs.add(resolvedFile);
    }
    activeFile = resolvedFile;
    interactive = false;
    focusSize = null;
    if (indexArg != null &&
        indexArg >= 0 &&
        indexArg < _cardsByFile[resolvedFile]!.length) {
      focusIndex = indexArg;
    } else {
      focusIndex = 0;
    }

    busy = true;
    _emitState();

    final cards = _cardsByFile[resolvedFile]!;
    for (final card in cards) {
      await _renderCard(card);
    }

    boardGen++;
    busy = false;
    await pruneOutArtifacts();

    final focusCard = cards[focusIndex];
    final failedCard = cards.where((c) => c.ok != true).firstOrNull;
    final result = <String, Object?>{
      'ok': cards.every((c) => c.ok == true),
      'warnings': _warningsOf(cards),
      'preview': focusCard.definition.toJson(index: focusCard.index),
      'image': focusCard.rendered ? imageFile(focusCard).path : null,
      'tree': focusCard.rendered ? treeFile(focusCard).path : null,
      'width': focusCard.widthPx,
      'height': focusCard.heightPx,
      'renderMs': focusCard.renderMs ?? 0,
      'status': focusCard.ok == true ? 'SUCCESS' : 'FAILED',
      'failure': failedCard?.failure,
      'message': failedCard?.message,
      'by': by,
      'imageUrl': focusCard.rendered ? focusCard.imageUrl : null,
      'treeUrl': focusCard.rendered ? focusCard.treeUrl : null,
      'tab': openedNew ? 'opened' : 'existing',
      'stale': const <String, Object?>{},
      'board': toCliBoardJson(),
      'previews': [
        for (var i = 0; i < cards.length; i++)
          cards[i].definition.toJson(index: i),
      ],
    };
    lastResult = result;
    _undelivered = null;
    if (changed.isNotEmpty) _completeWaiters(result);
    _emitState();
    return result;
  });

  /// Handles file save hot-reload for [files] and wakes any pending `wait` callers.
  Future<Map<String, Object?>> reloadFiles(
    List<String> files, {
    String by = 'cli',
  }) => _exclusive(() async {
    if (files.isEmpty) {
      return {'ok': true, 'unchanged': true, 'files': const <String>[]};
    }
    final saved = {for (final file in files) p.normalize(file)};
    for (final file in saved) {
      _stamps[file] = _stampOf(file);
    }
    _undelivered = null;
    return _reload({...saved, ..._takeChangedFiles()}, by: by);
  });

  /// Renders the files that changed on the disk. Does nothing if an operation
  /// has already rendered them.
  Future<void> syncDisk() => _exclusive(() async {
    final changed = _takeChangedFiles();
    if (changed.isEmpty) return;
    final somebodyWaits = _waiters.isNotEmpty;
    final result = await _reload(changed, by: 'watcher');
    _undelivered = somebodyWaits ? null : result;
  });

  /// Returns the Dart files that changed since their last compile, and [saved]
  /// files that were never compiled. The caller must compile them.
  Set<String> _takeChangedFiles({Iterable<String> saved = const []}) {
    final lib = Directory(p.join(project.rootPath, 'lib'));
    final files = {
      if (lib.existsSync())
        for (final entity in lib.listSync(recursive: true))
          if (entity is File && entity.path.endsWith('.dart'))
            p.normalize(entity.path),
      ..._stamps.keys,
      ...saved,
    };
    final changed = <String>{};
    for (final file in files) {
      final stamp = _stampOf(file);
      if (_stamps[file] == stamp) continue;
      _stamps[file] = stamp;
      changed.add(file);
    }
    return changed;
  }

  static String _stampOf(String file) {
    final stat = File(file).statSync();
    return '${stat.type}:${stat.modified.microsecondsSinceEpoch}:${stat.size}';
  }

  /// Compiles [files] and marks the pictures that they can affect.
  Future<ReloadOutcome> _compile(Set<String> files) async {
    final previewsByFile = {
      for (final file in files)
        if (file.endsWith('.dart')) file: _locator.locateInFile(file),
    };
    for (final MapEntry(key: file, value: previews) in previewsByFile.entries) {
      if (previews.isNotEmpty) _syncCardsForFile(file, previews);
    }
    index = await _scanner.scan(project);
    _emitUiEvent({'kind': 'previewFiles'});
    _emitUiEvent({'kind': 'projectFiles'});

    busy = true;
    _emitState();

    final reload = previewsByFile.isEmpty
        ? const ReloadOutcome(ok: true)
        : await backend.reloadFiles(previewsByFile);
    for (final card in _cardsByFile.values.expand((cards) => cards)) {
      card.stale = card.rendered;
    }
    return reload;
  }

  Future<Map<String, Object?>> _reload(
    Set<String> files, {
    required String by,
  }) async {
    final reload = await _compile(files);
    if (!reload.ok) {
      busy = false;
      lastError = reload.message ?? 'Compilation failed';
      final failRes = <String, Object?>{
        'ok': false,
        'failure': reload.failure ?? 'COMPILE',
        'message': lastError,
        'compile': {'ok': false, 'compileMs': reload.compileMs, 'messages': lastError},
        'stale': const <String, Object?>{},
        'by': by,
      };
      lastResult = failRes;
      _completeWaiters(failRes);
      _emitState();
      return failRes;
    }

    lastError = null;
    final cardsToRedraw = _cardsByFile[activeFile] ?? const <CardRenderState>[];
    for (final card in cardsToRedraw) {
      await _renderCard(card);
    }
    boardGen++;
    busy = false;
    await pruneOutArtifacts();

    final focusCard = cardsToRedraw.isNotEmpty && focusIndex < cardsToRedraw.length
        ? cardsToRedraw[focusIndex]
        : null;
    final failedCard = cardsToRedraw.where((c) => c.ok != true).firstOrNull;
    final res = <String, Object?>{
      'ok': failedCard == null,
      'failure': failedCard?.failure,
      'message': failedCard?.message,
      'warnings': _warningsOf(cardsToRedraw),
      'file': activeFile,
      'gen': boardGen,
      'complete': true,
      'compile': {'ok': true, 'compileMs': reload.compileMs},
      if (focusCard != null) ...{
        'preview': focusCard.definition.toJson(index: focusCard.index),
        'image': focusCard.rendered ? imageFile(focusCard).path : null,
        'tree': focusCard.rendered ? treeFile(focusCard).path : null,
        'imageUrl': focusCard.imageUrl,
        'treeUrl': focusCard.treeUrl,
        'width': focusCard.widthPx,
        'height': focusCard.heightPx,
      },
      'cards': [for (final c in cardsToRedraw) c.toCliCardJson(outDir)],
      'stale': const <String, Object?>{},
      'by': by,
    };
    lastResult = res;
    _completeWaiters(res);
    _emitState();
    return res;
  }

  /// Returns the result that includes the saved [files]. Without files, returns
  /// the result that no `wait` has returned yet, or waits for the next save.
  Future<Map<String, Object?>> awaitRender({
    List<String> files = const [],
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final sw = Stopwatch()..start();
    final completer = Completer<Map<String, Object?>>();
    final ready = await _exclusive(() async {
      final saved = files.map(p.normalize).toSet();
      final missing = saved.where(
        (file) => !_stamps.containsKey(file) && !File(file).existsSync(),
      );
      if (missing.isNotEmpty) {
        return <String, Object?>{
          'ok': false,
          'failure': 'NOT_FOUND',
          'message': 'No such file: ${missing.join(', ')}',
        };
      }
      final changed = _takeChangedFiles(saved: saved);
      final result = changed.isNotEmpty
          ? await _reload(changed, by: 'cli')
          : _undelivered;
      _undelivered = null;
      if (result != null) return result;
      if (saved.isNotEmpty) return {...?lastResult, 'unchanged': true};
      _waiters.add(completer);
      return null;
    });
    if (ready != null) {
      return {...ready, 'waitedMs': sw.elapsedMilliseconds, 'tab': activeFile};
    }
    try {
      final res = await completer.future.timeout(timeout);
      return {...res, 'waitedMs': sw.elapsedMilliseconds, 'tab': activeFile};
    } on TimeoutException {
      _waiters.remove(completer);
      return {
        'ok': false,
        'failure': 'TIMEOUT',
        'message': 'No file was saved in ${timeout.inMilliseconds} ms',
        'waitedMs': sw.elapsedMilliseconds,
        'stale': const <String, Object?>{},
        'board': toCliBoardJson(),
      };
    }
  }

  /// Redraws a single card on the active board (`POST /card`).
  Future<Map<String, Object?>> drawCard(
    int indexArg, {
    bool force = false,
    String by = 'viewer',
  }) => _exclusive(() async {
    final cards = activeFile != null ? _cardsByFile[activeFile] : null;
    if (cards == null || indexArg < 0 || indexArg >= cards.length) {
      return {'ok': false, 'error': 'Card index $indexArg out of range'};
    }
    final card = cards[indexArg];
    if (force || !card.rendered || card.stale) {
      await _renderCard(card);
      _emitState();
    }
    return {
      ...card.toCliCardJson(outDir),
      'ok': card.ok == true,
      'by': by,
    };
  });

  /// Enters or exits interactive focus mode on card [indexArg].
  Future<Map<String, Object?>> setFocus({
    required int indexArg,
    required bool enterInteractive,
    String? size,
    String? device,
    bool folded = false,
    bool landscape = false,
    String? orientation,
    String? systemUi,
    String by = 'viewer',
  }) => _exclusive(() async {
    final cards = activeFile != null ? _cardsByFile[activeFile] : null;
    if (cards == null || indexArg < 0 || indexArg >= cards.length) {
      return {'ok': false, 'error': 'Card index $indexArg out of range'};
    }

    focusIndex = indexArg;
    interactive = enterInteractive;
    if (systemUi != null) {
      systemUiChoice = systemUi;
    }

    if (!enterInteractive) {
      focusAttachedAt = null;
      focusSize = null;
      lastFrameBytes = null;
      _emitState();
      return {
        'ok': true,
        'focus': focusIndex,
        'interactive': false,
      };
    }

    focusAttachedAt ??= DateTime.now().millisecondsSinceEpoch;
    if (size != null || device != null) {
      focusSize = _parseScreenSize(
        size: size,
        device: device,
        folded: folded,
        landscape: landscape,
        orientation: orientation,
      );
    }

    final card = cards[focusIndex];
    await _renderCard(card);
    _emitState();

    return {
      ...card.toCliCardJson(outDir),
      'ok': card.ok == true,
      'focus': focusIndex,
      'interactive': true,
      'by': by,
    };
  });

  /// Updates system UI chrome display mode for the focused card (`POST /viewer/systemUi`).
  Future<void> setSystemUi(String choice) => _exclusive(() async {
    systemUiChoice = choice;
    final cards = activeFile != null ? _cardsByFile[activeFile] : null;
    if (cards != null && focusIndex < cards.length) {
      await _renderCard(cards[focusIndex]);
    }
    _emitState();
  });

  /// Resizes the currently focused preview without changing focus state.
  Future<Map<String, Object?>> resize({
    String? size,
    String? device,
    bool folded = false,
    bool landscape = false,
    String? orientation,
  }) => _exclusive(() async {
    focusSize = _parseScreenSize(
      size: size,
      device: device,
      folded: folded,
      landscape: landscape,
      orientation: orientation,
    );
    final cards = activeFile != null ? _cardsByFile[activeFile] : null;
    if (cards != null && focusIndex < cards.length) {
      await _renderCard(cards[focusIndex]);
    }
    _emitState();
    return {'ok': true};
  });

  /// Dispatches a touch event to the active focused card.
  Future<Map<String, Object?>> touch({
    String? at,
    int? x,
    int? y,
    String by = 'viewer',
  }) => _exclusive(() async {
    final card = _activeFocusCard();
    if (card == null) {
      return {'ok': false, 'error': 'No active preview card'};
    }
    final target = _targetFor(card);
    final outcome = await backend.touch(
      target,
      at: at,
      x: x,
      y: y,
    );
    if (outcome.ok || outcome.failure != null) {
      _applyOutcome(card, target, outcome);
    }
    _emitState();
    return {
      ...card.toCliCardJson(outDir),
      'ok': outcome.ok,
      if (outcome.needChoose) 'need': 'choose',
      if (outcome.matches != null) 'matches': outcome.matches,
      if (outcome.failure != null) 'failure': outcome.failure,
      if (outcome.message != null) 'error': outcome.message,
      if (outcome.aim != null) 'at': outcome.aim,
      'by': by,
      'settled': outcome.settled,
      'remounted': outcome.remounted,
    };
  });

  /// Dispatches a scroll action to the active focused card.
  Future<Map<String, Object?>> scroll({
    double? screens,
    bool horizontal = false,
    String? at,
    String? until,
    String by = 'cli',
  }) => _exclusive(() async {
    final card = _activeFocusCard();
    if (card == null) {
      return {'ok': false, 'error': 'No active preview card'};
    }
    final target = _targetFor(card);
    final outcome = await backend.scroll(
      target,
      screens: screens,
      horizontal: horizontal,
      at: at,
      until: until,
    );
    if (outcome.ok || outcome.failure != null) {
      _applyOutcome(card, target, outcome);
    }
    _emitState();
    return {
      ...card.toCliCardJson(outDir),
      ...outcome.extra,
      'ok': outcome.ok,
      if (outcome.message != null) 'error': outcome.message,
      'by': by,
      'settled': outcome.settled,
      'remounted': outcome.remounted,
    };
  });

  /// Types [text] into the focused `EditableText` inside the active card.
  Future<Map<String, Object?>> type({
    required String text,
    String by = 'cli',
  }) => _exclusive(() async {
    final card = _activeFocusCard();
    if (card == null) {
      return {'ok': false, 'error': 'No active preview card'};
    }
    final target = _targetFor(card);
    final outcome = await backend.type(
      target,
      text: text,
    );
    if (outcome.ok || outcome.failure != null) {
      _applyOutcome(card, target, outcome);
    }
    _emitState();
    return {
      ...card.toCliCardJson(outDir),
      'ok': outcome.ok,
      if (outcome.message != null) 'error': outcome.message,
      'by': by,
      'settled': outcome.settled,
      'remounted': outcome.remounted,
    };
  });

  /// Records a pointed widget click from the browser or CLI (`POST /viewer/point`).
  Map<String, Object?> point({
    required String fileName,
    required int line,
    String? node,
    List<String> chain = const [],
    List<String> userChain = const [],
    List<int>? bounds,
    String? previewId,
    String by = 'viewer',
  }) {
    final candidates = index.resolveByBasename(fileName);
    if (candidates.isEmpty) {
      return {
        'ok': false,
        'message': '$fileName:$line — not in project index',
      };
    }
    if (candidates.length > 1) {
      choice = {
        'fileName': fileName,
        'line': line,
        'candidates': candidates,
        'repoRoot': project.rootPath,
      };
      _emitState();
      return {'ok': false, 'needChoice': true};
    }
    return _recordSelection(
      fullPath: candidates.single,
      line: line,
      node: node,
      chain: chain,
      userChain: userChain,
      bounds: bounds,
      previewId: previewId,
      by: by,
    );
  }

  /// Resolves an ambiguous basename selection (`POST /viewer/choose`).
  Map<String, Object?> choosePath(String fullPath) {
    final pending = choice;
    choice = null;
    if (pending == null) {
      return {'ok': false, 'error': 'No pending choice'};
    }
    return _recordSelection(
      fullPath: fullPath,
      line: pending['line'] as int,
      by: 'viewer',
    );
  }

  void cancelChoice() {
    choice = null;
    _emitState();
  }

  Future<void> switchTab(String key) => _exclusive(() async {
    if (!openTabs.contains(key)) return;
    activeFile = key;
    interactive = false;
    focusSize = null;
    focusIndex = 0;
    _emitState();
    for (final card in _cardsByFile[key] ?? const <CardRenderState>[]) {
      if (card.stale) await _renderCard(card);
    }
    _emitState();
  });

  Map<String, Object?> closeTab(String target, {String by = 'http'}) {
    final resolved = _findTargetFiles(target).singleOrNull ?? target;
    final removed = openTabs.remove(resolved);
    if (activeFile == resolved) {
      activeFile = openTabs.isNotEmpty ? openTabs.last : null;
      interactive = false;
      focusSize = null;
      focusIndex = 0;
    }
    _emitState();
    return {
      'ok': true,
      'closed': removed ? resolved : null,
      'active': activeFile,
      'by': by,
      'tabs': _tabsCliJson(),
    };
  }

  /// Returns rendered front thumbnails for gallery cards (`GET /gallery/card`).
  Future<Map<String, Object?>?> galleryCard(String filePath) => _exclusive(() async {
    final normalized = p.normalize(filePath);
    final entry = index.entries
        .where((e) => p.normalize(e.path) == normalized)
        .firstOrNull;
    if (entry == null || entry.previews.isEmpty) return null;

    _syncCardsForFile(entry.path, entry.previews);
    final cards = _cardsByFile[entry.path]!;
    final frontCount = cards.length < 3 ? cards.length : 3;
    for (var i = 0; i < frontCount; i++) {
      if (!cards[i].rendered || cards[i].stale) {
        await _renderCard(cards[i]);
      }
    }
    return _galleryShotsJson(cards);
  });

  Map<String, Object?> toViewerStateJson() {
    final repoLeaf = p.basename(project.rootPath);
    final repoPrefix = project.rootPath.endsWith(repoLeaf)
        ? project.rootPath.substring(0, project.rootPath.length - repoLeaf.length)
        : '${p.dirname(project.rootPath)}/';

    final cards = activeFile != null ? _cardsByFile[activeFile] : null;
    final screen = activeFile == null || cards == null
        ? 'empty'
        : (interactive ? 'focus' : 'board');
    final title = activeFile != null ? p.basename(activeFile!) : 'Prevue';

    final focusCard = (cards != null && focusIndex < cards.length)
        ? cards[focusIndex]
        : null;

    return {
      'version': version,
      'header': {
        'title': title,
        'tabTitle': '$repoLeaf · $title',
        'repoPrefix': repoPrefix,
        'repoLeaf': repoLeaf,
        'module': 'lib',
        'variant': 'debug',
        'repo': project.rootPath,
        'branch': null,
        'sourceSet': null,
      },
      'screen': screen,
      'board': cards == null || activeFile == null
          ? null
          : {
              'file': activeFile,
              'gen': boardGen,
              'focus': focusIndex,
              'groups': _groupCardsJson(cards),
            },
      'focus': (screen == 'focus' && focusCard != null)
          ? {
              'previewId': focusCard.previewId,
              'interactive': interactive,
              'imageUrl': focusCard.imageUrl,
              'treeUrl': focusCard.treeUrl,
              'streamUrl': focusAttachedAt != null ? '/stream?t=$focusAttachedAt' : null,
              'pxPerDp': focusSize?.pxPerDp ?? focusCard.pxPerDp,
              'name': focusCard.definition.displayName,
              'fn': focusCard.definition.symbolName,
              'size': focusSize?.toSizeJson(),
              'systemUi': {
                'choice': systemUiChoice,
                'annotated': focusCard.definition.showSystemUi,
                'shown': systemUiChoice == 'on' ||
                    (systemUiChoice == 'auto' &&
                        focusCard.definition.showSystemUi),
                'edgeToEdge': 'auto',
                'bars': focusSize?.toBarInsetsJson() != null
                    ? {
                        'look': focusSize!.lookBar,
                        'insets': focusSize!.toBarInsetsJson(),
                      }
                    : null,
              },
              'deviceInsets': focusSize?.toDeviceInsetsJson(),
              'postures': const <Object?>[],
            }
          : null,
      'stale': const <Object?>[],
      'busy': busy,
      'buildPending': buildPending,
      'boardNote': cards == null
          ? null
          : {
              't': 'status.board',
              'a': {'n': cards.length, 'file': p.basename(activeFile!)},
            },
      'who': null,
      'timing': const <Object?>[],
      'error': lastError,
      'selection': selection,
      'choice': choice,
      'tabs': [
        for (final tab in openTabs)
          {
            'key': tab,
            'name': p.basename(tab),
            'dim': '',
            'module': 'lib',
            'title': p.basename(tab),
            'active': tab == activeFile,
            'stale': false,
            'sourceSet': null,
          },
      ],
      'settle': null,
      'vacant': null,
    };
  }

  Map<String, Object?> toCliStatusJson(int port) => {
        'ok': true,
        'port': port,
        'viewer': 'http://127.0.0.1:$port/',
        'root': project.rootPath,
        'out': outDir.path,
        'interactive': interactive,
        'focus': focusIndex,
        'selection': selection,
        'tabs': _tabsCliJson(),
        'board': toCliBoardJson(),
        'size': focusSize?.toSizeJson(),
        'deviceInsets': focusSize?.toDeviceInsetsJson(),
        'error': lastError,
      };

  Map<String, Object?>? toCliBoardJson() {
    final file = activeFile;
    final cards = file != null ? _cardsByFile[file] : null;
    if (file == null || cards == null) return null;
    return {
      'file': file,
      'focus': focusIndex,
      'gen': boardGen,
      'cards': [for (final c in cards) c.toCliCardJson(outDir)],
    };
  }

  Map<String, Object?> toPreviewFilesJson() {
    final shotsByFile = <String, Map<String, Object?>?>{};
    for (final entry in _cardsByFile.entries) {
      if (entry.value.any((c) => c.rendered)) {
        shotsByFile[entry.key] = _galleryShotsJson(entry.value);
      }
    }
    return index.toPreviewFilesJson(shotsByFile: shotsByFile);
  }

  /// Removes oldest artifact pairs outside open tabs when [outDir] exceeds [maxOutBytes].
  Future<void> pruneOutArtifacts() async {
    if (!outDir.existsSync()) return;
    final files = outDir.listSync().whereType<File>().toList();
    var totalBytes = files.fold<int>(0, (sum, f) => sum + f.lengthSync());
    if (totalBytes <= maxOutBytes) return;

    final protectedIds = <String>{};
    for (final tab in openTabs) {
      for (final card in _cardsByFile[tab] ?? const <CardRenderState>[]) {
        protectedIds.add(card.key);
      }
    }

    final groups = <String, List<File>>{};
    for (final file in files) {
      final name = p.basename(file.path);
      final id = name
          .replaceFirst(RegExp(r'-0\.(png|viewinfo\.json)$'), '');
      if (protectedIds.contains(id)) continue;
      groups.putIfAbsent(id, () => []).add(file);
    }

    final sorted = groups.entries.toList()
      ..sort((a, b) {
        final aMtime = a.value
            .map((f) => f.lastModifiedSync().millisecondsSinceEpoch)
            .reduce((x, y) => x > y ? x : y);
        final bMtime = b.value
            .map((f) => f.lastModifiedSync().millisecondsSinceEpoch)
            .reduce((x, y) => x > y ? x : y);
        return aMtime.compareTo(bMtime);
      });

    for (final entry in sorted) {
      if (totalBytes <= maxOutBytes) break;
      for (final f in entry.value) {
        totalBytes -= f.lengthSync();
        f.deleteSync();
      }
    }
  }

  List<Map<String, Object?>> _warningsOf(List<CardRenderState> cards) => [
        for (final card in cards)
          for (final warning in card.warnings)
            {'index': card.index, 'previewId': card.previewId, ...warning},
      ];

  List<Map<String, Object?>> _tabsCliJson() => [
        for (final tab in openTabs)
          {
            'file': tab,
            'module': 'lib',
            'active': tab == activeFile,
            'stale': false,
            'vacant': null,
          },
      ];

  Map<String, Object?> _galleryShotsJson(List<CardRenderState> cards) {
    final front = <Map<String, Object?>>[];
    for (var i = 0; i < cards.length && front.length < 3; i++) {
      final c = cards[i];
      if (!c.rendered || c.ok != true) continue;
      front.add({
        'i': i,
        'name': c.definition.displayName,
        'variant': null,
        'image': {
          'url': c.imageUrl,
          'w': c.widthPx,
          'h': c.heightPx,
          'at': c.revision,
        },
      });
    }
    return {
      'sheets': cards.length,
      'front': front,
      'failure': null,
    };
  }

  List<Map<String, Object?>> _groupCardsJson(List<CardRenderState> cards) {
    final byGroup = <String, List<CardRenderState>>{};
    for (final card in cards) {
      byGroup.putIfAbsent(card.definition.group, () => []).add(card);
    }
    return [
      for (final entry in byGroup.entries)
        {
          'name': entry.key,
          'failed': entry.value.where((c) => c.ok == false).length,
          'cards': [
            for (final c in entry.value)
              c.toBoardCardJson(isFocus: c.index == focusIndex),
          ],
        },
    ];
  }

  void _syncCardsForFile(String filePath, List<PreviewDefinition> previews) {
    final previous = {
      for (final c in _cardsByFile[filePath] ?? const <CardRenderState>[])
        c.previewId: c,
    };
    final updated = <CardRenderState>[];
    for (var i = 0; i < previews.length; i++) {
      final def = previews[i];
      final prev = previous[def.id];
      updated.add(
        CardRenderState(
          index: i,
          definition: def,
          ok: prev?.ok,
          rendered: prev?.rendered ?? false,
          stale: prev?.stale ?? false,
          widthPx: prev?.widthPx ?? 0,
          heightPx: prev?.heightPx ?? 0,
          widthDp: def.widthDp ?? prev?.widthDp ?? 390.0,
          heightDp: def.heightDp ?? prev?.heightDp ?? 844.0,
          pxPerDp: prev?.pxPerDp ?? 2.0,
          renderMs: prev?.renderMs,
          revision: prev?.revision ?? 0,
          failure: prev?.failure,
          message: prev?.message,
          warnings: prev?.warnings ?? const [],
          settled: prev?.settled ?? true,
        ),
      );
    }
    _cardsByFile[filePath] = updated;
  }

  Future<void> _renderCard(CardRenderState card) async {
    final target = _targetFor(card);
    card.stale = false;
    _applyOutcome(card, target, await backend.renderPreview(target));
  }

  RenderTarget _targetFor(CardRenderState card) {
    final isFocus = identical(card, _activeFocusCard());
    final (wDp, hDp, dpr, padding, lookBar) =
        _effectiveGeometry(card, isFocus ? focusSize : null);
    return RenderTarget(
      preview: card.definition,
      imagePath: imageFile(card).path,
      treePath: treeFile(card).path,
      widthDp: wDp,
      heightDp: hDp,
      pixelRatio: dpr,
      padding: padding,
      showSystemUi: interactive && isFocus
          ? systemUiChoice == 'on' ||
              (systemUiChoice == 'auto' && card.definition.showSystemUi)
          : card.definition.showSystemUi,
      lookBar: lookBar,
    );
  }

  void _applyOutcome(
    CardRenderState card,
    RenderTarget target,
    RenderCardOutcome outcome,
  ) {
    card.ok = outcome.ok;
    card.rendered = outcome.hasImage;
    card.widthPx = outcome.widthPx;
    card.heightPx = outcome.heightPx;
    card.widthDp = target.widthDp;
    card.heightDp = target.heightDp;
    card.pxPerDp = target.pixelRatio;
    card.renderMs = outcome.renderMs;
    card.failure = outcome.failure;
    card.message = outcome.message;
    card.warnings = outcome.warnings;
    card.settled = outcome.settled;
    card.revision = _revisionSeq++;
    if (outcome.hasImage && interactive && identical(card, _activeFocusCard())) {
      _publishFocusFrame(card);
    }
  }

  void _publishFocusFrame(CardRenderState card) {
    final png = imageFile(card);
    if (!png.existsSync()) return;
    final bytes = png.readAsBytesSync();
    lastFrameBytes = bytes;
    if (!_frameController.isClosed) {
      _frameController.add(bytes);
    }
  }

  (double, double, double, InsetEdges?, String) _effectiveGeometry(
    CardRenderState card,
    ActiveScreenSize? override,
  ) {
    if (override != null) {
      return (
        override.widthDp,
        override.heightDp,
        override.pxPerDp,
        override.padding,
        override.lookBar ?? 'aosp',
      );
    }
    if (card.definition.device != null) {
      final model = devices.byId(card.definition.device!);
      if (model != null) {
        final posture = model.posture();
        return (
          posture.widthDp,
          posture.heightDp,
          posture.pxPerDp,
          card.definition.showSystemUi ? posture.deviceInsets.safeArea : null,
          model.lookBar,
        );
      }
    }
    return (
      card.definition.widthDp ?? 390.0,
      card.definition.heightDp ?? 844.0,
      2.0,
      null,
      'aosp',
    );
  }

  ActiveScreenSize? _parseScreenSize({
    String? size,
    String? device,
    bool folded = false,
    bool landscape = false,
    String? orientation,
  }) {
    if (device != null && device.isNotEmpty) {
      final model = devices.byId(device);
      if (model == null) {
        throw ArgumentError('Unknown device: $device');
      }
      final targetOrientation = orientation != null
          ? DeviceOrientation.parse(orientation)
          : (landscape
              ? (model.panel(folded).defaultOrientation == DeviceOrientation.portrait
                  ? DeviceOrientation.landscapeLeft
                  : DeviceOrientation.portrait)
              : model.panel(folded).defaultOrientation);
      return DeviceScreenSize(
        model.posture(folded: folded, orientation: targetOrientation),
      );
    }
    if (size == null || size == 'original') return null;
    if (size == 'narrow') return const CustomDpSize(wDp: 320, hDp: 640, preset: 'narrow');
    if (size == 'foldable') return const CustomDpSize(wDp: 673, hDp: 841, preset: 'foldable');
    final match = RegExp(r'^(\d+)\s*[x×]\s*(\d+)$').firstMatch(size);
    if (match != null) {
      return CustomDpSize(
        wDp: int.parse(match.group(1)!),
        hDp: int.parse(match.group(2)!),
      );
    }
    throw ArgumentError('Invalid size: $size');
  }

  CardRenderState? _activeFocusCard() {
    final cards = activeFile != null ? _cardsByFile[activeFile] : null;
    if (cards == null || focusIndex < 0 || focusIndex >= cards.length) return null;
    return cards[focusIndex];
  }

  List<String> _findTargetFiles(String target) {
    final asFile = File(target);
    if (asFile.existsSync()) return [p.normalize(asFile.absolute.path)];
    final byBase = index.resolveByBasename(target);
    if (byBase.isNotEmpty) return byBase;
    return [
      for (final entry in index.entries)
        if (entry.previews.any((pr) => pr.id == target || pr.symbolName == target))
          entry.path,
    ];
  }

  Map<String, Object?> _recordSelection({
    required String fullPath,
    required int line,
    String? node,
    List<String> chain = const [],
    List<String> userChain = const [],
    List<int>? bounds,
    String? previewId,
    required String by,
  }) {
    final card = _activeFocusCard();
    final ref = '@$fullPath#L$line';
    final sel = <String, Object?>{
      'ok': true,
      'ref': ref,
      'file': fullPath,
      'line': line,
      'node': node,
      'chain': chain,
      'userChain': userChain,
      'bounds': bounds == null || bounds.length < 4
          ? null
          : {'x': bounds[0], 'y': bounds[1], 'w': bounds[2] - bounds[0], 'h': bounds[3] - bounds[1]},
      'preview': card?.definition.toJson(index: card.index),
      'image': card != null ? imageFile(card).path : null,
      'tree': card != null ? treeFile(card).path : null,
      'interactive': interactive,
      'by': by,
      'at': DateTime.now().toIso8601String(),
    };
    selection = sel;
    _emitState();
    return sel;
  }

  void _completeWaiters(Map<String, Object?> result) {
    final pending = List<Completer<Map<String, Object?>>>.from(_waiters);
    _waiters.clear();
    for (final c in pending) {
      if (!c.isCompleted) c.complete(result);
    }
  }

  void _emitState() {
    version++;
    if (!_eventsController.isClosed) {
      _eventsController.add({'type': 'state', 'state': toViewerStateJson()});
    }
  }

  void _emitUiEvent(Map<String, Object?> event) {
    if (!_eventsController.isClosed) {
      _eventsController.add({'type': 'ui', 'event': event});
    }
  }

  Future<void> dispose() async {
    await _eventsController.close();
    await _frameController.close();
    await backend.dispose();
  }
}
