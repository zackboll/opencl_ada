#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Check real Linux ICD loader exports separately from the wrapped ABI."""

from ctypes import CDLL

SYMBOLS = ("clCreateKernel", "clRetainKernel", "clReleaseKernel", "clGetKernelInfo", "clGetKernelArgInfo", "clGetKernelWorkGroupInfo")

if __name__ == "__main__":
    loader = CDLL("libOpenCL.so.1")
    for symbol in SYMBOLS:
        getattr(loader, symbol)
    print(f"PASS: all {len(SYMBOLS)} kernel exports in libOpenCL.so.1")