# Design rules

CursorAI is a thin layer next to the cursor. The user's text and the answer are the content; the frame steps back. It should look like part of macOS. The approved reference is `docs/ui-preview/index.html`; shared values live in `Sources/CursorAI/Views/Theme.swift`.

| Topic | Rule |
|---|---|
| Color | Semantic colors only, so Light, Dark and the user's accent color all work. No fixed RGB in `Views/` |
| Accent | Send button, selection, links, text caret and the pinned state. Nothing else |
| Type | SF Pro: 15 semibold for headings, 13 for content, 12 for labels, 11 minimum. Monospaced for code only |
| Corners | Window 12, blocks inside 8, buttons 6 |
| Spacing | 4, 8, 12, 16. In the chat, text and filled shapes sit 16 from the window edge; borderless buttons start at 8 so their icons land near that margin. Icons in a column share a 26-wide slot |
| Motion | 120-200 ms and only on a state change. None with Reduce Motion |
| States | Every button has hover, pressed, focus and disabled. Icon-only buttons need `.help` and an accessibility label |
| Contrast | Small text at least 4.5:1 |
| Status | Say nothing when all is well. A problem gets an icon and words, never color alone |
| Copy | Vietnamese, short. "Copy", "token" and "model" stay in English |

Not used: gradients, glow, `sparkles` or `wand` symbols, `●○` as icons, boxes inside boxes.

Settings use standard controls in `Form(.grouped)`. Quota turns orange from 65% and red from 85%, always with the number.
