#!/bin/bash
# Checks how readings are saved, charted and added up. Doesn't touch your real history.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT
swiftc -swift-version 5 -o "$BUILD/tests" History.swift BusyApps.swift tests/main.swift
"$BUILD/tests"
