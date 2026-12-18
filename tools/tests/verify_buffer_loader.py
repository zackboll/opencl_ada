# SPDX-License-Identifier: Apache-2.0
"""Check system loader exports separately from the ABI oracle and ICD."""

from ctypes import CDLL


if __name__ == "__main__":
    soname = "libOpenCL.so.1"
    loader = CDLL(soname)
    for symbol in ("clCreateBuffer", "clRetainMemObject", "clReleaseMemObject", "clGetMemObjectInfo",
                   "clEnqueueReadBuffer", "clEnqueueWriteBuffer"):
        getattr(loader, symbol)
        print(f"PASS: {soname} exports {symbol}")