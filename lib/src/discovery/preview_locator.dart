import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Whether a discovered preview is a top-level function or a widget class.
enum PreviewKind { function, widgetClass }

/// Metadata for one discovered preview target inside a Dart source file.
class PreviewDefinition {
  const PreviewDefinition({
    required this.id,
    required this.symbolName,
    required this.displayName,
    required this.group,
    required this.filePath,
    required this.lineNumber,
    required this.kind,
    this.widthDp,
    this.heightDp,
    this.device,
    this.showSystemUi = false,
    this.calls = const [],
  });

  final String id;

  /// Unique in the project, unlike [id]: two files can declare the same name.
  /// Names the artifacts and the harness registry entry.
  String get key {
    final file = sha256.convert(utf8.encode(p.normalize(filePath))).toString();
    return '$id-${file.substring(0, 8)}';
  }

  final String symbolName;
  final String displayName;
  final String group;
  final String filePath;
  final int lineNumber;
  final PreviewKind kind;
  final double? widthDp;
  final double? heightDp;
  final String? device;
  final bool showSystemUi;
  final List<String> calls;

  PreviewDefinition copyWith({List<String>? calls}) => PreviewDefinition(
        id: id,
        symbolName: symbolName,
        displayName: displayName,
        group: group,
        filePath: filePath,
        lineNumber: lineNumber,
        kind: kind,
        widthDp: widthDp,
        heightDp: heightDp,
        device: device,
        showSystemUi: showSystemUi,
        calls: calls ?? this.calls,
      );

  Map<String, Object?> toJson({required int index}) => {
        'fqn': '$filePath::$id',
        'previewId': id,
        'symbol': symbolName,
        'name': displayName,
        'group': group,
        'kind': kind.name,
        'file': filePath,
        'line': lineNumber,
        'index': index,
        'params': {
          if (widthDp != null) 'widthDp': widthDp.toString(),
          if (heightDp != null) 'heightDp': heightDp.toString(),
          if (device != null) 'device': device,
          if (showSystemUi) 'showSystemUi': 'true',
        },
        'methodParams': const <Object?>[],
      };
}

class _ParsedAnnotation {
  const _ParsedAnnotation({
    this.name,
    this.group,
    this.widthDp,
    this.heightDp,
    this.device,
    this.showSystemUi = false,
  });

  final String? name;
  final String? group;
  final double? widthDp;
  final double? heightDp;
  final String? device;
  final bool showSystemUi;
}

class _TopLevelBlock {
  const _TopLevelBlock({
    required this.header,
    required this.body,
    required this.lineNumber,
    required this.annotations,
  });

  final String header;
  final String body;
  final int lineNumber;
  final List<_ParsedAnnotation> annotations;
}

/// Discovers Flutter previews in Dart files without requiring external tooling.
///
/// Supports:
/// - `@Preview(...)` and `@preview` annotations
/// - Zero-config comment annotations (`// @Preview(...)` / `/// @Preview(...)`)
/// - Convention top-level functions (`Widget fooPreview()` / `Widget previewFoo()`)
/// - Convention zero-arg `*Preview` classes extending `StatelessWidget`/`StatefulWidget`
class PreviewLocator {
  static final _classRegex = RegExp(
    r'^(?:abstract\s+|base\s+|final\s+|sealed\s+|interface\s+|mixin\s+)*'
    r'class\s+([A-Za-z_][A-Za-z0-9_]*)'
    r'(?:<[^>]*>)?'
    r'\s+extends\s+([A-Za-z_][A-Za-z0-9_]*)'
    r'(?:\s*<\s*([A-Za-z_][A-Za-z0-9_]*)\s*>)?',
  );

  static final _funcRegex = RegExp(
    r'^(?:(Widget|PreferredSizeWidget)\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*\(([\s\S]*)\)\s*$',
  );

  static final _callRegex = RegExp(
    r'\b([A-Z][A-Za-z0-9_]*)(?:\s*\.[a-zA-Z_][A-Za-z0-9_]*)?\s*(?:<[^>]*>)?\s*\(',
  );

  static final _annotationCommentRegex = RegExp(
    r'^///?\s*@(?:Preview\s*\(([\s\S]*)\)|preview\b)\s*$',
  );

