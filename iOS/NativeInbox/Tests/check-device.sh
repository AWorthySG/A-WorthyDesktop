#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d "${TMPDIR:-/tmp}/aw-selector.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
swiftc Tools/FindAir.swift -o "$tmp/selector"
air='{"hardwareProperties":{"marketingName":"iPhone Air","udid":"AAA-111","reality":"physical"},"connectionProperties":{"pairingState":"paired","tunnelState":"connected","transportType":"wired"},"deviceProperties":{"developerModeStatus":"enabled"}}'
other='{"hardwareProperties":{"marketingName":"iPhone 13 Pro Max","udid":"BBB-222","reality":"physical"},"connectionProperties":{"pairingState":"paired","tunnelState":"connected","transportType":"wired"},"deviceProperties":{"developerModeStatus":"enabled","name":"iPhone Air"}}'
simulator=${air/physical/simulated}
simulator=${simulator/wired/sameMachine}
simulator=${simulator/AAA-111/CCC-333}
select_device() {
    printf '{"result":{"devices":[%s]}}' "$1" > "$tmp/devices.json"
    "$tmp/selector" "$tmp/devices.json"
}
expect_refusal() {
    if select_device "$1" >/dev/null 2>&1; then echo "Unexpected selection"; exit 1; fi
}
[[ $(select_device "$other,$air") == 'AAA-111' ]]
[[ $(select_device "$simulator,$other,$air") == 'AAA-111' ]]
expect_refusal "$simulator"
expect_refusal "${air/physical/unknown}"
expect_refusal "${air/enabled/unknown}"
expect_refusal ""
expect_refusal "$other"
expect_refusal "$air,$air"
expect_refusal "${air/paired/unpaired}"
expect_refusal "${air/enabled/disabled}"
disconnected=${air/connected/disconnected}
expect_refusal "${disconnected/wired/localNetwork}"
echo 'PASS  Physical Air selection alongside a simulator and refusal for nine unsuitable device lists'
