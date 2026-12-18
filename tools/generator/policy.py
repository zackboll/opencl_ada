# SPDX-License-Identifier: Apache-2.0
"""Reviewable discovery selection, public naming and header-backed exceptions.

This file selects symbols and Ada identities, not C signatures or values.
"""

COMMANDS = {"clGetPlatformIDs": "Get_Platform_IDs", "clGetDeviceIDs": "Get_Device_IDs",
            "clGetPlatformInfo": "Get_Platform_Info", "clGetDeviceInfo": "Get_Device_Info"}
TYPES = {"cl_int": "Int", "cl_uint": "UInt", "cl_device_type": "Device_Type",
         "cl_char": "Char", "cl_uchar": "UChar", "cl_short": "Short", "cl_ushort": "UShort",
         "cl_long": "Long", "cl_ulong": "ULong", "cl_bool": "Bool", "cl_bitfield": "Bitfield",
         "cl_platform_info": "Platform_Info", "cl_device_info": "Device_Info", "size_t": "Size_T",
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
    "CL_INVALID_VALUE": ("Invalid_Value", "cl_int"),
    "CL_INVALID_PLATFORM": ("Invalid_Platform", "cl_int"),
    "CL_INVALID_DEVICE": ("Invalid_Device", "cl_int"),
    "CL_FALSE": ("False_Value", "cl_bool"),
    "CL_TRUE": ("True_Value", "cl_bool"),
    "CL_DEVICE_TYPE_DEFAULT": ("Device_Type_Default", "cl_device_type"),
    "CL_DEVICE_TYPE_CPU": ("Device_Type_CPU", "cl_device_type"),
    "CL_DEVICE_TYPE_GPU": ("Device_Type_GPU", "cl_device_type"),
    "CL_DEVICE_TYPE_ACCELERATOR": ("Device_Type_Accelerator", "cl_device_type"),
    "CL_DEVICE_TYPE_CUSTOM": ("Device_Type_Custom", "cl_device_type"),
    "CL_PLATFORM_PROFILE": ("Platform_Profile", "cl_platform_info"),
    "CL_PLATFORM_VERSION": ("Platform_Version", "cl_platform_info"),
    "CL_PLATFORM_NAME": ("Platform_Name", "cl_platform_info"),
    "CL_PLATFORM_VENDOR": ("Platform_Vendor", "cl_platform_info"),
    "CL_PLATFORM_EXTENSIONS": ("Platform_Extensions", "cl_platform_info"),
    "CL_DEVICE_TYPE": ("Device_Type_Info", "cl_device_info"),
    "CL_DEVICE_VENDOR_ID": ("Device_Vendor_ID", "cl_device_info"),
    "CL_DEVICE_MAX_COMPUTE_UNITS": ("Device_Max_Compute_Units", "cl_device_info"),
    "CL_DEVICE_MAX_WORK_ITEM_DIMENSIONS": ("Device_Max_Work_Item_Dimensions", "cl_device_info"),
    "CL_DEVICE_MAX_WORK_GROUP_SIZE": ("Device_Max_Work_Group_Size", "cl_device_info"),
    "CL_DEVICE_MAX_WORK_ITEM_SIZES": ("Device_Max_Work_Item_Sizes", "cl_device_info"),
    "CL_DEVICE_GLOBAL_MEM_SIZE": ("Device_Global_Mem_Size", "cl_device_info"),
    "CL_DEVICE_AVAILABLE": ("Device_Available", "cl_device_info"),
    "CL_DEVICE_NAME": ("Device_Name", "cl_device_info"),
    "CL_DEVICE_VENDOR": ("Device_Vendor", "cl_device_info"),
    "CL_DRIVER_VERSION": ("Driver_Version", "cl_device_info"),
    "CL_DEVICE_PROFILE": ("Device_Profile", "cl_device_info"),
    "CL_DEVICE_VERSION": ("Device_Version", "cl_device_info"),
    "CL_DEVICE_EXTENSIONS": ("Device_Extensions", "cl_device_info"),
}

# cl_loader_layers describes this include as a requirement, not a definition.
# It is not needed for the selected binding or vendored header compilation.
EXTERNAL_TYPES = frozenset({("cl_loader_layers", "CL/cl_icd.h")})