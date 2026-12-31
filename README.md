# CursorAI

Native macOS menu-bar utility (SwiftUI + AppKit) that lets you highlight text or right-click drag a screen region anywhere on macOS to ask your **local AI CLIs** (`claude` / `ccx`, `codex`, `gemini`) without leaving the current app.

## Features

1. **Highlight Text → Floating Action Pill → Mini Chat**
   - Drag-select (or double/triple-click) text in any macOS app.
   - A compact floating pill appears near your cursor with **Ask AI**, **Translate**, **Explain**, **Summarize**.
   - Click an action to open Mini Chat with the selected text attached as context.
   - Reads via macOS Accessibility API first (zero clipboard side-effects), with an optional non-destructive `⌘C` snapshot/restore fallback for Electron and web apps.

2. **Smart Right-Click Drag → Region Screenshot → Mini Chat**
   - Normal right-clicks pass through untouched so native macOS context menus keep working.
   - Right-click + drag beyond the threshold draws a crisp selection overlay with a live `W × H` badge.
   - Release to choose **Ask AI** (captures via ScreenCaptureKit and attaches directly to Mini Chat), **Copy**, or **Save** (`~/Desktop`).
   - Supports an optional modifier key (`None`, `⌥`, `⌘`, `⇧`, `⌃`), adjustable drag threshold, and a per-app ignore list.

3. **Works with Your Local AI CLIs**
   - **Claude (`claude` or `ccx`)**: works directly with Claude Code CLI (`claude`), or auto-discovers multi-account `ccx` profiles with live 5-hour / 7-day quota bars, 1-click profile switching, and token refresh.
   - **OpenAI Codex (`codex`)**: auto-discovers accessible models from `~/.codex/models_cache.json` with native image support (`codex exec -i`).
   - **Gemini (`gemini`)**: detects Gemini CLI auth status and supports multimodal image queries.
   - Switch models or Claude accounts mid-conversation without losing chat context.

## Requirements

- **macOS 15.0+** (Sequoia or later)
- **Swift 6.0+** (Xcode 16+ or Xcode Command Line Tools)
- At least one supported CLI installed and signed in:
  - [`claude`](https://docs.anthropic.com/en/docs/claude-code) (or optional `ccx` multi-account wrapper)
  - [`codex`](https://github.com/openai/codex)
  - [`gemini`](https://github.com/google-gemini/gemini-cli)

## Build & Run

1. **(Recommended, once per Mac)** Create a local self-signed code-signing certificate so macOS preserves your Accessibility and Screen Recording permissions across rebuilds:
   ```bash
   ./scripts/create-signing-cert.sh
   ```
2. Build, package, and launch `dist/CursorAI.app`:
   ```bash
   ./scripts/run.sh
   ```

To package a distributable DMG:
```bash
./scripts/build-app.sh release --dmg
```

## Permissions & Privacy

- **100% local**: CursorAI has no backend, no analytics, and no telemetry. It invokes the AI CLIs already authenticated on your Mac.
- **Permissions required on first launch**:
  1. **System Settings → Privacy & Security → Accessibility** — to detect text selections, global shortcuts, and right-click drags.
  2. **System Settings → Privacy & Security → Screen Recording** — to capture screen regions via ScreenCaptureKit.
- If you did not run `./scripts/create-signing-cert.sh`, the app is ad-hoc signed and macOS may require removing and re-adding CursorAI in both lists after a rebuild.

## Global Shortcuts

- `⌥ Space` — Show or hide Mini Chat
- `⌥ ⇧ S` — Interactive region screenshot
- `Esc` — Dismiss floating pill / cancel screenshot / close unpinned chat

## Development & UI Verification

Run the strict concurrency build and built-in self-checks + Light/Dark PNG snapshots (Debug builds only):

```bash
swift build -c debug -Xswiftc -warn-concurrency
.build/debug/CursorAI --snapshots /tmp/cursorai-snapshots
```

Design guidelines live in [DESIGN.md](DESIGN.md), and an interactive HTML reference is available in `docs/ui-preview/index.html`. See [CONTRIBUTING.md](CONTRIBUTING.md) for contribution guidelines.

## License

MIT — see [LICENSE](LICENSE).
