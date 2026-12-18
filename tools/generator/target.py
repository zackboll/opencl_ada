# SPDX-License-Identifier: Apache-2.0
"""GNAT/Linux ABI policy; no host probing or convention fallback."""

PROFILE = "GNAT/Linux C ABI with OpenCL ICD; qualification recorded separately"
CONVENTION = "C"  # CL_API_CALL on Linux, not a mapping for Windows __stdcall.
LOADER = "-lOpenCL"
ADDRESS = "System.Address"
NATIVE_INTEGERS = {"size_t": "Interfaces.C.size_t"}
# Alignment in 8-bit storage units; independent of registry typedef spelling.
INTEGER_ALIGNMENT = {8: 1, 16: 2, 32: 4, 64: 8}