  static final _annotationCodeRegex = RegExp(
    r'^@(?:Preview\s*\(([\s\S]*)\)|preview\b)\s*$',
  );

  /// Reads [filePath] from disk and locates all previews inside it.
  List<PreviewDefinition> locateInFile(String filePath) {
    final file = File(filePath);
    if (!file.existsSync()) return const [];
    return locateInSource(file.readAsStringSync(), filePath: filePath);
  }

  /// Locates all previews inside Dart [source] for [filePath].
  List<PreviewDefinition> locateInSource(
    String source, {
    required String filePath,
  }) {
    final normalized = source.replaceAll('\r\n', '\n');
    final blocks = _extractTopLevelBlocks(normalized);

    // Collect widget calls from companion State<WidgetName> classes in the same file
    // so StatefulWidget previews report the widgets built inside their State class.
    final stateCallsByWidget = <String, List<String>>{};
    for (final block in blocks) {
      final cls = _classRegex.firstMatch(block.header.trim());
      if (cls == null) continue;
      final superClass = cls.group(2);
      final stateTarget = cls.group(3);
      if (superClass == 'State' && stateTarget != null) {
        stateCallsByWidget[stateTarget] = _extractCalls(block.body);
      }
    }

    final results = <PreviewDefinition>[];
    final usedIds = <String, int>{};

    for (final block in blocks) {
      final header = block.header.trim();
      final clsMatch = _classRegex.firstMatch(header);
      if (clsMatch != null) {
        final name = clsMatch.group(1)!;
        final superClass = clsMatch.group(2)!;
        final isWidgetClass =
            superClass == 'StatelessWidget' || superClass == 'StatefulWidget';
        if (!isWidgetClass || name.startsWith('_')) continue;

        final hasAnnotation = block.annotations.isNotEmpty;
        final matchesConvention = name.endsWith('Preview');
        if (!hasAnnotation && !matchesConvention) continue;
        if (!_hasZeroArgConstructor(block.body, name)) continue;

        final calls = <String>{
          ..._extractCalls(block.body, selfClassName: name),
          ...?stateCallsByWidget[name],
        }.toList();

        _addEntries(
          results: results,
          usedIds: usedIds,
          symbolName: name,
          kind: PreviewKind.widgetClass,
          filePath: filePath,
          lineNumber: block.lineNumber,
          annotations: block.annotations,
          calls: calls,
        );
        continue;
      }

      final fnMatch = _funcRegex.firstMatch(header);
      if (fnMatch != null) {
        final returnType = fnMatch.group(1);
        final name = fnMatch.group(2)!;
        final params = fnMatch.group(3)!;
        if (name.startsWith('_') || name == 'main') continue;

        final hasAnnotation = block.annotations.isNotEmpty;
        final isWidgetReturn =
            returnType == 'Widget' || returnType == 'PreferredSizeWidget';
        final matchesConvention =
            isWidgetReturn &&
            (name.startsWith('preview') || name.endsWith('Preview'));
        if (!hasAnnotation && !matchesConvention) continue;
        if (hasAnnotation && returnType != null && !isWidgetReturn) continue;
        if (!_areParametersAllOptional(params)) continue;

        final calls = _extractCalls(block.body);
        _addEntries(
          results: results,
          usedIds: usedIds,
          symbolName: name,
          kind: PreviewKind.function,
          filePath: filePath,
          lineNumber: block.lineNumber,
          annotations: block.annotations,
          calls: calls,
        );
      }
    }

    return results;
  }

  /// Extracts public `StatelessWidget`/`StatefulWidget` class names defined in [source].
  List<String> locateDefinedWidgets(String source) {
    final normalized = source.replaceAll('\r\n', '\n');
    final blocks = _extractTopLevelBlocks(normalized);
    final widgets = <String>[];
    for (final block in blocks) {
      final clsMatch = _classRegex.firstMatch(block.header.trim());
      if (clsMatch == null) continue;
      final name = clsMatch.group(1)!;
      final superClass = clsMatch.group(2)!;
      if (!name.startsWith('_') &&
          (superClass == 'StatelessWidget' || superClass == 'StatefulWidget')) {
        widgets.add(name);
      }
    }
    return widgets;
  }

