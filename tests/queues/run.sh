#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu
cd -- "$(dirname -- "$0")"
for mode in abi mock live; do
    alr -n build -- -XQUEUE_TEST_MODE="$mode"
    timeout 30 "./bin/queue_$mode"
done
python3 ../../tools/tests/qualify_queue_compat.py