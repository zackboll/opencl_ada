#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu
cd -- "$(dirname -- "$0")"
for mode in mock live; do
    alr -n build -- -XIMAGE_OPERATION_TEST_MODE="$mode"
    timeout 90 "./bin/image_ops_$mode"
done
