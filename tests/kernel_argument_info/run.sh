#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu
cd -- "$(dirname -- "$0")"
for mode in abi mock; do
    alr -n build -- -XKERNEL_ARGUMENT_INFO_TEST_MODE="$mode"
    timeout 90 "./bin/kernel_argument_info_$mode"
done
