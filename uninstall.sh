#!/bin/bash
# Removes Mac Temp: stops it, deletes the app, its temperature history and its settings.
set -uo pipefail
pkill -x MacTemp >/dev/null 2>&1 || true
rm -rf "$HOME/Applications/MacTemp.app" "$HOME/Library/Application Support/MacTemp"
defaults delete com.mactemp.app >/dev/null 2>&1 || true
echo "Mac Temp has been removed. (This folder is untouched.)"
