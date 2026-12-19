#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Check the real loader exports the transfer and recovery symbols independently of fixtures."""

import ctypes
import ctypes.util

loader = ctypes.util.find_library("OpenCL")
if not loader:
    raise SystemExit("OpenCL loader not found")
library = ctypes.CDLL(loader)
for symbol in ("clEnqueueReadBuffer", "clEnqueueWriteBuffer", "clRetainCommandQueue", "clReleaseCommandQueue",
               "clWaitForEvents", "clGetEventInfo", "clGetEventProfilingInfo", "clFinish"):
    getattr(library, symbol)
    print(f"PASS: {loader} exports {symbol}")
