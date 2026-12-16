import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../discovery/project_scanner.dart';

/// Lays out the assets and fonts that the pubspecs declare, in the form that
/// `flutter_tester --flutter-assets-dir` reads.
///
/// The files are links into the project, so nothing is built or copied.
class AssetLayout {
  AssetLayout({required this.project, required this.directory});

  final ProjectInfo project;
  final Directory directory;

  static final _densityDir = RegExp(r'^(\d+(?:\.\d+)?)x$');

  /// The `N.Nx` directories next to the assets, listed once per [refresh].
  final _densityDirs = <String, List<(String, String)>>{};

  String? _signature;
  String? _packageConfigStamp;
  Map<String, String> _packageRoots = const {};
  List<_Pubspec> _packages = const [];

  /// Updates [directory] and returns whether a declared file changed. A running
  /// engine caches assets, so it must restart after a change.
  bool refresh() {
    _readPackages();
    _densityDirs.clear();
    final links = <String, String>{};
    final variants = <String, List<Object?>>{};
    final fonts = <Object?>[];
    final own = _Pubspec.read(project.rootPath, prefix: '');
    for (final pubspec in [?own, ..._packages]) {
      _collectAssets(pubspec, links, variants);
      _collectFonts(pubspec, links, fonts);
    }

    final signature = jsonEncode([
      fonts,
      for (final MapEntry(key: key, value: file) in links.entries)
        [key, file, _stampOf(file)],
    ]);
    if (signature == _signature) return false;
    _signature = signature;

    if (directory.existsSync()) directory.deleteSync(recursive: true);
    directory.createSync(recursive: true);
    for (final MapEntry(key: key, value: file) in links.entries) {
      Link(
        p.join(directory.path, Uri(path: key).path),
      ).createSync(file, recursive: true);
    }
    _write('FontManifest.json', fonts);
    // The harness encodes this file to the binary form that the framework reads.
    _write('AssetManifest.json', variants);
    return true;
  }

  void _write(String name, Object json) =>
      File(p.join(directory.path, name)).writeAsStringSync(jsonEncode(json));

  void _collectAssets(
    _Pubspec pubspec,
    Map<String, String> links,
    Map<String, List<Object?>> variants,
  ) {
    void add(String path) {
      final (key, file) = _resolve(pubspec, path);
      if (!File(file).existsSync()) return;
      links[key] = file;
      variants[key] = [
        {'asset': key},
        for (final (density, variant) in _densityVariants(file))
          {
            'asset': _variantKey(key, variant, links),
            'dpr': double.parse(density),
          },
      ];
    }

    for (final entry in pubspec.list('assets')) {
      final path = entry is YamlMap ? entry['path'] : entry;
      if (path is! String) continue;
      if (!path.endsWith('/')) {
        add(path);
        continue;
      }
      final dir = Directory(p.join(pubspec.root, path));
      if (!dir.existsSync()) continue;
      for (final file in dir.listSync().whereType<File>()) {
        add('$path${p.basename(file.path)}');
      }
    }
  }

  String _variantKey(String key, String file, Map<String, String> links) {
    final density = p.basename(p.dirname(file));
    final variantKey = p.url.join(
      p.url.dirname(key),
      density,
      p.basename(file),
    );
    links[variantKey] = file;
    return variantKey;
  }

  List<(String, String)> _densityVariants(String file) => [
    for (final (density, dir) in _densityDirsOf(p.dirname(file)))
      if (File(p.join(dir, p.basename(file))) case final variant
          when variant.existsSync())
        (density, variant.path),
  ];

  List<(String, String)> _densityDirsOf(String parent) =>
      _densityDirs[parent] ??= [
        for (final entity in Directory(parent).listSync())
          if (_densityDir.firstMatch(p.basename(entity.path)) case final match?)
            (match.group(1)!, entity.path),
      ];

  void _collectFonts(
    _Pubspec pubspec,
    Map<String, String> links,
    List<Object?> fonts,
  ) {
    for (final family in pubspec.list('fonts').whereType<YamlMap>()) {
      final files = <Object?>[];
      for (final font in (family['fonts'] as YamlList? ?? const [])) {
        final path = font is YamlMap ? font['asset'] : null;
        if (path is! String) continue;
        final (key, file) = _resolve(pubspec, path);
        if (!File(file).existsSync()) continue;
        links[key] = file;
        files.add({
          'asset': key,
          if (font['weight'] != null) 'weight': font['weight'],
          if (font['style'] != null) 'style': font['style'],
        });
      }
      fonts.add({
        'family': '${pubspec.prefix}${family['family']}',
        'fonts': files,
      });
    }
  }

  /// `packages/<name>/<path>` names a file in the `lib/` of that package.
  (String key, String file) _resolve(_Pubspec pubspec, String path) {
    final own = p.join(pubspec.root, path);
    final parts = path.split('/');
    if (parts.first == 'packages' && parts.length > 2) {
      final root = _packageRoots[parts[1]];
      if (root != null && !File(own).existsSync()) {
        return (path, p.joinAll([root, 'lib', ...parts.skip(2)]));
      }
    }
    return ('${pubspec.prefix}$path', own);
  }

  void _readPackages() {
    final stamp = _stampOf(project.packageConfigPath);
    if (stamp == _packageConfigStamp) return;
    _packageConfigStamp = stamp;

    final config = File(project.packageConfigPath);
    final json = jsonDecode(config.readAsStringSync()) as Map<String, Object?>;
    _packageRoots = {
      for (final package
          in (json['packages']! as List<Object?>).cast<Map<String, Object?>>())
        package['name']! as String: p.normalize(
          config.uri.resolve(package['rootUri']! as String).toFilePath(),
        ),
    };
    _packages = [
      for (final MapEntry(key: name, value: root) in _packageRoots.entries)
        if (name != project.packageName)
          ?_Pubspec.read(root, prefix: 'packages/$name/'),
    ];
  }

  static String _stampOf(String file) {
    final stat = File(file).statSync();
    return '${stat.modified.microsecondsSinceEpoch}:${stat.size}';
  }
}

/// The `flutter:` section of one pubspec that declares assets or fonts.
class _Pubspec {
  const _Pubspec(this.root, this.prefix, this._flutter);

  final String root;

  /// Empty for the application, `packages/<name>/` for a dependency.
  final String prefix;
  final YamlMap _flutter;

  static final _declaresFiles = RegExp(
    r'^\s+(?:assets|fonts):',
    multiLine: true,
  );

  static _Pubspec? read(String root, {required String prefix}) {
    final file = File(p.join(root, 'pubspec.yaml'));
    if (!file.existsSync()) return null;
    final source = file.readAsStringSync();
    if (!_declaresFiles.hasMatch(source)) return null;
    final yaml = loadYaml(source);
    final flutter = yaml is YamlMap ? yaml['flutter'] : null;
    return flutter is YamlMap ? _Pubspec(root, prefix, flutter) : null;
  }

  List<Object?> list(String field) =>
      _flutter[field] as YamlList? ?? const <Object?>[];
}
