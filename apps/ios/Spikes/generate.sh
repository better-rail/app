#!/usr/bin/env bash
# Generates Spikes.xcodeproj; see README.md.
set -euo pipefail
cd "$(dirname "$0")"
xcodegen generate --quiet
