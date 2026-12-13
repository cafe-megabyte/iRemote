#!/bin/bash
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: Apache-2.0
#
# Runs `swift` with the packages' build folder outside the clone (see Scripts/build-folder.sh).
# Without it, SwiftPM leaves a .build folder in every package and builds what they share once for each.
#
#   Scripts/swift.sh test --package-path Packages/<Name> --filter <pattern>
#   Scripts/swift.sh run --package-path Tools/iremotectl iremotectl …
set -euo pipefail
SWIFTPM_BUILD_DIR="$("$(dirname "$0")/build-folder.sh" packages)"
export SWIFTPM_BUILD_DIR
exec swift "$@"
