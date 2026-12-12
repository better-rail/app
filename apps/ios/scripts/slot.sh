#!/usr/bin/env bash
# Machine-wide queue for iOS builds and simulator runs, so parallel worktrees don't overload the Mac. See apps/ios/README.md.
exec python3 -I "$(dirname "$0")/slot.py" "$@"
