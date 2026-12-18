#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# GNATdoc is a development tool, not a crate dependency.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
cd "$root"
alr -n exec -- "${GNATDOC:-gnatdoc}" -P "$root/opencl_ada.gpr" \
    --style=trailing --generate=public --backend=html --warnings --output-dir "$out"
test -s "$out/index.html"
page=$(grep -ilF '<h1>OpenCL.Buffers</h1>' "$out"/*.html)
test -n "$page"
for entity in Default_Max_Transfer_Bytes Byte_Array Associated_Context Reference_Count Object_Type Write Read Close; do
    grep -Fqi "$entity" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes the managed buffer API'