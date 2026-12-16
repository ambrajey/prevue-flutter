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
- Exit code `0` means that every card is `ok`. Share the `viewer` URL as a clickable link.
- Only open/read the rendered `image` PNG files when inspecting layout, fixing UI, or matching a design mockup.
- Read `warnings` and `settled` of each card before you trust a picture. See "Read the result".
- To list previews without knowing the file path: `fprevue previews --of <WidgetName>`.

### 3. Edit & Hot-Reload Loop
After you save one or more files, pass all of them:
```sh
fprevue wait <saved-file> [<saved-file>...]
```
- The result includes every saved file. It comes at once if the watcher has already rendered them.
- `unchanged: true` means that the files did not change since the last render. Check that your edit reached the disk.
- Always pass the files. `fprevue wait` without a file blocks until someone else saves.
- Pass an asset or a file outside `lib/` in the same way.
- Read the updated PNG path from `image` and compare against the user's mockup/requirements before reporting done.

### Read the result
`ok` covers only errors. Do not report a UI as done until you have read these fields of each card:

| Field | What to do |
|---|---|
| `failure: COMPILE` | Fix the Dart error in `message` and save again. |
| `failure: EXCEPTION` | Fix the error. If `image` is present, it shows the broken state. |
| `failure: ASSET` | Check the asset path and the `flutter: assets:` list. |
| `failure: PLATFORM_CHANNEL` | Tell the user that the preview needs a fake for a native plugin. |
| `failure: TIMEOUT` or `ENGINE_CRASH` | Look for an endless loop in the preview and read `fprevue log`. The next render starts a new engine. |
| `failure: AMBIGUOUS` | Pass the path of one of the files in `message`. |
| `warnings: OVERFLOW` | The layout overflows at this size. Fix it, or tell the user. |
| `warnings: PLATFORM_CHANNEL` or `NETWORK` | The picture can miss the data that the plugin or the network gives. |
| `settled: false` | The picture is one moment of an animation or of unfinished work. Do not compare it pixel by pixel. |
| `stale: true` | The picture is older than the code. Run `fprevue show` for its file. |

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
- A gesture returns the same fields as a render. `ok: false` means that a handler threw or that the screen shows an error.
- If `ok` is `false` without a `failure`, the gesture found no target. Read `error`, then `fprevue board` for the current tree.
- `remounted: true` means that the preview started again from its initial state before this gesture.
- Exit focus mode when finished: `fprevue focus <index> --off`

## Don'ts
- Do not modify the target project's `pubspec.yaml` or add preview runner boilerplate.
- Do not run `flutter run` or boot a simulator for UI checks when `fprevue` can render headlessly.
- Use `fprevue log` and `fprevue paths` when diagnosing daemon issues, and `fprevue stop` to shut down the background server.
