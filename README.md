# Prevue for Flutter (`fprevue`)

**Headless Flutter Widget Previews in your browser — built for humans and AI coding agents.**

Save a Dart file, and your Flutter previews redraw headlessly in milliseconds without an emulator, simulator, or `flutter run`. Your AI agent sees the exact same deterministic PNGs, widget tree, and `file:line` selection that you click in the browser.

---

## Inspiration & Open-Source Attribution

This project is directly **inspired by [kakao/prevue](https://github.com/kakao/prevue)** (Copyright © 2026 Kakao Corp., Apache License 2.0) — the groundbreaking headless Jetpack Compose preview tool.

### Why an Ecosystem Port (Separate Repository) Instead of a GitHub Fork?

In open-source practice, a **GitHub fork** is ideal when extending or modifying the same codebase (for example, adding a feature to `kakao/prevue`'s Kotlin/Gradle/Layoutlib daemon). However, **Prevue for Flutter** is a **cross-ecosystem port**:
- The upstream `kakao/prevue` daemon is built in Kotlin on JVM 21+, wrapping `kotlin-compiler-embeddable`, Gradle, and Android's `layoutlib` + `compose-preview-renderer`.
- `prevue-flutter` replaces the entire backend toolchain with a native Dart daemon wrapping Dart's resident `frontend_server` (`--track-widget-creation --incremental`), Flutter's headless engine binary (`flutter_tester`), and `WidgetInspectorService` / `RenderRepaintBoundary`.
- At the same time, we **reuse** `kakao/prevue`'s Apache-2.0 browser viewer (`plugin/viewer/`), real-device inset specifications (`plugin/devices/`), and HTTP/SSE/CLI interaction protocol!

Following Apache License 2.0 best practices:
1. The original `LICENSE` (Apache-2.0) and a clear `NOTICE.md` attributing Kakao Corp. (`kakao/prevue`) are preserved at the repository root.
2. The `README.md` and `ARCHITECTURE.md` explicitly credit `kakao/prevue` as the origin of the viewer, device dataset, and human+agent visual feedback loop.
3. Unmodified/reused upstream assets (`plugin/viewer/` and `plugin/devices/`) remain clearly separated from the new Flutter/Dart runtime (`lib/src/`).

---

## Why Not Flutter's Built-in Tools?

Flutter's existing preview/tooling options have major friction for rapid UI iteration and AI-agent workflows:
- **DevTools Widget Inspector** requires booting a full simulator/desktop app, navigating manually to the target screen, and offers no multi-preview board or headless agent feedback loop.
- **Widgetbook / Golden tests** require modifying `pubspec.yaml`, writing boilerplate app wrappers, or waiting for test suites without an interactive browser board + point-to-code inspector.

**Prevue for Flutter (`fprevue`)** brings the `kakao/prevue` workflow natively to Flutter:
- **Zero-config target projects**: Uses the project's existing `.dart_tool/package_config.json` without editing `pubspec.yaml` or adding files to the target repository.
- **Sub-second Hot Reload**: Keeps `frontend_server` (`--incremental --track-widget-creation`) and `flutter_tester` resident in memory. On save, an incremental `.dill` reload + `performReassemble()` draws the board again. A measured save-to-picture time is 0.4 s for a board of four small cards and 1.4 s for a full application screen.
- **An honest result**: Each card tells whether the preview failed, what it warned about, and whether the picture is settled. See [Render result](#render-result).
- **Project assets and fonts**: Images, SVG files, data files and fonts from the `pubspec.yaml` of the project and of its packages load without a `flutter build bundle`.
- **Point at it (`file:line` selection)**: Uses `--track-widget-creation` (`_HasCreationLocation` / `InspectorSerializationDelegate`) + `RenderBox` bounds to map any clicked pixel in the browser directly to `@/abs/path/widget.dart#L42`.
- **18 Real Devices & Insets**: Wraps previews in accurate `MediaQueryData` (`padding`, `viewPadding`, `displayFeatures` for foldables) using the measured profiles in `plugin/devices/`.
- **Interactive Mode for Agents & Humans**: Tap by code line (`fprevue touch --at file.dart:42`), scroll (`fprevue scroll`), and type (`fprevue type "hello"`) deterministically inside `flutter_tester`.

---

## Discovery: How Previews Are Found

`fprevue` discovers previews in any `.dart` file using three zero-friction conventions:
1. **`@Preview(...)` annotation** (imported from `package:prevue_flutter/prevue_flutter.dart`, or as a comment `// @Preview(...)` with zero package imports!):
   ```dart
   // @Preview(name: 'Header', widthDp: 360, heightDp: 220)
   Widget pearlHeaderPreview() => const PearlHeader();
   ```
2. **Top-level `preview*` / `*Preview` functions** returning `Widget`:
   ```dart
   Widget drinkCardPreview() => const DrinkCard(name: 'Matcha Latte', price: r'$5.50');
   ```
3. **Zero-argument `StatelessWidget` / `StatefulWidget` classes** named `*Preview` or annotated with `@Preview(...)`:
   ```dart
   class InteractiveCounterPreview extends StatefulWidget { ... }
   ```

---

## CLI Commands (`fprevue`)

| Command | Description |
|---|---|
| `fprevue doctor [path]` | Check Flutter SDK artifacts (`flutter_tester`, `frontend_server`, `icudtl.dat`) and project `.dart_tool/package_config.json`. |
| `fprevue show <file.dart> [--no-open]` | Start/reuse daemon, compile and render all previews in `<file.dart>`, and print the browser viewer URL + JSON result. |
| `fprevue wait <saved-file>...` | Return the result that includes the saved files. Renders them first if the file watcher has not. Pass an asset or a file outside `lib/` here too. |
| `fprevue wait [--timeout <ms>]` | Return the last watcher result that nobody has read, or block until the next save in `lib/`. |
| `fprevue status` | Show current daemon status, active tab, board cards, and focus state. |
| `fprevue board` | Print the active board cards JSON. |
| `fprevue card <index> [--force]` | Render or force-redraw a single card on the active board. |
| `fprevue reload <file.dart>...` | Manually trigger incremental `frontend_server` compile + VM reload. |
| `fprevue previews [--of <Widget>] [<file.dart>]` | List discovered previews in a file or find previews calling a given widget. |
| `fprevue selection` | Read the currently pointed widget in the browser (`@path#Lline`, bounds, widget chain). |
| `fprevue focus <index> --on\|--off [--size WxH \| --device id]` | Enter or exit interactive focus mode for card `<index>`. |
| `fprevue touch (--at file:line \| x y)` | Dispatch a tap at a source line or pixel coordinates and return the settled render. |
| `fprevue scroll [screens] [--horizontal] [--until text\|file:line]` | Scroll a scrollable widget (or step up to 10 screens until target appears) and return `found`, `appeared`, `disappeared`, `passed`. |
| `fprevue type "<text>"` | Type text into the focused `EditableText` / `TextField` widget. |
| `fprevue log [--lines N]` | Print the tail of the background daemon log for this repository. |
| `fprevue paths` | Print daemon, artifact, workspace, and Flutter SDK paths. |
| `fprevue open` | Re-open the viewer URL in your browser. |
| `fprevue stop [--all]` | Stop the running daemon for the current repository (or all repositories). |

---

## Render Result

`show`, `wait`, `reload`, `card`, `touch`, `scroll` and `type` print one JSON object. Every card in it has these fields:

| Field | Meaning |
|---|---|
| `ok` | `true` if the picture shows the current code and the preview reported no error. |
| `failure`, `message` | Why `ok` is `false`. The kinds are below. |
| `warnings` | Problems that leave the picture usable: `[{kind, message}]`. |
| `settled` | `false` if the picture was taken during an endless animation or before the asynchronous work ended. |
| `stale` | `true` if the code changed after this picture. |
| `image`, `tree` | The PNG and the widget tree. A failed card can have them too: the picture shows the failure. |

The top-level `ok` is `true` only if every card is `ok`. The exit code is then `0`. A warning does not change the exit code.

| `failure` | Cause |
|---|---|
| `COMPILE` | The Dart code does not compile. |
| `EXCEPTION` | The preview, its layout or a gesture handler threw. |
| `ASSET` | An asset is missing or the `pubspec.yaml` does not declare it. |
| `PLATFORM_CHANNEL` | A `build` method needs a plugin that has no implementation here. |
| `TIMEOUT` | The preview blocked the engine, or `wait` saw no save. |
| `ENGINE_CRASH` | The engine stopped. The next render starts a new one. |
| `NOT_FOUND`, `AMBIGUOUS` | No file, or more than one file, matches the target. |

| Warning | Cause |
|---|---|
| `OVERFLOW` | A `RenderFlex` overflowed. |
| `PLATFORM_CHANNEL` | Asynchronous code called a plugin that has no implementation here. |
| `NETWORK` | A network image did not load. |

### Limits

- `settled` covers timers up to one second, platform messages, assets, images and `await` steps. It does not cover a slow network request: the picture then shows the loading state.
- The engine is a desktop `flutter_tester`. It has no plugins, shaders from `pubspec.yaml` or asset transformers.
- The watcher covers `lib/`. Use `wait <saved-file>` for other files.

---

## AI Agent Skill

An agent skill instruction file is included at [`plugin/skills/fprevue/SKILL.md`](plugin/skills/fprevue/SKILL.md) so AI assistants (Claude Code, Codex, Antigravity) can autonomously run `doctor` → `show` → `wait` → `selection` → `touch`/`scroll`/`type` loops.

---

## Running Tests (TDD)

```sh
dart pub get
dart test
```

The integration tests start a real `flutter_tester`, so they need a Flutter SDK. The first run resolves the packages of `fixtures/pearl_flutter`.

See [ARCHITECTURE.md](ARCHITECTURE.md) for a deep dive into how `prevue-flutter` maps every layer of `kakao/prevue` onto Flutter's engine internals.

---

## Quick Start

1. **Get the packages and add `fprevue` to your `PATH`:**

   ```sh
   dart pub get
   export PATH="$PWD/bin:$PATH"
   ```

   `dart pub global activate` does not work yet: the viewer and the device list do not load.
   After an update of this repository, run `fprevue stop --all`. A running daemon keeps the old code.

2. **Verify your Flutter SDK toolchain:**

   ```sh
   fprevue doctor
   ```

3. **Run the included sample Flutter project:**

   ```sh
   cd fixtures/pearl_flutter
   flutter pub get
   fprevue show lib/pearl_previews.dart
   ```