  void _addEntries({
    required List<PreviewDefinition> results,
    required Map<String, int> usedIds,
    required String symbolName,
    required PreviewKind kind,
    required String filePath,
    required int lineNumber,
    required List<_ParsedAnnotation> annotations,
    required List<String> calls,
  }) {
    final list = annotations.isEmpty
        ? const [_ParsedAnnotation()]
        : annotations;
    for (final ann in list) {
      final count = (usedIds[symbolName] ?? 0) + 1;
      usedIds[symbolName] = count;
      final id = count == 1 ? symbolName : '${symbolName}_$count';
      results.add(
        PreviewDefinition(
          id: id,
          symbolName: symbolName,
          displayName: ann.name ?? symbolName,
          group: ann.group ?? symbolName,
          filePath: filePath,
          lineNumber: lineNumber,
          kind: kind,
          widthDp: ann.widthDp,
          heightDp: ann.heightDp,
          device: ann.device,
          showSystemUi: ann.showSystemUi,
          calls: calls,
        ),
      );
    }
  }

  bool _hasZeroArgConstructor(String body, String className) {
    final ctorPattern = RegExp(
      '\\b$className\\s*\\(([\\s\\S]*?)\\)\\s*(?::|;|\\{|=>)',
    );
    final matches = ctorPattern.allMatches(body).toList();
    if (matches.isEmpty) return true; // Implicit default constructor.
    return matches.any((m) => _areParametersAllOptional(m.group(1)!));
  }

  bool _areParametersAllOptional(String paramsRaw) {
    final trimmed = paramsRaw.trim();
    if (trimmed.isEmpty) return true;
    // If optional named `{...}` or positional `[...]` wraps the whole parameter list:
    if ((trimmed.startsWith('{') && trimmed.endsWith('}')) ||
        (trimmed.startsWith('[') && trimmed.endsWith(']'))) {
      return !RegExp(r'\brequired\b').hasMatch(trimmed);
    }
    // Any parameter outside `{...}` or `[...]` is a required positional parameter.
    return false;
  }

  List<String> _extractCalls(String body, {String? selfClassName}) {
    final sanitized = _stripStringsAndComments(body);
    final calls = <String>[];
    final seen = <String>{};
    for (final m in _callRegex.allMatches(sanitized)) {
      final name = m.group(1)!;
      if (name == selfClassName) continue;
      if (seen.add(name)) {
        calls.add(name);
      }
    }
    return calls;
  }

