import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Orientation of a device preview posture.
enum DeviceOrientation {
  portrait('portrait', 0),
  landscapeLeft('landscape-left', -90),
  landscapeRight('landscape-right', 90);

  const DeviceOrientation(this.key, this.degrees);
  final String key;
  final int degrees;

  static DeviceOrientation parse(String key) =>
      values.firstWhere(
        (o) => o.key == key,
        orElse: () => throw ArgumentError('Unknown orientation: $key'),
      );
}

/// Edge insets in logical dp.
class InsetEdges {
  const InsetEdges({
    this.left = 0.0,
    this.top = 0.0,
    this.right = 0.0,
    this.bottom = 0.0,
  });

  factory InsetEdges.fromJson(Map<String, Object?>? json) {
    if (json == null) return const InsetEdges();
    double numOrZero(String key) =>
        (json[key] as num?)?.toDouble() ?? 0.0;
    return InsetEdges(
      left: numOrZero('left'),
      top: numOrZero('top'),
      right: numOrZero('right'),
      bottom: numOrZero('bottom'),
    );
  }

  final double left;
  final double top;
  final double right;
  final double bottom;

  InsetEdges mirrored() =>
      InsetEdges(left: right, top: top, right: left, bottom: bottom);

  InsetEdges copyWith({
    double? left,
    double? top,
    double? right,
    double? bottom,
  }) =>
      InsetEdges(
        left: left ?? this.left,
        top: top ?? this.top,
        right: right ?? this.right,
        bottom: bottom ?? this.bottom,
      );

  static InsetEdges max(InsetEdges a, InsetEdges b) => InsetEdges(
        left: a.left > b.left ? a.left : b.left,
        top: a.top > b.top ? a.top : b.top,
        right: a.right > b.right ? a.right : b.right,
        bottom: a.bottom > b.bottom ? a.bottom : b.bottom,
      );

  Map<String, double> toJson() => {
        'left': left,
        'top': top,
        'right': right,
        'bottom': bottom,
      };
}

/// Evidence provenance for a posture's measured insets.
class InsetEvidence {
  const InsetEvidence({
    required this.source,
    required this.kind,
    required this.sourceUrl,
    required this.capturedAt,
    required this.conditions,
  });

  final String source;
  final String kind;
  final String sourceUrl;
  final String? capturedAt;
  final Map<String, String> conditions;

  Map<String, Object?> toJson() => {
        'source': source,
        'kind': kind,
        'sourceUrl': sourceUrl,
        'capturedAt': capturedAt,
        'conditions': conditions,
      };
}

/// Combined inset bands for one device posture (in logical dp).
class DeviceInsetValues {
  const DeviceInsetValues({
    required this.safeArea,
    required this.statusBars,
    required this.navigationBars,
    required this.captionBar,
    required this.displayCutout,
    required this.hasMeasuredBands,
    required this.evidence,
  });

  final InsetEdges safeArea;
  final InsetEdges statusBars;
  final InsetEdges navigationBars;
  final InsetEdges captionBar;
  final InsetEdges displayCutout;
  final bool hasMeasuredBands;
  final InsetEvidence evidence;

  InsetEdges get systemOverlays => InsetEdges.max(
        InsetEdges.max(statusBars, navigationBars),
        captionBar,
      );

  DeviceInsetValues mirrored() => DeviceInsetValues(
        safeArea: safeArea.mirrored(),
        statusBars: statusBars.mirrored(),
        navigationBars: navigationBars.mirrored(),
        captionBar: captionBar.mirrored(),
        displayCutout: displayCutout.mirrored(),
        hasMeasuredBands: hasMeasuredBands,
        evidence: evidence,
      );

  Map<String, Object?> toInsetProfileJson() => {
        'safeArea': safeArea.toJson(),
        'measured': hasMeasuredBands
            ? {
                'statusBars': statusBars.toJson(),
                'navigationBars': navigationBars.toJson(),
                'captionBar': captionBar.toJson(),
                'displayCutout': displayCutout.toJson(),
              }
            : null,
        'evidence': evidence.toJson(),
      };

  Map<String, Object?> toAppInsetsJson() => {
        'statusBars': statusBars.toJson(),
        'navigationBars': navigationBars.toJson(),
        'captionBar': captionBar.toJson(),
        'displayCutout': displayCutout.toJson(),
        'systemOverlays': systemOverlays.toJson(),
      };
}

/// A physical screen on a device (`open` or foldable `cover`).
class DevicePanel {
  const DevicePanel({
    required this.widthPx,
    required this.heightPx,
    required this.dpi,
    required this.hingePx,
    required this.fixed,
    required this.insetsByOrientation,
  });

  final int widthPx;
  final int heightPx;
  final int dpi;
  final double? hingePx;
  final bool fixed;
  final Map<DeviceOrientation, DeviceInsetValues> insetsByOrientation;

  DeviceOrientation get defaultOrientation => widthPx > heightPx
      ? DeviceOrientation.landscapeLeft
      : DeviceOrientation.portrait;
}

