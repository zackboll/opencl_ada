#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu
cd -- "$(dirname -- "$0")"
for mode in abi mock live; do
    alr -n build -- -XSAMPLER_TEST_MODE="$mode"
    case $mode in
        abi) mains=sampler_abi ;;
        mock) mains='sampler_mock mixed_mock lifetime_mock' ;;
        live) mains=image_kernel_live ;;
    esac
    for main in $mains; do timeout -k 5 120 "./bin/$main"; done
done