  List<_TopLevelBlock> _extractTopLevelBlocks(String source) {
    final lines = source.split('\n');
    final blocks = <_TopLevelBlock>[];
    var pendingAnnotations = <_ParsedAnnotation>[];
    var i = 0;

    while (i < lines.length) {
      final rawLine = lines[i];
      final trimmed = rawLine.trim();

      if (trimmed.isEmpty) {
        i++;
        continue;
      }

      // 1. Check comment annotations: // @Preview(...) or // @preview
      final commentMatch = _annotationCommentRegex.firstMatch(trimmed);
      if (commentMatch != null) {
        pendingAnnotations.add(_parseAnnotationArgs(commentMatch.group(1)));
        i++;
        continue;
      }

      // Skip ordinary comments without clearing pending annotations.
      if (trimmed.startsWith('//')) {
        i++;
        continue;
      }
      if (trimmed.startsWith('/*')) {
        while (i < lines.length && !lines[i].contains('*/')) {
          i++;
        }
        i++;
        continue;
      }

      // 2. Check Dart metadata annotations starting with `@` (may span lines).
      if (trimmed.startsWith('@')) {
        final annBuffer = StringBuffer(trimmed);
        var parenDepth = _deltaParenDepth(trimmed);
        while (parenDepth > 0 && i + 1 < lines.length) {
          i++;
          final nextLine = lines[i].trim();
          annBuffer.write(' ');
          annBuffer.write(nextLine);
          parenDepth += _deltaParenDepth(nextLine);
        }
        final annText = annBuffer.toString().trim();
        final codeMatch = _annotationCodeRegex.firstMatch(annText);
        if (codeMatch != null) {
          pendingAnnotations.add(_parseAnnotationArgs(codeMatch.group(1)));
        }
        i++;
        continue;
      }

      // Skip directives and imports; they reset pending annotations.
      if (trimmed.startsWith('import ') ||
          trimmed.startsWith('export ') ||
          trimmed.startsWith('part ') ||
          trimmed.startsWith('library ')) {
        pendingAnnotations = [];
        while (i < lines.length && !lines[i].contains(';')) {
          i++;
        }
        i++;
        continue;
      }

      // 3. Top-level declaration (function or class).
      final declStartLine = i + 1; // 1-based
      final declBuffer = StringBuffer(rawLine);

      // Accumulate until we hit `{`, `=>`, or `;` at top paren/brace depth.
      var braceDepth = _deltaBraceDepth(rawLine);
      var hasArrow = _containsTopLevelArrow(rawLine);
      var endsSemi = braceDepth == 0 && rawLine.trimRight().endsWith(';');

      while (braceDepth == 0 && !hasArrow && !endsSemi && i + 1 < lines.length) {
        i++;
        final next = lines[i];
        declBuffer.writeln();
        declBuffer.write(next);
        braceDepth += _deltaBraceDepth(next);
        hasArrow = _containsTopLevelArrow(declBuffer.toString());
        endsSemi = braceDepth == 0 && next.trimRight().endsWith(';');
      }

      if (braceDepth > 0) {
        // Accumulate entire brace-delimited block.
        while (braceDepth > 0 && i + 1 < lines.length) {
          i++;
          final next = lines[i];
          declBuffer.writeln();
          declBuffer.write(next);
          braceDepth += _deltaBraceDepth(next);
        }
        final full = declBuffer.toString();
        final openBraceIdx = _indexOfTopLevelChar(full, '{');
        if (openBraceIdx != -1) {
          blocks.add(
            _TopLevelBlock(
              header: full.substring(0, openBraceIdx),
              body: full.substring(openBraceIdx),
              lineNumber: declStartLine,
              annotations: pendingAnnotations,
            ),
          );
        }
      } else if (hasArrow) {
        // Accumulate arrow expression until `;` at paren/brace depth 0.
        var pDepth = _deltaParenDepth(declBuffer.toString());
        var bDepth = _deltaBraceDepth(declBuffer.toString());
        var text = declBuffer.toString();
        while ((pDepth > 0 || bDepth > 0 || !text.trimRight().endsWith(';')) &&
            i + 1 < lines.length) {
          i++;
          final next = lines[i];
          declBuffer.writeln();
          declBuffer.write(next);
          pDepth += _deltaParenDepth(next);
          bDepth += _deltaBraceDepth(next);
          text = declBuffer.toString();
        }
        final arrowIdx = _indexOfTopLevelArrow(text);
        if (arrowIdx != -1) {
          blocks.add(
            _TopLevelBlock(
              header: text.substring(0, arrowIdx),
              body: text.substring(arrowIdx + 2),
              lineNumber: declStartLine,
              annotations: pendingAnnotations,
            ),
          );
        }
      } else {
        // Top-level variable / typedef ending with `;`.
        while (!declBuffer.toString().trimRight().endsWith(';') &&
            i + 1 < lines.length) {
          i++;
          declBuffer.writeln();
          declBuffer.write(lines[i]);
        }
      }

      pendingAnnotations = [];
      i++;
    }

    return blocks;
  }

  _ParsedAnnotation _parseAnnotationArgs(String? rawArgs) {
    if (rawArgs == null || rawArgs.trim().isEmpty) {
      return const _ParsedAnnotation();
    }

    String? stringArg(String key) {
      final m = RegExp(
        '\\b$key\\s*:\\s*(?:\'([^\']*)\'|"([^"]*)")',
      ).firstMatch(rawArgs);
      return m?.group(1) ?? m?.group(2);
    }

    double? doubleArg(String key) {
      final m = RegExp('\\b$key\\s*:\\s*([0-9]+(?:\\.[0-9]+)?)').firstMatch(rawArgs);
      return m != null ? double.tryParse(m.group(1)!) : null;
    }

    bool boolArg(String key) {
      final m = RegExp('\\b$key\\s*:\\s*(true|false)').firstMatch(rawArgs);
      return m?.group(1) == 'true';
    }

    return _ParsedAnnotation(
      name: stringArg('name'),
      group: stringArg('group'),
      widthDp: doubleArg('widthDp'),
      heightDp: doubleArg('heightDp'),
      device: stringArg('device'),
      showSystemUi: boolArg('showSystemUi'),
    );
  }

