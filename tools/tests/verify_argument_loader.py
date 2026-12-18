#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Check the actual ICD loader independently of the wrapped ABI oracle."""

import ctypes

loader = ctypes.CDLL("libOpenCL.so.1")
getattr(loader, "clSetKernelArg")
print("PASS: libOpenCL.so.1 exports clSetKernelArg")