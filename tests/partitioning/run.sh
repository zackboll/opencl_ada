#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu
cd -- "$(dirname -- "$0")"
for mode in abi mock live; do
    alr -n build -- -XPARTITIONING_TEST_MODE="$mode"
    timeout -k 5 90 "./bin/partitioning_$mode"
done
