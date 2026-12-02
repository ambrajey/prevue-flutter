# Architecture: `prevue-flutter` vs `kakao/prevue`

`prevue-flutter` preserves the exact browser viewer (`plugin/viewer/`), device specs (`plugin/devices/`), and HTTP/SSE protocol from **[kakao/prevue](https://github.com/kakao/prevue)** while replacing the Kotlin/JVM/Gradle/Layoutlib backend with native Dart & Flutter Engine primitives.

---

## 1. Layer Mapping

| Layer | `kakao/prevue` (Jetpack Compose) | `prevue-flutter` (Flutter / Dart) |
|---|---|---|
| **Project Discovery** | Gradle dump (`ClasspathSpec`) + Kotlin PSI/regex (`PreviewLocator`) | `pubspec.yaml` + `.dart_tool/package_config.json` + `PreviewLocator` (`@Preview`, `// @Preview`, `*Preview`) |
| **Incremental Compiler** | Resident `kotlin-compiler-embeddable` + Compose compiler plugin (`HotCompiler.kt`) | Resident `frontend_server_aot.dart.snapshot` with `--incremental --track-widget-creation` (`ResidentCompiler`) |
| **Literal Fast-Path** | `LiveLiteralTables.kt` bytecode table patching | Native Dart VM Hot Reload (`reloadSources` with `.dill.incremental` + `performReassemble()`) |
| **Headless Renderer** | `layoutlib` + `compose-preview-renderer` on JVM 21 (`-Djava.awt.headless=true`) | `flutter_tester` (`--enable-software-rendering --skia-deterministic-rendering --run-forever`) + `RenderRepaintBoundary.toImage()` |
| **Source Location Tree** | `sourceInformation=true` + `ComposeViewAdapter.slotTableRecord` (`ToolingTree.kt`) | `--track-widget-creation` + `InspectorSerializationDelegate` + `RenderBox.localToGlobal` (`composeViewInfo` JSON) |
| **Device Insets & Chrome** | `DeviceTable` + `LocalDensity` / `WindowInsets` (`DeviceChromePainter.kt`) | `DeviceSpecs` (`plugin/devices/*.json`) -> `MediaQueryData(size, devicePixelRatio, padding, viewPadding, displayFeatures)` |
| **Browser UI & Agent CLI** | React/Vite `plugin/viewer/` + `prevue` CLI | Identical `plugin/viewer/` + `fprevue` CLI over `DaemonServer` HTTP/SSE |

---

## 2. Data & Render Flow

```mermaid
flowchart LR
    Edit["Developer / AI Agent saves *.dart"] --> Watch["File Watcher / fprevue wait"]
    Watch --> FC["Resident frontend_server\n(--incremental --track-widget-creation)"]
    FC -->|"output.dill.incremental (~50-150ms)"| VMS["Dart VM Service\nreloadSources()"]
    VMS --> FT["Headless flutter_tester\nBootstrap Harness"]
    FT -->|"performReassemble() + pump frame"| PNG["RenderRepaintBoundary.toImage()\n-> *-0.png"]
    FT -->|"InspectorSerializationDelegate\n+ RenderBox bounds"| TREE["*-0.viewinfo.json\n(composeViewInfo)"]
    PNG --> HTTP["DaemonServer\nHTTP + SSE /events"]
    TREE --> HTTP
    HTTP --> Browser["Browser Viewer\n(plugin/viewer)"]
    HTTP --> CLI["fprevue CLI\n(JSON stdout for AI Agent)"]
```

---

## 3. Bootstrap Harness Protocol (Zero-Config Target Projects)

To avoid modifying `pubspec.yaml` or adding boilerplate files to the user's Flutter repository:

1. `BootstrapGenerator` generates a synthetic `main_preview.dart` inside `~/.fprevue/workspaces/<repo-hash>/`.
2. `main_preview.dart` imports the user's target Dart file via `file:///...` URI and registers factories for each discovered preview.
3. `ResidentCompiler` compiles `main_preview.dart` using `--packages <target_repo>/.dart_tool/package_config.json`, so all of the project's dependencies (`flutter`, `provider`, `flutter_bloc`, theme packages, local assets) resolve natively.
4. `flutter_tester` runs the compiled `.dill` with `--vm-service-port=0 --disable-service-auth-codes --run-forever`, and **without** `--use-test-fonts` so CoreText/system fonts render naturally instead of `Ahem` blocks.
5. Inside `flutter_tester`, the harness opens a loopback HTTP command port (`PREVUE_HARNESS_PORT:<port>`) handling:
   - `POST /render` — mounts a preview inside `MediaQuery` + `Directionality` + `RepaintBoundary`, pumps frames via `WidgetsBinding.instance.handleBeginFrame` / `handleDrawFrame`, exports PNG + `.viewinfo.json`.
   - `POST /touch` — locates a widget by `<file>:<line>[#N]` or `(x, y)`, dispatches `PointerDownEvent` / `PointerUpEvent`, settles frames, re-exports PNG + tree.
   - `POST /scroll` — finds `ScrollableState` (by `--at` or tree search), drives scroll delta or `--until` target lookup, re-exports PNG + tree.
   - `POST /type` — injects text into the active `EditableTextState`, settles frames, re-exports PNG + tree.
   - `POST /reassemble` — triggers `WidgetsBinding.instance.performReassemble()` after a VM Service `reloadSources` call.

---

## 4. Contract Compatibility with `plugin/viewer`

`DaemonServer` implements the exact HTTP & SSE contract expected by `plugin/viewer`:
- `GET /events` — Server-Sent Events stream pushing `{"type":"state","state":ViewerState}` and `{"type":"ui","event":UiEvent}`.
- `GET /viewer/state`, `GET /app.json`, `GET /project-files.json`, `GET /preview-files.json`, `GET /gallery/card`.
- `POST /viewer/point` — maps browser click (`fileName`, `line`, `bounds`) to `@/abs/path/file.dart#Lline`, updates `selection` for `fprevue selection`.
- `POST /viewer/focus`, `POST /viewer/exit`, `POST /viewer/resize`, `POST /viewer/touch`, `POST /viewer/wheel`, `POST /viewer/tab`, `POST /viewer/close`.
- `GET /*-0.png`, `GET /*-0.viewinfo.json`, and static assets from `plugin/viewer/`.