/// A specific device posture (device + folded state + orientation).
class DevicePosture {
  const DevicePosture({
    required this.model,
    required this.folded,
    required this.orientation,
    required this.basisOrientation,
    required this.deviceInsets,
  });

  final DeviceModel model;
  final bool folded;
  final DeviceOrientation orientation;
  final DeviceOrientation basisOrientation;
  final DeviceInsetValues deviceInsets;

  DevicePanel get panel => model.panel(folded);
  int get dpi => panel.dpi;
  double get pxPerDp => dpi / 160.0;

  bool get landscape =>
      (orientation != DeviceOrientation.portrait) !=
      (panel.widthPx > panel.heightPx);

  int get widthPx => orientation == DeviceOrientation.portrait
      ? (panel.widthPx < panel.heightPx ? panel.widthPx : panel.heightPx)
      : (panel.widthPx > panel.heightPx ? panel.widthPx : panel.heightPx);

  int get heightPx => orientation == DeviceOrientation.portrait
      ? (panel.widthPx > panel.heightPx ? panel.widthPx : panel.heightPx)
      : (panel.widthPx < panel.heightPx ? panel.widthPx : panel.heightPx);

  double get widthDp => _dp(widthPx);
  double get heightDp => _dp(heightPx);
  double? get hingeDp => panel.hingePx != null ? _dp(panel.hingePx!) : null;

  String get key => _keyFor(orientation);

  String get basisPostureKey => _keyFor(basisOrientation);

  String _keyFor(DeviceOrientation o) {
    final isLandscape = (o != DeviceOrientation.portrait) !=
        (panel.widthPx > panel.heightPx);
    return [
      model.id,
      if (folded) 'folded',
      if (isLandscape) 'land',
      if (o == DeviceOrientation.landscapeRight) 'right',
    ].join('-');
  }

  double _dp(num px) => (px * 160.0 / dpi * 100).round() / 100.0;

  Map<String, Object?> toSizeJson() => {
        'kind': 'device',
        'device': model.id,
        'name': model.label,
        'folded': folded,
        'landscape': landscape,
        'widthDp': widthDp,
        'heightDp': heightDp,
        'hingeDp': hingeDp,
        'dpi': dpi,
        'orientation': orientation.key,
        'widthPx': widthPx,
        'heightPx': heightPx,
        'insetProfile': deviceInsets.toInsetProfileJson(),
      };

  Map<String, Object?> toDeviceInsetsJson() => {
        'posture': key,
        'basisPosture': basisPostureKey,
        'values': deviceInsets.toAppInsetsJson(),
        'evidence': {
          'source': deviceInsets.evidence.source,
          'sourceUrl': deviceInsets.evidence.sourceUrl,
          'kind': deviceInsets.evidence.kind,
        },
      };

  Map<String, Object?> toBarInsetsJson() => {
        'statusDp': deviceInsets.statusBars.top,
        'navDp': deviceInsets.navigationBars.bottom,
        'source': deviceInsets.evidence.source,
        'kind': deviceInsets.evidence.kind,
        'sourceUrl': deviceInsets.evidence.sourceUrl,
      };
}

/// Hardware device profile parsed from `plugin/devices/*.json`.
class DeviceModel {
  const DeviceModel({
    required this.id,
    required this.label,
    required this.order,
    required this.lookBar,
    required this.open,
    this.cover,
  });

  final String id;
  final String label;
  final int order;
  final String lookBar;
  final DevicePanel open;
  final DevicePanel? cover;

  DevicePanel panel(bool folded) {
    if (!folded) return open;
    final c = cover;
    if (c == null) {
      throw ArgumentError('$label does not fold');
    }
    return c;
  }

  DevicePosture posture({
    bool folded = false,
    DeviceOrientation? orientation,
  }) {
    final targetPanel = panel(folded);
    final chosen = orientation ?? targetPanel.defaultOrientation;
    if (targetPanel.fixed && chosen != targetPanel.defaultOrientation) {
      throw ArgumentError(
        '$label supports only ${targetPanel.defaultOrientation.key}',
      );
    }
    final direct = targetPanel.insetsByOrientation[chosen];
    if (direct != null) {
      return DevicePosture(
        model: this,
        folded: folded,
        orientation: chosen,
        basisOrientation: chosen,
        deviceInsets: direct,
      );
    }
    if (chosen == DeviceOrientation.landscapeRight) {
      final left = targetPanel.insetsByOrientation[DeviceOrientation.landscapeLeft];
      if (left != null) {
        return DevicePosture(
          model: this,
          folded: folded,
          orientation: chosen,
          basisOrientation: DeviceOrientation.landscapeLeft,
          deviceInsets: left.mirrored(),
        );
      }
    }
    final fallbackEntry = targetPanel.insetsByOrientation.entries.first;
    return DevicePosture(
      model: this,
      folded: folded,
      orientation: chosen,
      basisOrientation: fallbackEntry.key,
      deviceInsets: fallbackEntry.value,
    );
  }
}

