#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu
cd -- "$(dirname -- "$0")"
for mode in abi mock live; do
    alr -n build -- -XIMAGE_TEST_MODE="$mode"
    timeout 60 "./bin/image_$mode"
done
