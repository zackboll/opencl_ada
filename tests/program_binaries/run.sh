#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu
cd -- "$(dirname -- "$0")"
for mode in abi mock live; do
    alr -n build -- -XPROGRAM_BINARY_TEST_MODE="$mode"
    timeout -k 5 90 "./bin/program_binary_$mode"
done
# PoCL only: two CPU devices exercise native device order and an unavailable binary.
POCL_DEVICES="cpu cpu" timeout -k 5 90 ./bin/program_binary_live --two-devices
