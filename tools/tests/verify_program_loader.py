#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Check real Linux ICD loader exports independently of wrapped ABI fixtures."""

from ctypes import CDLL

SYMBOLS = ("clCreateProgramWithSource", "clRetainProgram", "clReleaseProgram", "clBuildProgram",
           "clGetProgramInfo", "clGetProgramBuildInfo",
           # OPENCL-022: programs from binaries.
           "clCreateProgramWithBinary", "clCompileProgram", "clLinkProgram")

if __name__ == "__main__":
    loader = CDLL("libOpenCL.so.1")
    for symbol in SYMBOLS:
        getattr(loader, symbol)
    print(f"PASS: all {len(SYMBOLS)} program exports in libOpenCL.so.1")