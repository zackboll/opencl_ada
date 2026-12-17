# SPDX-License-Identifier: Apache-2.0
"""Reviewable bootstrap selection, public naming and header-backed exceptions.

This file selects symbols and Ada identities, not C signatures or values.
"""

COMMANDS = {"clGetPlatformIDs": "Get_Platform_IDs", "clGetDeviceIDs": "Get_Device_IDs"}
TYPES = {"cl_int": "Int", "cl_uint": "UInt", "cl_device_type": "Device_Type",
         "cl_platform_id": "Platform_ID", "cl_device_id": "Device_ID"}
NULL_HANDLES = {"cl_platform_id": "Null_Platform", "cl_device_id": "Null_Device"}
PARAM_NAMES = {("clGetDeviceIDs", "device_type"): "Kind"}

# Error codes share a registry allocation group, not a declared C typedef.
# The header signatures and API contract determine the Ada constant types.
CONSTANTS = {
    "CL_SUCCESS": ("Success", "cl_int"),
    "CL_DEVICE_NOT_FOUND": ("Device_Not_Found", "cl_int"),
    "CL_PLATFORM_NOT_FOUND_KHR": ("Platform_Not_Found_KHR", "cl_int"),
    "CL_DEVICE_TYPE_ALL": ("Device_Type_All", "cl_device_type"),
}

# cl_loader_layers describes this include as a requirement, not a definition.
# It is not needed for the selected binding or vendored header compilation.
EXTERNAL_TYPES = frozenset({("cl_loader_layers", "CL/cl_icd.h")})
ABI_PROFILE = "Linux x86-64 C ABI; no calling convention overrides"