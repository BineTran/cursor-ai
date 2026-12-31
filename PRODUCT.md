# Product

<!-- impeccable:product-schema 1 -->

## Platform

macOS (native SwiftUI + AppKit, macOS 15+). Not web.

## Users

macOS developers and knowledge workers who want fast, in-place AI assistance using AI subscriptions they already signed in to through local CLIs.

## Product Purpose

Ask an AI about whatever is on screen without leaving the current app: highlight text, or right-click drag a region, then read the answer in a small floating chat. It works when the user gets the answer and goes straight back to what they were doing.

## Positioning

Uses the subscriptions already signed in on the machine (`ccx` for Claude, `codex`, `gemini`). No separate account.

## Operating Context

Floats above any app, in light or dark, on any wallpaper. Uses are short and frequent, and often interrupt reading or writing.

## Capabilities and Constraints

- Text selection opens an action pill; right-click drag captures a region; `⌥ Space` toggles the chat; `⌥ ⇧ S` captures a region.
- Switch model or `ccx` profile in the middle of a conversation, see 5-hour and 7-day quota, refresh an expired token.
- Needs the Accessibility and Screen Recording permissions.
- Signs with a local certificate (`scripts/create-signing-cert.sh`) so macOS preserves permissions across rebuilds; falls back to ad-hoc signing otherwise.
- UI language is English.

## Brand Commitments

The name CursorAI. The look follows the system: Light/Dark and the user's accent color (user decision, 2026-12-30).

## Product Principles

1. The user's text and the answer come first; the frame stays out of the way.
2. Never act on input meant for another app.
3. Every error offers the next step.
4. Labels say what will actually happen.
