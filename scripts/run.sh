#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
"$ROOT_DIR/scripts/build-app.sh" "${1:-release}"

pkill -x CursorAI 2>/dev/null || true
sleep 0.2
open "$ROOT_DIR/dist/CursorAI.app"
echo "🚀 Launched CursorAI.app"
