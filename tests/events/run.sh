#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu
cd -- "$(dirname -- "$0")"
for mode in abi mock live; do
    alr -n build -- -XEVENT_TEST_MODE="$mode"
    timeout -k 5 60 "./bin/event_$mode"
done