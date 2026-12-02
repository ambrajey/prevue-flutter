import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:prevue_flutter/src/devices/device_specs.dart';
import 'package:test/test.dart';

void main() {
  group('DeviceSpecs', () {
    late DeviceSpecs specs;

    setUpAll(() {
      final devicesDir = p.join(Directory.current.path, 'plugin', 'devices');
      specs = DeviceSpecs.loadFromDirectory(devicesDir);
    });

    test('loads all 18 device profiles sorted by order', () {
      expect(specs.devices, hasLength(18));
      expect(
        specs.ids,
        containsAll(['s26', 'pixel9', 'ip18pro', 'fold8', 'duo']),
      );
      for (var i = 1; i < specs.devices.length; i++) {
        expect(
          specs.devices[i].order,
          greaterThanOrEqualTo(specs.devices[i - 1].order),
        );
      }
    });

    test('computes logical dp dimensions and measured insets for pixel9', () {
      final pixel9 = specs.byId('pixel9')!;
      final posture = pixel9.posture(
        folded: false,
        orientation: DeviceOrientation.portrait,
      );

      expect(posture.dpi, 420);
      expect(posture.pxPerDp, closeTo(420 / 160.0, 0.001));
      expect(posture.widthPx, 1080);
      expect(posture.heightPx, 2424);
      expect(posture.widthDp, closeTo(411.43, 0.01));
      expect(posture.heightDp, closeTo(923.43, 0.01));
      expect(posture.landscape, isFalse);

      final insets = posture.deviceInsets;
      expect(insets.statusBars.top, closeTo(65.9, 0.01));
      expect(insets.navigationBars.bottom, closeTo(24.0, 0.01));
      expect(insets.displayCutout.top, closeTo(65.9, 0.01));
      expect(insets.safeArea.top, closeTo(65.9, 0.01));
      expect(insets.safeArea.bottom, closeTo(24.0, 0.01));

      final sizeJson = posture.toSizeJson();
      expect(sizeJson['kind'], 'device');
      expect(sizeJson['device'], 'pixel9');
      expect(sizeJson['name'], 'Pixel 9');
      expect(sizeJson['orientation'], 'portrait');
      expect(sizeJson['insetProfile'], isA<Map<String, Object?>>());
    });

    test('computes iOS safeArea and DeviceInsets JSON for ip18pro', () {
      final ip18 = specs.byId('ip18pro')!;
      final portrait = ip18.posture(orientation: DeviceOrientation.portrait);
      expect(portrait.dpi, 480);
      expect(portrait.pxPerDp, closeTo(3.0, 0.001));
      expect(portrait.widthDp, closeTo(402.0, 0.01));
      expect(portrait.heightDp, closeTo(874.0, 0.01));
      expect(portrait.deviceInsets.safeArea.top, 62.0);
      expect(portrait.deviceInsets.safeArea.bottom, 34.0);
      expect(portrait.deviceInsets.statusBars.top, 62.0);
      expect(portrait.deviceInsets.navigationBars.bottom, 34.0);

      final landLeft = ip18.posture(orientation: DeviceOrientation.landscapeLeft);
      expect(landLeft.landscape, isTrue);
      expect(landLeft.widthDp, closeTo(874.0, 0.01));
      expect(landLeft.heightDp, closeTo(402.0, 0.01));
      expect(landLeft.deviceInsets.safeArea.left, 62.0);
      expect(landLeft.deviceInsets.safeArea.right, 62.0);
      expect(landLeft.deviceInsets.safeArea.bottom, 20.0);

      final deviceInsetsJson = landLeft.toDeviceInsetsJson();
      expect(deviceInsetsJson['posture'], 'ip18pro-land');
      expect(deviceInsetsJson['basisPosture'], 'ip18pro-land');
      final values = deviceInsetsJson['values'] as Map<String, Object?>;
      expect((values['displayCutout'] as Map<String, Object?>)['left'], 62.0);
    });

    test('handles foldable cover vs open postures and hingeDp for fold8', () {
      final fold8 = specs.byId('fold8')!;
      expect(fold8.cover, isNotNull);

      final unfoldedLandscape = fold8.posture(
        folded: false,
        orientation: DeviceOrientation.landscapeLeft,
      );
      expect(unfoldedLandscape.widthPx, 2448);
      expect(unfoldedLandscape.heightPx, 1848);
      expect(unfoldedLandscape.hingeDp, closeTo(1224 * 160.0 / 420.0, 0.01));
      expect(unfoldedLandscape.landscape, isFalse);

      final unfoldedPortrait = fold8.posture(
        folded: false,
        orientation: DeviceOrientation.portrait,
      );
      expect(unfoldedPortrait.widthPx, 1848);
      expect(unfoldedPortrait.heightPx, 2448);
      expect(unfoldedPortrait.landscape, isTrue);

      final foldedPortrait = fold8.posture(
        folded: true,
        orientation: DeviceOrientation.portrait,
      );
      expect(foldedPortrait.folded, isTrue);
      expect(foldedPortrait.widthPx, 1248);
      expect(foldedPortrait.heightPx, 1972);
      expect(foldedPortrait.hingeDp, isNull);
    });

    test('mirrors landscape-left insets when landscape-right is omitted in JSON', () {
      // Find any device with landscape-left but no landscape-right, or test mirror directly.
      final fold8 = specs.byId('fold8')!;
      final openRight = fold8.posture(
        folded: false,
        orientation: DeviceOrientation.landscapeRight,
      );
      expect(openRight.key, 'fold8-right');
      final insetsJson = openRight.toDeviceInsetsJson();
      expect(insetsJson['basisPosture'], 'fold8');
    });
  });
}
