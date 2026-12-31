#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Check the actual ICD loader exports the device partitioning commands, independently of fixtures."""

from ctypes import CDLL

if __name__ == "__main__":
    soname = "libOpenCL.so.1"
    loader = CDLL(soname)
    for symbol in ("clCreateSubDevices", "clRetainDevice", "clReleaseDevice"):
        getattr(loader, symbol)
        print(f"PASS: {soname} exports {symbol}")
