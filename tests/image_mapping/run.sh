#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu
cd -- "$(dirname -- "$0")"
for mode in abi mock guard; do
    alr -n build -- -XIMAGE_MAPPING_TEST_MODE="$mode"
    timeout 60 "./bin/image_mapping_$mode"
done
for pair in '1:pixels or padding' '2:unmap pointer' '3:premature image release' '4:premature queue release'; do
    code=0
    output=$(timeout 30 ./bin/image_mapping_mock "${pair%%:*}") || code=$?
    test "$code" = 41 && test "$output" = "ORACLE: ${pair#*:}" || exit 1
done
echo 'PASS: image mapping fixture negative controls'

# Guarded pages: 43 only for a fault inside a registered mapping. Each control
# is its own process, in both row placements.
ulimit -c 0
for placement in trailing leading; do
    for row in 'pixels:0:PASS: image mapping guard pixels' \
        'padding_read:43:GUARD: read in padding' \
        'padding_write:43:GUARD: write in padding' \
        'outside_read:43:GUARD: read outside region' \
        'outside_write:43:GUARD: write outside region' \
        'read_only_write:43:GUARD: write to read-only mapping' \
        'after_unmap:43:GUARD: read after unmap' \
        'canary_write:41:ORACLE: padding canary' \
        'foreign_fault:139:'; do
        control=${row%%:*} expected=${row#*:} code=0
        output=$(timeout 30 ./bin/image_mapping_guard "$placement" "$control") || code=$?
        if test "$code" != "${expected%%:*}" || test "$output" != "${expected#*:}"; then
            echo "FAIL: guard control $placement $control: exit $code, '$output'"
            exit 1
        fi
        echo "PASS: guard control $placement $control: exit $code${output:+, $output}"
    done
done
