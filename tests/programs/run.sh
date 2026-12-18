#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu
cd -- "$(dirname -- "$0")"
for mode in abi mock live; do
    alr -n build -- -XPROGRAM_TEST_MODE="$mode"
    timeout 90 "./bin/program_$mode"
done