#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Check the system loader exports the image commands, separately from fixtures.

clCreateImage (core 1.2) is the only image constructor the managed package
links. The OPENCL-018 image copy and fill commands and the clFinish they are
followed by are checked here too. The two deprecated OpenCL 1.0 constructors are Raw-only; an ICD
loader still exports them, which this check confirms rather than assumes.
"""

from ctypes import CDLL

if __name__ == "__main__":
    soname = "libOpenCL.so.1"
    loader = CDLL(soname)
    for symbol in ("clCreateImage", "clCreateImage2D", "clCreateImage3D", "clGetSupportedImageFormats",
                   "clGetImageInfo", "clEnqueueReadImage", "clEnqueueWriteImage", "clGetDeviceInfo",
                   "clReleaseMemObject", "clGetMemObjectInfo", "clGetCommandQueueInfo",
                   "clEnqueueCopyImage", "clEnqueueCopyImageToBuffer", "clEnqueueCopyBufferToImage",
                   "clEnqueueFillImage", "clEnqueueMapImage", "clFinish"):
        getattr(loader, symbol)
        print(f"PASS: {soname} exports {symbol}")
