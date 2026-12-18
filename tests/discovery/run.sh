#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu
cd -- "$(dirname -- "$0")"
alr -n build -- -XDISCOVERY_TEST_MODE=mock
timeout 30 ./bin/discovery_mock
alr -n build -- -XDISCOVERY_TEST_MODE=live
./bin/discovery_live
empty=$(mktemp -d)
trap 'rmdir "$empty"' EXIT
OCL_ICD_VENDORS="$empty" ./bin/discovery_live --expect-no-platform