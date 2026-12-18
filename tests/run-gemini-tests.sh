#!/bin/bash
# Compiles the Antigravity quota reader (UsageBar/Providers/Gemini/GeminiUsage.swift) with a small
# assertion harness and runs it against `agy usage --json` shapes. Spawns nothing, reads no login.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)/run
swiftc -o "$out" tests/gemini/main.swift UsageBar/Providers/Gemini/GeminiUsage.swift \
  UsageBar/Providers/Gemini/ColabUsage.swift \
  UsageBar/Providers/ProviderModels.swift UsageBar/Core/AntigravityStatusLine.swift
"$out"
