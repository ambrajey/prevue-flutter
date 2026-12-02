import 'dart:io';

import 'package:path/path.dart' as p;

/// Verification result for Flutter SDK artifacts needed by `fprevue`.
class ToolchainVerification {
  const ToolchainVerification({
    required this.ok,
    required this.missing,
  });

  final bool ok;
  final List<String> missing;
}

/// Resolved paths to the host machine's Flutter SDK compiler and headless engine.
class FlutterToolchain {
  const FlutterToolchain({
    required this.flutterRoot,
    required this.dartBin,
    required this.dartAotRuntime,
    required this.frontendServerSnapshot,
    required this.flutterPatchedSdk,
    required this.flutterTester,
    required this.icudtlDat,
  });

  final String flutterRoot;
  final String dartBin;
  final String dartAotRuntime;
  final String frontendServerSnapshot;
  final String flutterPatchedSdk;
  final String flutterTester;
  final String icudtlDat;

  /// Resolves Flutter SDK paths from `FLUTTER_ROOT`, `PATH`, or common install dirs.
  static FlutterToolchain resolve({String? explicitFlutterRoot}) {
    final root = _findFlutterRoot(explicitFlutterRoot);
    final cacheDir = p.join(root, 'bin', 'cache');
    final dartSdkBin = p.join(cacheDir, 'dart-sdk', 'bin');
    final dartBin = p.join(dartSdkBin, Platform.isWindows ? 'dart.exe' : 'dart');
    final dartAotRuntime = p.join(
      dartSdkBin,
      Platform.isWindows ? 'dartaotruntime.exe' : 'dartaotruntime',
    );
    final flutterPatchedSdk = p.join(
      cacheDir,
      'artifacts',
      'engine',
      'common',
      'flutter_patched_sdk',
    );

    final engineBase = p.join(cacheDir, 'artifacts', 'engine');
    final engineHostDir = _findEngineHostDir(engineBase);
    final testerName =
        Platform.isWindows ? 'flutter_tester.exe' : 'flutter_tester';
    final flutterTester = p.join(engineHostDir, testerName);
    final icudtlDat = p.join(engineHostDir, 'icudtl.dat');

    final engineSnapshot =
        p.join(engineHostDir, 'frontend_server_aot.dart.snapshot');
    final sdkSnapshot = p.join(
      dartSdkBin,
      'snapshots',
      'frontend_server_aot.dart.snapshot',
    );
    final frontendServerSnapshot = File(engineSnapshot).existsSync()
        ? engineSnapshot
        : sdkSnapshot;

    return FlutterToolchain(
      flutterRoot: root,
      dartBin: dartBin,
      dartAotRuntime: dartAotRuntime,
      frontendServerSnapshot: frontendServerSnapshot,
      flutterPatchedSdk: flutterPatchedSdk,
      flutterTester: flutterTester,
      icudtlDat: icudtlDat,
    );
  }

  /// Checks whether every required binary/snapshot/data file exists on disk.
  ToolchainVerification verify() {
    final missing = <String>[];
    void checkFile(String path, String label) {
      if (!File(path).existsSync()) missing.add('$label ($path)');
    }

    void checkDir(String path, String label) {
      if (!Directory(path).existsSync()) missing.add('$label ($path)');
    }

    checkDir(flutterRoot, 'flutterRoot');
    checkFile(dartBin, 'dart');
    checkFile(dartAotRuntime, 'dartaotruntime');
    checkFile(frontendServerSnapshot, 'frontend_server_aot.dart.snapshot');
    checkDir(flutterPatchedSdk, 'flutter_patched_sdk');
    checkFile(
      p.join(flutterPatchedSdk, 'platform_strong.dill'),
      'platform_strong.dill',
    );
    checkFile(flutterTester, 'flutter_tester');
    checkFile(icudtlDat, 'icudtl.dat');

    return ToolchainVerification(ok: missing.isEmpty, missing: missing);
  }

  static String _findFlutterRoot(String? explicitRoot) {
    if (explicitRoot != null && explicitRoot.trim().isNotEmpty) {
      return p.normalize(explicitRoot.trim());
    }
    final envRoot = Platform.environment['FLUTTER_ROOT'];
    if (envRoot != null &&
        envRoot.trim().isNotEmpty &&
        Directory(envRoot).existsSync()) {
      return p.normalize(envRoot);
    }

    final pathEnv = Platform.environment['PATH'] ?? '';
    for (final entry in pathEnv.split(Platform.isWindows ? ';' : ':')) {
      if (entry.isEmpty) continue;
      final candidate = p.join(
        entry,
        Platform.isWindows ? 'flutter.bat' : 'flutter',
      );
      if (File(candidate).existsSync()) {
        final resolved = File(candidate).resolveSymbolicLinksSync();
        return p.normalize(p.dirname(p.dirname(resolved)));
      }
    }

    final home = Platform.environment['HOME'] ?? '';
    final commonRoots = <String>[
      if (home.isNotEmpty) p.join(home, 'development', 'flutter'),
      if (home.isNotEmpty) p.join(home, 'flutter'),
      if (home.isNotEmpty) p.join(home, 'fvm', 'default'),
      '/opt/homebrew/share/flutter',
      '/usr/local/flutter',
    ];
    for (final dir in commonRoots) {
      if (Directory(p.join(dir, 'bin', 'cache')).existsSync()) {
        return p.normalize(dir);
      }
    }

    throw StateError(
      'Unable to locate Flutter SDK. Set FLUTTER_ROOT or add flutter/bin to PATH.',
    );
  }

  static String _findEngineHostDir(String engineBase) {
    final candidates = Platform.isMacOS
        ? ['darwin-arm64', 'darwin-x64']
        : Platform.isLinux
            ? ['linux-x64', 'linux-arm64']
            : ['windows-x64'];
    final testerName =
        Platform.isWindows ? 'flutter_tester.exe' : 'flutter_tester';
    for (final subdir in candidates) {
      final dir = p.join(engineBase, subdir);
      if (File(p.join(dir, testerName)).existsSync()) {
        return dir;
      }
    }
    return p.join(engineBase, candidates.first);
  }
}
