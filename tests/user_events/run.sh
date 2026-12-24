#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu
cd -- "$(dirname -- "$0")"
for mode in abi mock live; do
    alr -n build -- -XUSER_EVENT_TEST_MODE="$mode"
    # A defective gate can block forever: the process bound is the only timeout.
    timeout -k 5 90 "./bin/user_event_$mode"
done
