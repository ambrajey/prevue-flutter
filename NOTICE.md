# OSS Notice | Prevue for Flutter (`prevue-flutter`)

This project (`prevue-flutter`) is licensed under the Apache License, Version 2.0.

## Upstream Attribution & Inspiration

**Prevue (Original Jetpack Compose Edition)**
- Repository: https://github.com/kakao/prevue
- Copyright © 2026 Kakao Corp. All rights reserved.
- License: Apache License, Version 2.0

The following components in `prevue-flutter` are derived from or reused directly from `kakao/prevue`:
1. `plugin/viewer/` — The browser viewer application (HTML/CSS/JS bundles, localization strings, and UI components).
2. `plugin/devices/` — Real device screen dimensions, foldable geometries, and inset measurements (sourced from windowinsets.info and safearea.info).
3. The HTTP + Server-Sent Events (SSE) viewer state protocol, CLI subcommand model (`show`, `wait`, `selection`, `focus`, `touch`, `scroll`, `type`), and deterministic "Point at it" workflow.

All architectural changes replacing the JVM / Gradle / Layoutlib / Kotlin Compiler daemon with a Dart / `frontend_server` / `flutter_tester` / `WidgetInspectorService` runtime are original contributions in `prevue-flutter`.

---

## Third-Party Software Notices

**Flutter & Dart SDK**
- https://flutter.dev
- Copyright 2014 The Flutter Authors. All rights reserved.
- BSD 3-Clause License

**React · React DOM · Scheduler** (bundled inside `plugin/viewer/js/`)
- https://github.com/facebook/react
- Copyright (c) Meta Platforms, Inc. and affiliates.
- MIT License
