# SPDX-License-Identifier: Apache-2.0
"""GNAT/Linux ABI policy; no host probing or convention fallback."""

PROFILE = "GNAT/Linux C ABI with OpenCL ICD; qualification recorded separately"
CONVENTION = "C"  # CL_API_CALL on Linux, not a mapping for Windows __stdcall.
LOADER = "-lOpenCL"
ADDRESS = "System.Address"
NATIVE_INTEGERS = {"size_t": "Interfaces.C.size_t"}
# GNAT derives ptrdiff_t's signed range from System.Memory_Size. Its use
# for intptr_t is a Linux ABI policy, independently checked against C.
SIGNED_POINTER_INTEGER = "Interfaces.C.ptrdiff_t"
CALLBACK_CONVENTIONS = {"CL_CALLBACK": "C"}
# Alignment in 8-bit storage units; independent of registry typedef spelling.
INTEGER_ALIGNMENT = {8: 1, 16: 2, 32: 4, 64: 8}