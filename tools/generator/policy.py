# SPDX-License-Identifier: Apache-2.0
"""Reviewable declaration selection, public naming and header-backed exceptions.

This file selects symbols and Ada identities, not C signatures or values.
"""

COMMANDS = {"clGetPlatformIDs": "Get_Platform_IDs", "clGetDeviceIDs": "Get_Device_IDs",
            "clGetPlatformInfo": "Get_Platform_Info", "clGetDeviceInfo": "Get_Device_Info",
            "clCreateContext": "Create_Context", "clCreateContextFromType": "Create_Context_From_Type",
            "clRetainContext": "Retain_Context", "clReleaseContext": "Release_Context",
            "clGetContextInfo": "Get_Context_Info",
            "clCreateCommandQueue": "Create_Command_Queue",
            "clCreateCommandQueueWithProperties": "Create_Command_Queue_With_Properties",
            "clRetainCommandQueue": "Retain_Command_Queue", "clReleaseCommandQueue": "Release_Command_Queue",
            "clGetCommandQueueInfo": "Get_Command_Queue_Info", "clFlush": "Flush", "clFinish": "Finish",
            "clCreateBuffer": "Create_Buffer", "clRetainMemObject": "Retain_Mem_Object",
            "clReleaseMemObject": "Release_Mem_Object", "clGetMemObjectInfo": "Get_Mem_Object_Info",
            "clEnqueueReadBuffer": "Enqueue_Read_Buffer", "clEnqueueWriteBuffer": "Enqueue_Write_Buffer"}
TYPES = {"cl_int": "Int", "cl_uint": "UInt", "cl_device_type": "Device_Type",
         "cl_char": "Char", "cl_uchar": "UChar", "cl_short": "Short", "cl_ushort": "UShort",
         "cl_long": "Long", "cl_ulong": "ULong", "cl_bool": "Bool", "cl_bitfield": "Bitfield",
         "cl_platform_info": "Platform_Info", "cl_device_info": "Device_Info", "size_t": "Size_T",
         "cl_platform_id": "Platform_ID", "cl_device_id": "Device_ID",
         "cl_context": "Context", "intptr_t": "Intptr_T",
         "cl_context_properties": "Context_Properties", "cl_context_info": "Context_Info",
         "cl_command_queue": "Command_Queue", "cl_command_queue_info": "Command_Queue_Info",
         "cl_command_queue_properties": "Command_Queue_Properties", "cl_properties": "Property_Word",
         "cl_queue_properties": "Queue_Properties", "cl_mem": "Mem", "cl_mem_flags": "Mem_Flags",
         "cl_mem_info": "Mem_Info", "cl_mem_object_type": "Mem_Object_Type", "cl_event": "Event"}
NULL_HANDLES = {"cl_platform_id": "Null_Platform", "cl_device_id": "Null_Device",
                "cl_context": "Null_Context", "cl_command_queue": "Null_Command_Queue",
                "cl_mem": "Null_Mem", "cl_event": "Null_Event"}
PARAM_NAMES = {("clGetDeviceIDs", "device_type"): "Kind",
               ("clCreateContextFromType", "device_type"): "Kind",
               ("clRetainContext", "context"): "Item", ("clReleaseContext", "context"): "Item",
               ("clGetContextInfo", "context"): "Item",
               ("clCreateCommandQueue", "context"): "On_Context",
               ("clCreateCommandQueueWithProperties", "context"): "On_Context",
               ("clCreateCommandQueue", "properties"): "Flags",
               ("clCreateCommandQueueWithProperties", "properties"): "Property_List",
               ("clCreateBuffer", "context"): "On_Context",
               **{(name, "memobj"): "Item" for name in
                  ("clRetainMemObject", "clReleaseMemObject", "clGetMemObjectInfo")},
               **{(name, "event"): "Event_Ret" for name in ("clEnqueueReadBuffer", "clEnqueueWriteBuffer")},
               **{(name, "command_queue"): "Item" for name in
                  ("clRetainCommandQueue", "clReleaseCommandQueue", "clGetCommandQueueInfo", "clFlush", "clFinish",
                   "clEnqueueReadBuffer", "clEnqueueWriteBuffer")}}
