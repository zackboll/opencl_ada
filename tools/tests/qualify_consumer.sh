#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Stage ordinary distribution files only. Neither build can see the registry,
# generator, generated reports or C test shim through the local crate pin.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
cp "$root/alire.toml" "$root/opencl_ada.gpr" "$root/LICENSE" "$stage/"
cp -R "$root/src" "$stage/src"
cd "$stage"
alr -n build
printf '%s\n' 'PASS: Ada-only library build without upstream inputs or generator'
example=examples/discovery
mkdir -p "$example"
cp "$root/$example/alire.toml" "$root/$example/opencl_discovery.gpr" "$example/"
cp -R "$root/$example/src" "$example/src"
cd "$example"
alr -n build
output=$(./bin/opencl_discovery)
printf '%s\n' "$output"
# Check that both the platform and at least one device name were queried.
printf '%s\n' "$output" | grep -q '^  [^ ]'
printf '%s\n' 'PASS: separate Ada-only Alire consumer built and ran against the local crate'