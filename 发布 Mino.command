#!/bin/bash
# Finder launches do not always inherit Homebrew's bin directories.
set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
cd "$(dirname "$0")"
exec ./Scripts/release.sh --confirm
