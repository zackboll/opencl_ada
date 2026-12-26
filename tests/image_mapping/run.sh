#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu
cd -- "$(dirname -- "$0")"
for mode in abi mock; do
    alr -n build -- -XIMAGE_MAPPING_TEST_MODE="$mode"
    timeout 60 "./bin/image_mapping_$mode"
done
for pair in '1:pixels or padding' '2:unmap pointer' '3:premature image release' '4:premature queue release'; do
    code=0
    output=$(timeout 30 ./bin/image_mapping_mock "${pair%%:*}") || code=$?
    test "$code" = 41 && test "$output" = "ORACLE: ${pair#*:}" || exit 1
done
echo 'PASS: image mapping fixture negative controls'