  int _deltaParenDepth(String s) => _deltaCharDepth(s, '(', ')');
  int _deltaBraceDepth(String s) => _deltaCharDepth(s, '{', '}');

  int _deltaCharDepth(String s, String open, String close) {
    final cleaned = _stripStringsAndComments(s);
    var depth = 0;
    for (var i = 0; i < cleaned.length; i++) {
      final ch = cleaned[i];
      if (ch == open) depth++;
      if (ch == close) depth--;
    }
    return depth;
  }

  bool _containsTopLevelArrow(String s) => _indexOfTopLevelArrow(s) != -1;

  int _indexOfTopLevelChar(String s, String target) {
    var paren = 0;
    var bracket = 0;
    var inSingle = false;
    var inDouble = false;
    for (var i = 0; i < s.length; i++) {
      final ch = s[i];
      if (inSingle) {
        if (ch == '\\') {
          i++;
        } else if (ch == '\'') {
          inSingle = false;
        }
        continue;
      }
      if (inDouble) {
        if (ch == '\\') {
          i++;
        } else if (ch == '"') {
          inDouble = false;
        }
        continue;
      }
      if (ch == '\'') {
        inSingle = true;
      } else if (ch == '"') {
        inDouble = true;
      } else if (ch == '(') {
        paren++;
      } else if (ch == ')') {
        paren--;
      } else if (ch == '[') {
        bracket++;
      } else if (ch == ']') {
        bracket--;
      } else if (ch == target && paren == 0 && bracket == 0) {
        return i;
      }
    }
    return -1;
  }

  int _indexOfTopLevelArrow(String s) {
    var paren = 0;
    var brace = 0;
    var inSingle = false;
    var inDouble = false;
    for (var i = 0; i < s.length - 1; i++) {
      final ch = s[i];
      if (inSingle) {
        if (ch == '\\') {
          i++;
        } else if (ch == '\'') {
          inSingle = false;
        }
        continue;
      }
      if (inDouble) {
        if (ch == '\\') {
          i++;
        } else if (ch == '"') {
          inDouble = false;
        }
        continue;
      }
      if (ch == '\'') {
        inSingle = true;
      } else if (ch == '"') {
        inDouble = true;
      } else if (ch == '(') {
        paren++;
      } else if (ch == ')') {
        paren--;
      } else if (ch == '{') {
        brace++;
      } else if (ch == '}') {
        brace--;
      } else if (ch == '=' && s[i + 1] == '>' && paren == 0 && brace == 0) {
        return i;
      }
    }
    return -1;
  }

  String _stripStringsAndComments(String s) {
    final out = StringBuffer();
    var i = 0;
    while (i < s.length) {
      final ch = s[i];
      if (ch == '/' && i + 1 < s.length && s[i + 1] == '/') {
        while (i < s.length && s[i] != '\n') {
          i++;
        }
        continue;
      }
      if (ch == '/' && i + 1 < s.length && s[i + 1] == '*') {
        i += 2;
        while (i + 1 < s.length && !(s[i] == '*' && s[i + 1] == '/')) {
          i++;
        }
        i += 2;
        continue;
      }
      if (ch == '\'' || ch == '"') {
        final quote = ch;
        final isTriple =
            i + 2 < s.length && s[i + 1] == quote && s[i + 2] == quote;
        i += isTriple ? 3 : 1;
        out.write(' ');
        while (i < s.length) {
          if (s[i] == '\\') {
            i += 2;
            continue;
          }
          if (isTriple) {
            if (i + 2 < s.length &&
                s[i] == quote &&
                s[i + 1] == quote &&
                s[i + 2] == quote) {
              i += 3;
              break;
            }
          } else if (s[i] == quote) {
            i++;
            break;
          }
          i++;
        }
        continue;
      }
      out.write(ch);
      i++;
    }
    return out.toString();
  }
}
