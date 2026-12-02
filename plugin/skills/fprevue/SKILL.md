---
name: fprevue
description: Renders Flutter widget previews headlessly in the browser via flutter_tester and frontend_server, lets AI agents iterate on UI visually without simulators, and reads what a user points at on screen as a Dart file and line. Use when modifying Flutter UI, matching a screenshot/mockup, checking layout across devices/insets, or when the user points at something on screen ("this", "here").
---

# Prevue for Flutter (`fprevue`)

Headless Flutter previews without a simulator or `flutter run`, inspired by [kakao/prevue](https://github.com/kakao/prevue).
The human and the agent see the exact same deterministic PNG renders, widget tree (`file:line` + bounds), and browser viewer.

## Workflow

### 1. Check readiness
```sh
fprevue doctor <path-inside-flutter-project>
```
If `.dart_tool/package_config.json` is missing, run `flutter pub get` in the target project first.

### 2. Show a file's previews
```sh
fprevue show <absolute-path-to-file.dart>
```
- Exit code `0` means all previews rendered. Share the `viewer` URL as a clickable link.
- Only open/read the rendered `image` PNG files when inspecting layout, fixing UI, or matching a design mockup.
- To list previews without knowing the file path: `fprevue previews --of <WidgetName>`.

### 3. Edit & Hot-Reload Loop
After saving edits to any `.dart` file in the project:
```sh
fprevue wait <saved-file.dart>
```
`frontend_server` incrementally compiles the changed Dart library and reloads the resident `flutter_tester` VM isolate in milliseconds.
- If `failure` is `COMPILE`, fix the Dart error and save again.
- If `failure` is `PLATFORM_CHANNEL`, report that the preview relies on an unmocked native plugin channel.
- Read the updated PNG path from `image` and compare against the user's mockup/requirements before reporting done.

### 4. Point-at-it (`selection`)
When the user says "this", "here", or asks to adjust an element they clicked in the browser:
```sh
fprevue selection
```
- Returns `@/abs/path/file.dart#Lline`, widget name, bounds, and widget chain.
- If exit code is `1` (empty selection), ask the user to click the element in the browser preview first.

### 5. Interactive Testing & Device Sizes
Focus a card by 0-based index:
```sh
fprevue focus <index> --on --device ip18pro
fprevue focus <index> --on --size 320x640
```
Interact using code lines or text instead of guessing coordinates:
- Tap by line: `fprevue touch --at file.dart:42` (exit code `2` returns `matches` with `#N` indices if multiple items exist on that line)
- Scroll until text or line appears: `fprevue scroll --until "Drink Item 22"`
- Type into focused `TextField`: `fprevue type "Less ice"`
- Exit focus mode when finished: `fprevue focus <index> --off`

## Don'ts
- Do not modify the target project's `pubspec.yaml` or add preview runner boilerplate.
- Do not run `flutter run` or boot a simulator for UI checks when `fprevue` can render headlessly.
- Use `fprevue log` and `fprevue paths` when diagnosing daemon issues, and `fprevue stop` to shut down the background server.
