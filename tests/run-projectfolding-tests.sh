#!/bin/bash
# The Usage tab's project folding (UsageBar/Core/TokenStats/UsageProjectFolding.swift) over an
# in-memory fixture tree, together with the breakdown it feeds. No disk, no app.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)/run
swiftc -o "$out" tests/projectfolding/main.swift UsageBar/Core/TokenStats/UsageProjectFolding.swift \
  UsageBar/Core/TokenStats/UsageBreakdown.swift
"$out"