/// Registry of all device profiles loaded from `plugin/devices/*.json`.
class DeviceSpecs {
  DeviceSpecs(List<DeviceModel> devices)
      : devices = List.unmodifiable(
          <DeviceModel>[...devices]..sort((a, b) => a.order.compareTo(b.order)),
        ) {
    for (final d in this.devices) {
      _byId[d.id] = d;
    }
  }

  final List<DeviceModel> devices;
  final Map<String, DeviceModel> _byId = {};

  List<String> get ids => devices.map((d) => d.id).toList();

  DeviceModel? byId(String id) => _byId[id];

  static DeviceSpecs loadFromDirectory(String dirPath) {
    final dir = Directory(dirPath);
    if (!dir.existsSync()) {
      throw ArgumentError('Devices directory not found: $dirPath');
    }
    final models = <DeviceModel>[];
    for (final entity in dir.listSync()) {
      if (entity is File && entity.path.endsWith('.json')) {
        final json =
            jsonDecode(entity.readAsStringSync()) as Map<String, Object?>;
        models.add(_parseDevice(json));
      }
    }
    return DeviceSpecs(models);
  }

  /// Resolves the `plugin/devices` directory relative to the package root.
  static String? defaultDevicesDir({String? packageRoot}) {
    final candidates = <String>[
      if (packageRoot != null) p.join(packageRoot, 'plugin', 'devices'),
      p.join(Directory.current.path, 'plugin', 'devices'),
      p.join(p.dirname(Platform.script.toFilePath()), '..', 'plugin', 'devices'),
    ];
    for (final dir in candidates) {
      if (Directory(dir).existsSync()) return p.normalize(dir);
    }
    return null;
  }

  static DeviceModel _parseDevice(Map<String, Object?> raw) {
    final measured = raw['measured'] as Map<String, Object?>;
    final defaultDpi = (measured['dpi'] as num).toInt();
    final screens = measured['screens'] as Map<String, Object?>;
    final look = raw['look'] as Map<String, Object?>;

    final open = _parsePanel(
      screens['open'] as Map<String, Object?>,
      defaultDpi,
    );
    final coverRaw = screens['cover'] as Map<String, Object?>?;
    final cover = coverRaw != null ? _parsePanel(coverRaw, defaultDpi) : null;

    return DeviceModel(
      id: raw['id'] as String,
      label: raw['label'] as String,
      order: (raw['order'] as num).toInt(),
      lookBar: look['bar'] as String,
      open: open,
      cover: cover,
    );
  }

  static DevicePanel _parsePanel(Map<String, Object?> raw, int defaultDpi) {
    final posturesRaw = raw['postures'] as Map<String, Object?>;
    final dpi = (raw['dpi'] as num?)?.toInt() ?? defaultDpi;
    final insetsByOrientation = <DeviceOrientation, DeviceInsetValues>{};

    for (final entry in posturesRaw.entries) {
      final orientation = DeviceOrientation.parse(entry.key);
      final pRaw = entry.value as Map<String, Object?>;
      insetsByOrientation[orientation] = _parsePostureInsets(pRaw);
    }

    return DevicePanel(
      widthPx: (raw['widthPx'] as num).toInt(),
      heightPx: (raw['heightPx'] as num).toInt(),
      dpi: dpi,
      hingePx: (raw['hingePx'] as num?)?.toDouble(),
      fixed: posturesRaw.length == 1,
      insetsByOrientation: insetsByOrientation,
    );
  }

  static DeviceInsetValues _parsePostureInsets(Map<String, Object?> raw) {
    final kind = raw['source'] as String;
    final site = kind == 'site' ? 'safearea.info' : 'windowinsets.info';
    final rawConditions =
        (raw['conditions'] as Map<String, Object?>?) ?? const {};
    final conditions = rawConditions.map(
      (k, v) => MapEntry(k, v.toString()),
    );
    final evidence = InsetEvidence(
      source: site,
      kind: kind,
      sourceUrl: raw['url'] as String,
      capturedAt: raw['capturedAt'] as String?,
      conditions: conditions,
    );

    final safeArea = InsetEdges.fromJson(
      raw['safeArea'] as Map<String, Object?>?,
    );
    final insets = raw['insets'] as Map<String, Object?>?;
    if (insets != null) {
      InsetEdges dpOf(String band) {
        final b = insets[band] as Map<String, Object?>?;
        return InsetEdges.fromJson(b?['dp'] as Map<String, Object?>?);
      }

      return DeviceInsetValues(
        safeArea: safeArea,
        statusBars: dpOf('statusBars'),
        navigationBars: dpOf('navigationBars'),
        captionBar: dpOf('captionBar'),
        displayCutout: dpOf('displayCutout'),
        hasMeasuredBands: true,
        evidence: evidence,
      );
    }

    return DeviceInsetValues(
      safeArea: safeArea,
      statusBars: InsetEdges(top: safeArea.top),
      navigationBars: InsetEdges(bottom: safeArea.bottom),
      captionBar: const InsetEdges(),
      displayCutout: safeArea.copyWith(bottom: 0.0),
      hasMeasuredBands: false,
      evidence: evidence,
    );
  }
}
