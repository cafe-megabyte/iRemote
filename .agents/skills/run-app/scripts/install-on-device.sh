#!/bin/bash
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: Apache-2.0
#
# Builds iRemote for a connected device, installs it and launches it. Stops at the first step
# that fails, so that a failed build is never followed by a launch of the app already there.
#
#   install-on-device.sh [device udid] [launch arguments…]
#   install-on-device.sh -- [launch arguments…]      the device from .env
#
# The device and the development profile come from .env (IREMOTE_DEVICE,
# IREMOTE_DEVELOPMENT_PROFILE; see Scripts/env.sh), or from IREMOTE_DEVELOPMENT_TEAM and
# IREMOTE_PROVISIONING_PROFILE (the profile's UUID) when both are set. The profile must cover
# de.cafe-megabyte.iRemote and the device. A locked device refuses the launch; the install has still
# succeeded.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
derived="$(Scripts/build-folder.sh device)"
while IFS= read -r -d '' setting; do export "$setting"; done < <(Scripts/env.sh load)

device="${IREMOTE_DEVICE:-}"
if [[ $# -gt 0 && "$1" != -* ]]; then
    device="$1"
    shift
fi
[[ "${1:-}" == -- ]] && shift
[[ -n "$device" ]] || { echo "No device: pass its UDID, or save the connected one with Scripts/env.sh set IREMOTE_DEVICE --connected" >&2; exit 2; }

team="${IREMOTE_DEVELOPMENT_TEAM:-}"
uuid="${IREMOTE_PROVISIONING_PROFILE:-}"
if [[ -z "$team" || -z "$uuid" ]]; then
    [[ -n "${IREMOTE_DEVELOPMENT_PROFILE:-}" ]] || {
        echo "No development profile: save one with Scripts/env.sh set IREMOTE_DEVELOPMENT_PROFILE <path>" >&2; exit 2; }
    read -r uuid team < <(Scripts/provisioning-profile.sh development "$IREMOTE_DEVELOPMENT_PROFILE" "$device") || exit 1
fi

# What xcodebuild and devicectl print can name the team, the profile and the device.
redact() { Scripts/redact.sh --device "$device" "$team" "$uuid"; }

echo "==> Building"
xcodebuild build -project iRemote.xcodeproj -scheme iRemote -configuration Debug \
    -destination "id=$device" -derivedDataPath "$derived" -quiet \
    CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="$team" \
    CODE_SIGN_IDENTITY="Apple Development" IREMOTE_PROVISIONING_PROFILE="$uuid" 2>&1 | redact

echo "==> Installing"
xcrun devicectl device install app --device "$device" --quiet \
    "$derived/Build/Products/Debug-iphoneos/iRemote.app" 2>&1 | redact

echo "==> Launching"
if (( $# > 0 )); then
    xcrun devicectl device process launch --device "$device" --terminate-existing --quiet de.cafe-megabyte.iRemote -- "$@" 2>&1 | redact
else
    xcrun devicectl device process launch --device "$device" --terminate-existing --quiet de.cafe-megabyte.iRemote 2>&1 | redact
fi
