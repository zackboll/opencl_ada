# SPDX-License-Identifier: Apache-2.0
"""Check loader exports separately from device or platform capabilities."""

from ctypes import CDLL


if __name__ == "__main__":
    soname = "libOpenCL.so.1"
    loader = CDLL(soname)
    for symbol in ("clCreateCommandQueue", "clCreateCommandQueueWithProperties",
                   "clRetainCommandQueue", "clReleaseCommandQueue", "clGetCommandQueueInfo",
                   "clFlush", "clFinish"):
        getattr(loader, symbol)
        print(f"PASS: {soname} exports {symbol}")