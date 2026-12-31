# Contributing to CursorAI

Thanks for your interest in contributing to CursorAI!

## Prerequisites

- macOS 15.0 or later
- Swift 6.0+ (Xcode 16+ or Xcode Command Line Tools)
- At least one supported local AI CLI (`claude`, `ccx`, `codex`, or `gemini`) for manual end-to-end testing

## Project Structure

```text
Sources/CursorAI/
├── App/       # App lifecycle, menu bar, UserDefaults settings, snapshot harness
├── Core/      # Floating panels, region selection overlay, coordinator, frame throttle
├── Models/    # Domain models, provider/model metadata, quick-action presets
├── Services/  # CLI discovery, streaming runner, chat store, event tap, capture, permissions
└── Views/     # SwiftUI views (pill, mini chat, markdown renderer, settings, theme)
```

## Design Rules

Before changing any UI, read [DESIGN.md](DESIGN.md) and review the interactive reference in `docs/ui-preview/index.html`:

- Use semantic system colors from `Theme.swift` (no fixed RGB in `Views/`).
- Respect Light Mode, Dark Mode, user accent color, Increase Contrast, and Reduce Motion.
- Every icon-only button must include `.help` and `.accessibilityLabel`.
- Keep copy short, direct, and in English.

## Running Checks

Always verify both compilation (with strict concurrency warnings) and the built-in self-check & snapshot suite before opening a PR:

```bash
swift build -c debug -Xswiftc -warn-concurrency
.build/debug/CursorAI --snapshots /tmp/cursorai-snapshots
```

Inspect the rendered Light and Dark PNGs in `/tmp/cursorai-snapshots` whenever you modify views or typography.

## Submitting Changes

1. Fork the repository and create a focused feature or bug-fix branch.
2. Keep pull requests small and well-scoped.
3. Run the build and snapshot checks above and confirm all checks pass with zero warnings.
4. Open a pull request describing what changed and why.
