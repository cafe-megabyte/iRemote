#!/bin/bash
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: Apache-2.0
#
# Prints the folder a build belongs in. All of them are under Xcode's DerivedData folder, outside the
# clone, and apart from the one Xcode itself uses for the project, so that a script and Xcode can
# build at the same time.
#
#   Scripts/build-folder.sh simulator     the app for simulators, for xcodebuild's -derivedDataPath
#   Scripts/build-folder.sh device        the app for a device, for -derivedDataPath
#   Scripts/build-folder.sh packages      the Swift packages (Scripts/swift.sh builds into it)
#
# Each clone has its own folders, so that one never tests the app another has built.
# IREMOTE_BUILD_FOLDER, an absolute path, replaces the folder that holds the three.
set -euo pipefail
case "${1:-}" in
    simulator|device|packages) ;;
    *) sed -n '9,11p' "$0" | sed 's/^# //' >&2; exit 2 ;;
esac
root="$(cd "$(dirname "$0")/.." && pwd -P)"
clone="$(printf '%s' "$root" | shasum | cut -c1-8)"
printf '%s\n' "${IREMOTE_BUILD_FOLDER:-$HOME/Library/Developer/Xcode/DerivedData/iRemote-Scripts-$clone}/$1"
