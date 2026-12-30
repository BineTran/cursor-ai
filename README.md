# CursorAI

Native macOS menu-bar utility (SwiftUI + AppKit) that lets you highlight text or right-click drag a screen region anywhere on macOS to chat directly with your **local AI subscriptions** (`ccx` Claude, `codex` ChatGPT, `gemini` CLI).

## Features

1. **Highlight Text → Floating Action Pill → Mini Chat**
   - Drag-select (or double/triple-click) text in any macOS app.
   - A compact pill appears near your cursor with **Hỏi AI**, **Dịch**, **Giải thích**, **Tóm tắt**.
   - Click to open the floating Mini Chat with the selected text attached as context.
   - Uses macOS Accessibility API first (zero clipboard pollution) with automatic non-destructive `⌘C` snapshot/restore fallback for Electron/web apps.

2. **Smart Right-Click Drag → Region Screenshot → Mini Chat**
   - Quick right-click still opens the normal macOS context menu untouched.
   - Right-click + drag beyond the threshold draws a crisp selection overlay (`W × H` live badge).
   - Release to choose **Hỏi AI** (captures via ScreenCaptureKit and attaches directly to Mini Chat), **Copy**, or **Lưu ảnh** (`~/Desktop`).
   - Supports optional modifier key (`None`, `⌥`, `⌘`, `⇧`, `⌃`) and per-app ignore list, picked from your installed apps.

3. **Local AI Subscriptions (`ccx`, `codex`, `gemini`)**
   - Auto-discovers all `ccx` Claude profiles (`main`, `work`, etc.) with live 5-hour / 7-day usage bars and 1-click profile switching & token refresh.
   - Auto-discovers accessible OpenAI Codex models from `~/.codex/models_cache.json` (native image support via `codex exec -i`).
   - Detects Gemini CLI auth status and supports multimodal queries.
   - Switch models or `ccx` profiles mid-conversation seamlessly.

## Build & Run

```bash
chmod +x scripts/build-app.sh scripts/run.sh
./scripts/run.sh
```

To also package a DMG:
```bash
./scripts/build-app.sh release --dmg
```

## Checking the UI

```bash
swift build
.build/debug/CursorAI --snapshots /tmp/cursorai-snapshots
```

Renders every screen with sample data to PNG in Light and Dark and runs the self-checks. Debug builds only. Design rules are in `DESIGN.md`.

## Permissions

The app is ad-hoc signed, so after a rebuild macOS may treat it as a new app: remove CursorAI from both lists below, then add it again.

On first launch, grant:
1. **System Settings → Privacy & Security → Accessibility** (for text selection & smart right-click drag)
2. **System Settings → Privacy & Security → Screen Recording** (for region screenshots)

Global shortcuts:
- `⌥ Space` — Toggle Mini Chat
- `⌥ ⇧ S` — Interactive Region Screenshot
