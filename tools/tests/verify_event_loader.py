#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Check actual dynamic loader exports independently of fixture symbols."""

import ctypes
import ctypes.util

loader = ctypes.util.find_library("OpenCL")
if not loader:
    raise SystemExit("OpenCL loader not found")
library = ctypes.CDLL(loader)
for symbol in ("clRetainEvent", "clReleaseEvent", "clGetEventInfo", "clWaitForEvents",
               "clGetEventProfilingInfo", "clEnqueueMarkerWithWaitList", "clEnqueueBarrierWithWaitList"):
    getattr(library, symbol)
    print(f"PASS: {loader} exports {symbol}")