#!/bin/bash
# ElevenLabs credits: the documented answer and its odd shapes, what a refusal means, where the key
# may travel, and the enter-a-key rules (tried before it is kept, a closed sheet keeps nothing).
# No network. The Keychain part writes one made-up value under a service name of its own.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
swiftc -o "$build_dir/run" \
    tests/elevenlabs/main.swift \
    UsageBar/Providers/ElevenLabs/ElevenLabsUsage.swift UsageBar/Providers/ElevenLabs/ElevenLabsFetch.swift \
    UsageBar/Providers/ElevenLabs/ElevenLabsKeychain.swift UsageBar/Stores/ElevenLabsKeyEntry.swift \
    UsageBar/Providers/ProviderModels.swift UsageBar/Core/BrandPaths.swift
# The same program under another signature stands for the next build of the app.
cp "$build_dir/run" "$build_dir/other"
codesign --force --sign - --identifier app.usagebar.tests.other "$build_dir/other" 2>/dev/null
OTHER_BUILD="$build_dir/other" "$build_dir/run"
