#!/bin/bash
# Google Flow credits: the signed-in page's tokens, the positional balance reply (a zero balance
# versus a reply that changed shape), what leaves the Mac, the renew-once rule and the store's
# cadence, holds and disconnect race. No network and no WebKit store: both are injected.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
swiftc -o "$build_dir/run" \
    tests/flowcredits/main.swift tests/shared/scratchsuite.swift \
    UsageBar/Core/FlowCredits.swift UsageBar/Core/FlowCreditsFetch.swift UsageBar/Stores/FlowCreditsStore.swift \
    UsageBar/Core/ConsoleCredits.swift UsageBar/Core/ConsoleCreditsFetch.swift UsageBar/Core/BrandPaths.swift
"$build_dir/run"
