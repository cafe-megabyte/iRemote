#!/bin/zsh
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: Apache-2.0
#
# Runs its argument as a shell command on the Mac named by IREMOTE_TEST_HOST, over SSH, signed in
# as IREMOTE_TEST_USER with IREMOTE_TEST_PASSWORD. Scripts/with-test-host.sh sets all three
# and points IREMOTE_MAC_SHELL here.
#
# The password goes to ssh through its askpass hook (this same script, called by ssh with
# IREMOTE_ASKPASS set), never on a command line. A Mac not seen before is trusted on first
# contact and remembered in ~/.ssh/known_hosts; a changed key is refused.
set -euo pipefail

if [[ -n "${IREMOTE_ASKPASS:-}" ]]; then
    print -r -- "${IREMOTE_TEST_PASSWORD:?}"
    exit 0
fi

: "${IREMOTE_TEST_HOST:?}" "${IREMOTE_TEST_USER:?}" "${IREMOTE_TEST_PASSWORD:?}"
IREMOTE_ASKPASS=1 SSH_ASKPASS="${0:A}" SSH_ASKPASS_REQUIRE=force exec ssh \
    -o PubkeyAuthentication=no -o PreferredAuthentications=password,keyboard-interactive \
    -o NumberOfPasswordPrompts=1 -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 \
    "$IREMOTE_TEST_USER@$IREMOTE_TEST_HOST" "$1"
