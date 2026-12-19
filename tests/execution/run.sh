#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu
cd -- "$(dirname -- "$0")"
for mode in abi mock live; do
    alr -n build -- -XEXECUTION_TEST_MODE="$mode"
    timeout 90 "./bin/execution_$mode"
done
timeout -k 5 30 ./bin/execution_mock --async
alr -n build -- -XEXECUTION_TEST_MODE=async_live
timeout -k 5 90 ./bin/execution_async_live