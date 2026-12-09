#!/bin/bash
set -euo pipefail
app="$(cd "$(dirname "$0")" && pwd)/Moonfall.app"
if [[ ! -d "$app" ]]; then
  echo "Moonfall.app is missing next to this launcher." >&2
  exit 1
fi
open "$app"
