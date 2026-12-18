#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Check the real loader independently of linker-wrapped fixtures."""

import ctypes
import ctypes.util

loader = ctypes.util.find_library("OpenCL")
if not loader:
    raise SystemExit("OpenCL loader not found")
if not getattr(ctypes.CDLL(loader), "clEnqueueNDRangeKernel", None):
    raise SystemExit("clEnqueueNDRangeKernel is not exported")
print(f"PASS: {loader} exports clEnqueueNDRangeKernel")