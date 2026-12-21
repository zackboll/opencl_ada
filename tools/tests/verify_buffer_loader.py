# SPDX-License-Identifier: Apache-2.0
"""Check system loader exports separately from the ABI oracle and ICD."""

from ctypes import CDLL


if __name__ == "__main__":
    soname = "libOpenCL.so.1"
    loader = CDLL(soname)
    # OPENCL-015: the managed Copy/Fill imports and the four Raw-only region commands.
    # OPENCL-016: the managed mapping imports and the event calls they use.
    for symbol in ("clCreateBuffer", "clRetainMemObject", "clReleaseMemObject", "clGetMemObjectInfo",
                   "clEnqueueReadBuffer", "clEnqueueWriteBuffer", "clEnqueueCopyBuffer", "clEnqueueFillBuffer",
                   "clCreateSubBuffer", "clEnqueueReadBufferRect", "clEnqueueWriteBufferRect",
                   "clEnqueueCopyBufferRect", "clFinish", "clEnqueueMapBuffer", "clEnqueueUnmapMemObject",
                   "clGetEventInfo", "clReleaseEvent", "clRetainCommandQueue", "clReleaseCommandQueue"):
        getattr(loader, symbol)
        print(f"PASS: {soname} exports {symbol}")