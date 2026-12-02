import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'preview_locator.dart';

/// Resolved Flutter/Dart project metadata.
class ProjectInfo {
  const ProjectInfo({
    required this.rootPath,
    required this.packageName,
    required this.packageConfigPath,
    this.sourceRoots = const ['lib'],
  });

  final String rootPath;
  final String packageName;
  final String packageConfigPath;
  final List<String> sourceRoots;

  bool get hasPackageConfig => File(packageConfigPath).existsSync();
}

/// Scanned index entry for a single `.dart` file in a project.
class ProjectFileEntry {
  const ProjectFileEntry({
    required this.path,
    required this.relativePath,
    required this.module,
    required this.mtimeMs,
    required this.previews,
    required this.definedWidgets,
  });

  final String path;
  final String relativePath;
  final String module;
  final int mtimeMs;
  final List<PreviewDefinition> previews;
  final List<String> definedWidgets;
}

/// Full repository index powering `/project-files.json`, `/preview-files.json`,
/// and basename resolution for `/viewer/point`.
class ProjectIndex {
  const ProjectIndex({
    required this.project,
    required this.entries,
  });

  final ProjectInfo project;
  final List<ProjectFileEntry> entries;

  /// Resolves a basename (e.g. `pearl_previews.dart`) to matching full file paths.
  List<String> resolveByBasename(String fileName) {
    final normalized = p.basename(fileName);
    return entries
        .where((e) => p.basename(e.path) == normalized)
        .map((e) => e.path)
        .toList();
  }

  /// Finds all preview definitions calling [widgetName] across the repository.
  List<PreviewDefinition> findPreviewsCalling(String widgetName) {
    final out = <PreviewDefinition>[];
    for (final entry in entries) {
      for (final preview in entry.previews) {
        if (preview.symbolName == widgetName ||
            preview.calls.contains(widgetName)) {
          out.add(preview);
        }
      }
    }
    return out;
  }

  /// Payload for `GET /project-files.json`.
  Map<String, Object?> toProjectFilesJson() {
    final byBasename = <String, List<String>>{};
    for (final entry in entries) {
      final base = p.basename(entry.relativePath);
      byBasename.putIfAbsent(base, () => []).add(entry.relativePath);
    }
    for (final list in byBasename.values) {
      list.sort();
    }
    return {
      'root': project.rootPath,
      'roots': project.sourceRoots,
      'files': byBasename,
    };
  }

  /// Payload for `GET /preview-files.json`.
  Map<String, Object?> toPreviewFilesJson({
    Map<String, Map<String, Object?>?>? shotsByFile,
    bool ready = true,
  }) {
    final previewFiles = entries.where((e) => e.previews.isNotEmpty).toList()
      ..sort((a, b) => b.mtimeMs.compareTo(a.mtimeMs));

    final filesJson = previewFiles.map((e) {
      final fnNames = e.previews.map((pr) => pr.id).toList();
      final previewCalls = e.previews
          .map((pr) => {'fn': pr.id, 'calls': pr.calls})
          .toList();
      return {
        'path': e.path,
        'rel': e.relativePath,
        'module': e.module,
        'mtime': e.mtimeMs,
        'functions': fnNames,
        'previews': previewCalls,
        'shots': shotsByFile?[e.path],
      };
    }).toList();

    final composablesJson = <Map<String, Object?>>[];
    for (final e in entries) {
      for (final name in e.definedWidgets) {
        composablesJson.add({
          'name': name,
          'path': e.path,
          'rel': e.relativePath,
          'module': e.module,
        });
      }
    }

    return {
      'ready': ready,
      'files': filesJson,
      'composables': composablesJson,
    };
  }
}

/// Discovers Flutter project boundaries and scans Dart source files for previews.
class ProjectScanner {
  ProjectScanner({PreviewLocator? locator})
      : _locator = locator ?? PreviewLocator();

  final PreviewLocator _locator;

  /// Walks upward from [startPath] until a directory containing `pubspec.yaml` is found.
  static ProjectInfo? findProjectRoot(String startPath) {
    var current = Directory(
      FileSystemEntity.isDirectorySync(startPath)
          ? startPath
          : p.dirname(startPath),
    ).absolute;

    while (true) {
      final pubspec = File(p.join(current.path, 'pubspec.yaml'));
      if (pubspec.existsSync()) {
        final name = _readPackageName(pubspec) ?? p.basename(current.path);
        final packageConfig = p.join(
          current.path,
          '.dart_tool',
          'package_config.json',
        );
        return ProjectInfo(
          rootPath: current.path,
          packageName: name,
          packageConfigPath: packageConfig,
        );
      }
      final parent = current.parent;
      if (parent.path == current.path) return null;
      current = parent;
    }
  }

  static String? _readPackageName(File pubspec) {
    try {
      final doc = loadYaml(pubspec.readAsStringSync());
      if (doc is YamlMap) {
        final name = doc['name'];
        if (name is String && name.trim().isNotEmpty) {
          return name.trim();
        }
      }
    } catch (_) {
      // Fallback to directory name if YAML cannot be parsed.
    }
    return null;
  }

  /// Scans all `.dart` files inside `project.sourceRoots` (default `['lib']`).
  Future<ProjectIndex> scan(ProjectInfo project) async {
    final entries = <ProjectFileEntry>[];

    for (final sourceRoot in project.sourceRoots) {
      final dir = Directory(p.join(project.rootPath, sourceRoot));
      if (!dir.existsSync()) continue;

      final dartFiles = <File>[];
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File && entity.path.endsWith('.dart')) {
          dartFiles.add(entity);
        }
      }
      dartFiles.sort((a, b) => a.path.compareTo(b.path));

      for (final file in dartFiles) {
        final stat = file.statSync();
        final source = file.readAsStringSync();
        final previews = _locator.locateInSource(source, filePath: file.path);
        final defined = _locator.locateDefinedWidgets(source);
        final rel = p.relative(file.path, from: project.rootPath).replaceAll('\\', '/');
        entries.add(
          ProjectFileEntry(
            path: file.path,
            relativePath: rel,
            module: sourceRoot,
            mtimeMs: stat.modified.millisecondsSinceEpoch,
            previews: previews,
            definedWidgets: defined,
          ),
        );
      }
    }

    return ProjectIndex(project: project, entries: entries);
  }
}
