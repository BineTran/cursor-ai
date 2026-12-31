<div align="center">

<img src="Resources/AppIcon.iconset/icon_128x128@2x.png" width="96" height="96" alt="CursorAI App Icon" />

# CursorAI

**Highlight text or right-drag any screen region on macOS to chat with your local AI CLIs — without leaving your app.**

[![Download](https://img.shields.io/github/v/release/BineTran/cursor-ai?style=flat-square&label=Download&color=2da44e)](https://github.com/BineTran/cursor-ai/releases/latest)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-007aff?style=flat-square&logo=apple&logoColor=white)](#requirements)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-f05138?style=flat-square&logo=swift&logoColor=white)](#install)
[![CI](https://img.shields.io/github/actions/workflow/status/BineTran/cursor-ai/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/BineTran/cursor-ai/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-8250df?style=flat-square)](LICENSE)
[![Live UI Preview](https://img.shields.io/badge/Live%20UI-Interactive%20Preview-0f766e?style=flat-square)](https://binetran.github.io/cursor-ai/)

[Download `.dmg`](https://github.com/BineTran/cursor-ai/releases/latest) · [Live UI Preview](https://binetran.github.io/cursor-ai/) · [Demos](#see-it-in-action) · [Supported CLIs](#supported-local-ai-clis) · [Install](#install) · [Shortcuts](#keyboard-shortcuts) · [Privacy](#privacy--permissions)

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/demo-text-dark.gif" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/demo-text-light.gif" />
  <img src="docs/assets/demo-text-light.gif" alt="Highlight text to open Floating Action Pill and stream Markdown answers in Mini Chat" width="840" />
</picture>

</div>

> **Try the Interactive UI Preview in your browser:** Click through Light & Dark themes, system accent colors, streaming Markdown, model switcher, and Settings at **[binetran.github.io/cursor-ai](https://binetran.github.io/cursor-ai/)** (or open [`docs/ui-preview/index.html`](docs/ui-preview/index.html) locally).

---

## Why CursorAI?

- **No extra API keys or accounts** — Reuses the AI subscriptions already signed in on your Mac (`claude`, `ccx`, `codex`, `gemini`).
- **Native macOS (~1 MB binary)** — Built purely with SwiftUI + AppKit. Automatically adapts to Light/Dark Mode, your accent color, Increase Contrast, and Reduce Motion.
- **Zero clipboard pollution** — Reads highlighted text via macOS Accessibility API first, with an optional non-destructive `⌘C` snapshot/restore fallback for Electron and web apps.
- **Seamless mid-chat switching** — Change models or `ccx` Claude accounts mid-conversation, monitor 5-hour / 7-day quota bars, and refresh expired tokens in one click.

---

## See It in Action

### 1. Smart Right-Click Drag → Region Screenshot → Multimodal AI

Normal right-clicks pass through untouched so macOS context menus keep working. Hold right-click and drag past the threshold to capture any chart, error dialog, or UI bug directly into Mini Chat — or copy / save it to `~/Desktop`.

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/demo-region-dark.gif" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/demo-region-light.gif" />
  <img src="docs/assets/demo-region-light.gif" alt="Right-click drag a screen region to capture and ask multimodal AI" width="840" />
</picture>
</div>

### 2. Rich Markdown & One-Click Error Recovery

Mini Chat renders headings, nested lists, tables, checklists, and syntax-labeled code blocks with one-click Copy — and when a Claude token expires, it offers a direct **Refresh token** + **Retry** flow without losing your question.

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/showcase-chat-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/showcase-chat-light.png" />
  <img src="docs/assets/showcase-chat-light.png" alt="Mini Chat rich Markdown rendering and expired token recovery" width="880" />
</picture>
</div>

### 3. Native macOS Settings & Multi-Account Quota Bars

Standard macOS grouped Settings for managing providers, Claude `ccx` profiles with live 5-hour / 7-day usage bars, custom system instructions, right-drag sensitivity, and per-app ignore lists.

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/showcase-settings-dark.png" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/showcase-settings-light.png" />
  <img src="docs/assets/showcase-settings-light.png" alt="CursorAI macOS Settings showing AI providers, quota bars, and trigger controls" width="880" />
</picture>
</div>

---

## Supported Local AI CLIs

CursorAI works out of the box as long as **at least one** of these CLIs is installed and signed in on your Mac:

| Provider | CLI | Image Support | Multi-Account & Discovery |
|---|---|---|---|
| **Claude** | [`claude`](https://docs.anthropic.com/en/docs/claude-code) | Yes (native base64 `stream-json`) | Uses your active Claude Code CLI session directly |
| **Claude (multi-account)** | `ccx` *(optional)* | Yes | Auto-discovers profiles, live 5h/7d quota bars & 1-click token refresh |
| **OpenAI Codex** | [`codex`](https://github.com/openai/codex) | Yes (`codex exec -i`) | Auto-discovers models from `~/.codex/models_cache.json` |
| **Google Gemini** | [`gemini`](https://github.com/google-gemini/gemini-cli) | Yes (`@screenshot.png`) | Auto-detects Gemini CLI auth configuration |

---

## Requirements

- **macOS 15.0+** (Sequoia or later)
- **Swift 6.0+** (Xcode 16+ or Xcode Command Line Tools)
- At least one supported CLI above installed and signed in

---

## Install

### Option 1: Download Prebuilt `.dmg` (Recommended)

1. Download the latest Universal `.dmg` (Apple Silicon & Intel) from **[GitHub Releases](https://github.com/BineTran/cursor-ai/releases/latest)**.
2. Open the `.dmg` and drag **CursorAI.app** into **Applications**.
3. Since this open-source build is not notarized with an Apple Developer ID, clear the macOS quarantine attribute once before first launch:
   ```bash
   xattr -cr /Applications/CursorAI.app
   ```
4. Launch **CursorAI** and grant **Accessibility** and **Screen Recording** in **System Settings → Privacy & Security**.

### Option 2: Build from Source

```bash
# 1. (Recommended, once per Mac) Create a local signing certificate so macOS keeps permissions across rebuilds
./scripts/create-signing-cert.sh

# 2. Build the release bundle and launch CursorAI.app
./scripts/run.sh
```

To package a Universal DMG (`arm64` + `x86_64`):

```bash
./scripts/build-app.sh release --universal --dmg
```

---

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `⌥ Space` | Show or hide Mini Chat anywhere |
| `⌥ ⇧ S` | Start interactive region screenshot |
| `Enter` / `⇧ Enter` | Send message / insert newline |
| `⌘ V` | Paste text or image directly into the composer |
| `Esc` / `⌘ W` | Dismiss floating pill, cancel drag, or close unpinned chat |

---

## Privacy & Permissions

- **100% local execution** — No backend, no analytics, no telemetry. CursorAI only invokes the local AI CLIs already authenticated on your Mac.
- **Required macOS permissions on first launch**:
  1. **System Settings → Privacy & Security → Accessibility** — to detect highlighted text, global shortcuts, and right-click drags.
  2. **System Settings → Privacy & Security → Screen Recording** — to capture screen regions via ScreenCaptureKit.

<details>
<summary><strong>Troubleshooting permissions after a rebuild</strong></summary>

If you skipped `./scripts/create-signing-cert.sh`, CursorAI is ad-hoc signed and macOS treats each rebuild as a new app. Open **System Settings → Privacy & Security → Accessibility** (and **Screen Recording**), remove the old CursorAI entry (`−`), and add `dist/CursorAI.app` again (`+`). Running `./scripts/create-signing-cert.sh` once avoids this permanently.

</details>

---

## Development & Architecture

Run the strict concurrency build and built-in self-checks + Light/Dark UI snapshots (Debug builds only):

```bash
swift build -c debug -Xswiftc -warn-concurrency
.build/debug/CursorAI --snapshots /tmp/cursorai-snapshots
```

To regenerate the README demo GIFs and showcase PNGs in `docs/assets/`:

```bash
.build/debug/CursorAI --snapshots /tmp/cursorai-readme-raw readme
swift scripts/generate-readme-assets.swift /tmp/cursorai-readme-raw docs/assets
```

<details>
<summary><strong>Project layout</strong></summary>

```text
Sources/CursorAI/
├── App/       # App lifecycle, menu bar, UserDefaults settings, snapshot harness
├── Core/      # Floating panels, region selection overlay, coordinator, frame throttle
├── Models/    # Domain models, provider/model metadata, quick-action presets
├── Services/  # CLI discovery, streaming runner, chat store, event tap, capture, permissions
└── Views/     # SwiftUI views (pill, mini chat, markdown renderer, settings, theme)
```

</details>

Design rules live in [DESIGN.md](DESIGN.md). Contributions are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md).

---

## License

MIT — see [LICENSE](LICENSE).