CALLBACKS = {("clCreateContext", "pfn_notify"): "Context_Notify",
             ("clCreateContextFromType", "pfn_notify"): "Context_Notify"}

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
    "CL_CONTEXT_REFERENCE_COUNT": ("Context_Reference_Count", "cl_context_info"),
    "CL_CONTEXT_DEVICES": ("Context_Devices", "cl_context_info"),
    "CL_CONTEXT_PROPERTIES": ("Context_Properties_Info", "cl_context_info"),
    "CL_CONTEXT_NUM_DEVICES": ("Context_Num_Devices", "cl_context_info"),
    "CL_CONTEXT_PLATFORM": ("Context_Platform", "cl_context_properties"),
    "CL_INVALID_CONTEXT": ("Invalid_Context", "cl_int"),
    "CL_INVALID_PROPERTY": ("Invalid_Property", "cl_int"),
    "CL_INVALID_DEVICE_TYPE": ("Invalid_Device_Type", "cl_int"),
    "CL_INVALID_OPERATION": ("Invalid_Operation", "cl_int"),
    "CL_OUT_OF_RESOURCES": ("Out_Of_Resources", "cl_int"),
    "CL_OUT_OF_HOST_MEMORY": ("Out_Of_Host_Memory", "cl_int"),
    "CL_QUEUE_CONTEXT": ("Queue_Context", "cl_command_queue_info"),
    "CL_QUEUE_DEVICE": ("Queue_Device", "cl_command_queue_info"),
    "CL_QUEUE_REFERENCE_COUNT": ("Queue_Reference_Count", "cl_command_queue_info"),
    "CL_QUEUE_PROPERTIES": ("Queue_Properties_Info", "cl_command_queue_info"),
    "CL_QUEUE_OUT_OF_ORDER_EXEC_MODE_ENABLE": ("Queue_Out_Of_Order_Exec_Mode_Enable", "cl_command_queue_properties"),
    "CL_QUEUE_PROFILING_ENABLE": ("Queue_Profiling_Enable", "cl_command_queue_properties"),
    "CL_INVALID_COMMAND_QUEUE": ("Invalid_Command_Queue", "cl_int"),
    "CL_INVALID_QUEUE_PROPERTIES": ("Invalid_Queue_Properties", "cl_int"),
    "CL_MEM_TYPE": ("Mem_Type", "cl_mem_info"),
    "CL_MEM_FLAGS": ("Mem_Flags_Info", "cl_mem_info"),
    "CL_MEM_SIZE": ("Mem_Size", "cl_mem_info"),
    "CL_MEM_REFERENCE_COUNT": ("Mem_Reference_Count", "cl_mem_info"),
    "CL_MEM_CONTEXT": ("Mem_Context", "cl_mem_info"),
    "CL_MEM_OBJECT_BUFFER": ("Mem_Object_Buffer", "cl_mem_object_type"),
    "CL_MEM_READ_WRITE": ("Mem_Read_Write", "cl_mem_flags"),
    "CL_MEM_WRITE_ONLY": ("Mem_Write_Only", "cl_mem_flags"),
    "CL_MEM_READ_ONLY": ("Mem_Read_Only", "cl_mem_flags"),
    "CL_MEM_OBJECT_ALLOCATION_FAILURE": ("Mem_Object_Allocation_Failure", "cl_int"),
    "CL_INVALID_MEM_OBJECT": ("Invalid_Mem_Object", "cl_int"),
    "CL_INVALID_HOST_PTR": ("Invalid_Host_Ptr", "cl_int"),
    "CL_INVALID_BUFFER_SIZE": ("Invalid_Buffer_Size", "cl_int"),
    "CL_INVALID_EVENT_WAIT_LIST": ("Invalid_Event_Wait_List", "cl_int"),
    "CL_MISALIGNED_SUB_BUFFER_OFFSET": ("Misaligned_Sub_Buffer_Offset", "cl_int"),
    "CL_EXEC_STATUS_ERROR_FOR_EVENTS_IN_WAIT_LIST": ("Exec_Status_Error_For_Events_In_Wait_List", "cl_int"),
}

# A second, typed use of a single registry definition (not a second enum).
PROPERTY_KEYS = {"CL_QUEUE_PROPERTIES": ("Queue_Properties_Key", "cl_queue_properties")}

# cl_loader_layers describes this include as a requirement, not a definition.
# It is not needed for the selected binding or vendored header compilation.
EXTERNAL_TYPES = frozenset({("cl_loader_layers", "CL/cl_icd.h")})