#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Check the actual ICD loader exports the sampler commands, independently of fixtures.

clCreateSamplerWithProperties is deliberately not required: the managed
library has no reference to it.
"""

from ctypes import CDLL

if __name__ == "__main__":
    soname = "libOpenCL.so.1"
    loader = CDLL(soname)
    for symbol in ("clCreateSampler", "clRetainSampler", "clReleaseSampler", "clGetSamplerInfo", "clSetKernelArg"):
        getattr(loader, symbol)
        print(f"PASS: {soname} exports {symbol}")
