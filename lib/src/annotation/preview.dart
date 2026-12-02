/// Annotation marking a top-level `Widget` function or a zero-argument
/// `StatelessWidget`/`StatefulWidget` class as a headless preview.
///
/// Can also be written as a zero-config comment `// @Preview(...)` so target
/// Flutter projects do not even need to add `prevue_flutter` to `pubspec.yaml`.
class Preview {
  const Preview({
    this.name,
    this.group,
    this.widthDp,
    this.heightDp,
    this.device,
    this.showSystemUi = false,
  });

  /// Display name of this preview card. Defaults to the symbol name.
  final String? name;

  /// Group heading on the board. Defaults to the symbol name.
  final String? group;

  /// Logical width in dp. When null, falls back to device width or default 390.
  final double? widthDp;

  /// Logical height in dp. When null, falls back to device height or default 844.
  final double? heightDp;

  /// Device ID from `plugin/devices/*.json` (for example `ip18pro`, `pixel9`).
  final String? device;

  /// Whether to account for device system UI bars / safe area insets.
  final bool showSystemUi;
}

/// Shorthand annotation `@preview` equivalent to `@Preview()`.
const Preview preview = Preview();
