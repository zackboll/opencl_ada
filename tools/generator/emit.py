# SPDX-License-Identifier: Apache-2.0
"""Assemble the selected binding and return the identities actually emitted."""

from . import commands, policy, target
from .ada_types import FieldRecord, NativeFloat, NativeInteger, Scalar, SizeRecord, VersionRecord, resolve
from .constants import literal
from .dependencies import order
from .model import RegistryError
from .c_types import type_references
from .names import Namespace

COMMENTS = {
    "clGetPlatformIDs": [
        "Pass zero and null for a count query. For a list query, the caller",
        "supplies at least Num_Entries contiguous aliased elements, passing",
        "access to the first one. OpenCL writes the total count if requested.",
    ],
    "clGetDeviceIDs": ["The same storage and count rules apply to Devices."],
}
INFO_COMMENT = [
    "For a size query, pass zero and System.Null_Address and request the",
    "byte count via Param_Value_Size_Ret. For a value query, supply writable",
    "storage of at least Param_Value_Size bytes with the required alignment",
    "and lifetime. The caller interprets the bytes according to Param_Name.",
    "Param_Value_Size_Ret can be null when the byte count is not needed.",
]
COMMENTS.update(dict.fromkeys(("clGetPlatformInfo", "clGetDeviceInfo", "clGetContextInfo"), INFO_COMMENT))
COMMENTS.update({
    "clCreateContext": ["Create one owned reference on success. Pass thin pointers to the first",
                        "elements of the terminated property list and Num_Devices device IDs.",
                        "Errcode_Ret is optional; Pfn_Notify may be null."],
    "clCreateContextFromType": ["Create one owned reference for a device-type mask. Properties,",
                                "Pfn_Notify and Errcode_Ret are nullable."],
    "clRetainContext": ["Acquire one additional native reference on success."],
    "clReleaseContext": ["Release one native reference; other references may keep Item alive."],
})
QUEUE_DOCS = {
    "clCreateCommandQueue": ["Create a host queue (core 1.0, deprecated in 2.0).",
                             "@param On_Context The native parent context.",
                             "@param Device The selected device in that context.",
                             "@param Flags The native host queue property bitfield.",
                             "@param Errcode_Ret Optional writable status storage.",
                             "@return An owned queue reference on success; null on failure."],
    "clCreateCommandQueueWithProperties": ["Create a queue with a property list (core 2.0).",
                                           "@param On_Context The native parent context.",
                                           "@param Device The selected device in that context.",
                                           "@param Property_List Null or a pointer to the first of the terminated queue words.",
                                           "@param Errcode_Ret Optional writable status storage.",
                                           "@return An owned queue reference on success; null on failure."],
    "clRetainCommandQueue": ["Acquire one additional native reference on success."],
    "clReleaseCommandQueue": ["Release one reference and implicitly flush; not a Finish."],
    "clFlush": ["Issue previously queued commands; does not wait for completion."],
    "clFinish": ["Wait for all previously queued commands to complete."],
    "clGetCommandQueueInfo": [*INFO_COMMENT,
                              "@param Item A live native queue.",
                              "@param Param_Name Selector determining the native value layout.",
                              "@param Param_Value_Size Capacity in bytes (zero for a size query).",
                              "@param Param_Value Writable aligned storage or System.Null_Address.",
                              "@param Param_Value_Size_Ret Optional writable byte count.",
                              "@return The native OpenCL status."],
}
for command in ("clRetainCommandQueue", "clReleaseCommandQueue", "clFlush", "clFinish"):
    QUEUE_DOCS[command] += ["@param Item A live native queue.", "@return The native OpenCL status."]
MEMORY_DOCS = {
    "clCreateBuffer": ["Create one owned memory reference on success.",
                       "@param On_Context The native parent context.",
                       "@param Flags Native creation flags, subject to the OpenCL contract.",
                       "@param Size Allocation size in native bytes.",
                       "@param Host_Ptr Null or host storage per the selected flags.",
                       "@param Errcode_Ret Optional writable status storage.",
                       "@return The memory handle, or null on failure."],
    "clRetainMemObject": ["Acquire one additional native memory reference on success.",
                          "@param Item A live native memory object.", "@return The native OpenCL status."],
    "clReleaseMemObject": ["Release one native memory reference.",
                           "@param Item A live native memory object.", "@return The native OpenCL status."],
    "clGetMemObjectInfo": [*INFO_COMMENT,
                          "@param Item A live native memory object.",
                          "@param Param_Name Selector determining the native value layout.",
                          "@param Param_Value_Size Capacity in bytes (zero for a size query).",
                          "@param Param_Value Writable aligned storage or System.Null_Address.",
                          "@param Param_Value_Size_Ret Optional writable byte count.",
                          "@return The native OpenCL status."],
}
for direction, access in (("Read", "Writable destination"), ("Write", "Read-only source")):
    MEMORY_DOCS[f"clEnqueue{direction}Buffer"] = [
        "Enqueue a buffer transfer under the native OpenCL lifetime rules.",
        "@param Item A live native command queue.",
        "@param Buffer A live buffer in the same native context.",
        f"@param Blocking_{direction} CL_TRUE or CL_FALSE.",
        "@param Offset Offset in buffer bytes.",
        "@param Size Number of bytes to transfer.",
        f"@param Ptr {access}; must remain valid until completion.",
        "@param Num_Events_In_Wait_List Length of the native wait list.",
        "@param Event_Wait_List Null or access to the first contiguous event handle.",
        "@param Event_Ret Optional writable event handle storage.",
        "@return The native OpenCL status.",
    ]
MEMORY_DOCS["clCreateSubBuffer"] = [
    "Create one owned sub-buffer reference on success (core 1.1). The native",
    "sub-buffer keeps its parent alive; no separate Ada retain is implied.",
    "@param Buffer A live parent buffer, not itself a sub-buffer.",
    "@param Flags Native flags; access must be compatible with the parent.",
    "@param Create_Type The layout of Create_Info, e.g. Buffer_Create_Type_Region.",
    "@param Create_Info Address of a Buffer_Region for the region create type.",
    "   Origin must be aligned to the device's CL_DEVICE_MEM_BASE_ADDR_ALIGN bits.",
    "@param Errcode_Ret Optional writable status storage.",
    "@return The sub-buffer handle, or null on failure.",
]
_WAIT_DOCS = ["@param Num_Events_In_Wait_List Length of the native wait list.",
              "@param Event_Wait_List Null or access to the first contiguous event handle.",
              "@param Event_Ret Optional writable event handle storage.",
              "@return The native OpenCL status."]
MEMORY_DOCS["clEnqueueCopyBuffer"] = [
    "Enqueue a device copy between buffers (core 1.0). Overlapping regions of",
    "one buffer are rejected natively with CL_MEM_COPY_OVERLAP.",
    "@param Item A live native command queue.",
    "@param Src_Buffer A live source buffer in the queue's context.",
    "@param Dst_Buffer A live destination buffer in the queue's context.",
    "@param Src_Offset Source byte offset.", "@param Dst_Offset Destination byte offset.",
    "@param Size Number of bytes to copy.", *_WAIT_DOCS]
MEMORY_DOCS["clEnqueueFillBuffer"] = [
    "Enqueue a repeated-pattern device fill (core 1.2). The pattern bytes are",
    "copied during the call; Offset and Size must be multiples of Pattern_Size.",
    "@param Item A live native command queue.",
    "@param Buffer A live buffer in the queue's context.",
    "@param Pattern Address of Pattern_Size read-only bytes.",
    "@param Pattern_Size One of 1, 2, 4, 8, 16, 32, 64 or 128 bytes.",
    "@param Offset Byte offset of the filled region.",
    "@param Size Number of bytes to fill.", *_WAIT_DOCS]
_RECT_DOCS = ["Origins and Region address three contiguous native size_t values each.",
              "Region is in bytes, rows and slices; zero pitches select the tight default."]
for _direction, _access in (("Read", "Writable destination"), ("Write", "Read-only source")):
    MEMORY_DOCS[f"clEnqueue{_direction}BufferRect"] = [
        f"Enqueue a rectangular buffer {_direction.lower()} (core 1.1).", *_RECT_DOCS,
        "@param Item A live native command queue.",
        "@param Buffer A live buffer in the queue's context.",
        f"@param Blocking_{_direction} CL_TRUE or CL_FALSE.",
        "@param Buffer_Origin Byte, row and slice origin within the buffer.",
        "@param Host_Origin Byte, row and slice origin within host memory.",
        "@param Region Width in bytes, height in rows and depth in slices.",
        "@param Buffer_Row_Pitch Buffer bytes per row, or zero.",
        "@param Buffer_Slice_Pitch Buffer bytes per slice, or zero.",
        "@param Host_Row_Pitch Host bytes per row, or zero.",
        "@param Host_Slice_Pitch Host bytes per slice, or zero.",
        f"@param Ptr {_access}; must remain valid until completion.", *_WAIT_DOCS]
MEMORY_DOCS["clEnqueueCopyBufferRect"] = [
    "Enqueue a rectangular device copy (core 1.1).", *_RECT_DOCS,
    "@param Item A live native command queue.",
    "@param Src_Buffer A live source buffer in the queue's context.",
    "@param Dst_Buffer A live destination buffer in the queue's context.",
    "@param Src_Origin Byte, row and slice origin within the source.",
    "@param Dst_Origin Byte, row and slice origin within the destination.",
    "@param Region Width in bytes, height in rows and depth in slices.",
    "@param Src_Row_Pitch Source bytes per row, or zero.",
    "@param Src_Slice_Pitch Source bytes per slice, or zero.",
    "@param Dst_Row_Pitch Destination bytes per row, or zero.",
    "@param Dst_Slice_Pitch Destination bytes per slice, or zero.", *_WAIT_DOCS]
MEMORY_DOCS["clEnqueueMapBuffer"] = [
    "Enqueue a buffer map (core 1.0) and return the mapped host address. A",
    "blocking map returns after the region is accessible; a nonblocking map's",
    "address must not be used until the map command completes. Access stops",
    "once a matching unmap is enqueued. The result is null on failure.",
    "@param Item A live host command queue.",
    "@param Buffer A live buffer in the queue's context.",
    "@param Blocking_Map CL_TRUE or CL_FALSE.",
    "@param Flags Map_Read, Map_Write, both, or Map_Write_Invalidate_Region alone.",
    "@param Offset Byte offset of the mapped region.",
    "@param Size Positive number of bytes to map.",
    "@param Num_Events_In_Wait_List Length of the native wait list.",
    "@param Event_Wait_List Null or access to the first contiguous event handle.",
    "@param Event_Ret Optional writable event handle storage.",
    "@param Errcode_Ret Optional writable status storage.",
    "@return The mapped host address, or System.Null_Address on failure.",
]
MEMORY_DOCS["clEnqueueMapImage"] = [
    "Enqueue an image map (core 1.0) and return the mapped host address. A",
    "blocking map returns after the region is accessible; a nonblocking map's",
    "address must not be used until the map command completes. Access stops",
    "once a matching unmap is enqueued. The result is null on failure.",
    "@param Item A live host command queue.",
    "@param Image A live image in the queue's context.",
    "@param Blocking_Map CL_TRUE or CL_FALSE.",
    "@param Flags Map_Read, Map_Write, both, or Map_Write_Invalidate_Region alone.",
    "@param Origin First of three native coordinates.",
    "@param Region First of three native extents in pixels.",
    "@param Image_Row_Pitch Required writable byte stride output.",
    "@param Image_Slice_Pitch Writable slice stride; optional for ordinary 2D images.",
    "@param Num_Events_In_Wait_List Length of the native wait list.",
    "@param Event_Wait_List Null or access to the first contiguous event handle.",
    "@param Event_Ret Optional writable event handle storage.",
    "@param Errcode_Ret Optional writable status storage.",
    "@return The mapped host address, or System.Null_Address on failure.",
]
MEMORY_DOCS["clEnqueueUnmapMemObject"] = [
    "Enqueue an unmap (core 1.0) of an address returned by a map of Memory.",
    "Success means the command was accepted, not that the unmap completed.",
    "@param Item A live host command queue.",
    "@param Memory The mapped live memory object in the queue's context.",
    "@param Mapped_Ptr The exact address returned by the matching map.", *_WAIT_DOCS]

_IMAGE_CREATE_TAIL = ["@param Host_Ptr Null, or host storage only with USE_HOST_PTR or COPY_HOST_PTR.",
                      "@param Errcode_Ret Optional writable status storage.",
                      "@return One owned image reference, or Null_Mem on failure."]
_IMAGE_LEGACY = ["@param On_Context The native parent context.",
                 "@param Flags Native memory flags; zero selects CL_MEM_READ_WRITE.",
                 "@param Format Address of one Image_Format, read during the call.",
                 "@param Image_Width Width in pixels, at least 1.",
                 "@param Image_Height Height in pixels, at least 1."]
MEMORY_DOCS["clCreateImage"] = [
    "Create an image object (core 1.2). Fails with CL_INVALID_OPERATION if no",
    "device in the context supports images; a version report is not proof.",
    "@param On_Context The native parent context.",
    "@param Flags Native memory flags; zero selects CL_MEM_READ_WRITE.",
    "@param Format Address of one Image_Format, read during the call.",
    "@param Descriptor Address of one Image_Desc; Num_Mip_Levels and Num_Samples",
    "   must be zero and Mem_Object null except for image-from-memory types.",
    *_IMAGE_CREATE_TAIL]
MEMORY_DOCS["clCreateImage2D"] = [
    "Create a 2D image (OpenCL 1.0; deprecated by 1.2 in favor of Create_Image).", *_IMAGE_LEGACY,
    "@param Image_Row_Pitch Zero when Host_Ptr is null; otherwise zero or a",
    "   multiple of the element size at least width times element size.",
    *_IMAGE_CREATE_TAIL]
MEMORY_DOCS["clCreateImage3D"] = [
    "Create a 3D image (OpenCL 1.0; deprecated by 1.2 in favor of Create_Image).", *_IMAGE_LEGACY,
    "@param Image_Depth Depth in pixels, greater than 1.",
    "@param Image_Row_Pitch Zero when Host_Ptr is null; else zero or a valid row pitch.",
    "@param Image_Slice_Pitch Zero when Host_Ptr is null; else zero or a multiple",
    "   of the row pitch at least row pitch times height.",
    *_IMAGE_CREATE_TAIL]
MEMORY_DOCS["clGetSupportedImageFormats"] = [
    "List the union of formats supported by all devices in the context for",
    "one image type and access mode (core 1.0). Presence does not prove that",
    "every device in a multi-device context supports the format. The list is",
    "empty when no device supports images.",
    "@param On_Context The native context.",
    "@param Flags Kernel access to query, e.g. CL_MEM_READ_WRITE.",
    "@param Image_Type An image Mem_Object_Type value.",
    "@param Num_Entries Capacity of Image_Formats; zero for a count query.",
    "@param Image_Formats Null, or access to the first of Num_Entries records.",
    "@param Num_Image_Formats Optional writable total count.",
    "@return The native OpenCL status."]
MEMORY_DOCS["clGetImageInfo"] = [
    "Image-specific metadata query (core 1.0). CL_IMAGE_FORMAT returns one",
    "Image_Format; the size and pitch selectors return native size_t.", *INFO_COMMENT,
    "@param Item A live native image.",
    "@param Param_Name Selector determining the native value layout.",
    "@param Param_Value_Size Capacity in bytes (zero for a size query).",
    "@param Param_Value Writable aligned storage or System.Null_Address.",
    "@param Param_Value_Size_Ret Optional writable byte count.",
    "@return The native OpenCL status."]
for _direction, _access, _pitch in (("Read", "Writable destination", ""), ("Write", "Read-only source", "Input_")):
    MEMORY_DOCS[f"clEnqueue{_direction}Image"] = [
        f"Enqueue an image {_direction.lower()} (core 1.0). Origin and Region each address",
        "three contiguous native size_t values, in pixels (and slices or layers).",
        "For a 2D image Origin (2) must be 0 and Region (2) must be 1.",
        "A blocking call returns only after host memory may be reused or read.",
        "@param Item A live host command queue in the image's context.",
        "@param Image A live image.",
        f"@param Blocking_{_direction} CL_TRUE or CL_FALSE.",
        "@param Origin Pixel origin X, Y, Z (or array index).",
        "@param Region Width, height and depth in pixels; none may be zero.",
        f"@param {_pitch}Row_Pitch Host bytes per row, or zero for width times element size.",
        f"@param {_pitch}Slice_Pitch Host bytes per slice; must be zero for 1D and 2D images.",
        f"@param Ptr {_access}; must remain valid until completion.", *_WAIT_DOCS]

_GEOMETRY = ["Each origin and Region addresses three contiguous native size_t values in",
             "pixels (and slices or layers). For a 2D image the third origin value must",
             "be 0 and Region (2) must be 1."]
MEMORY_DOCS["clEnqueueCopyImage"] = [
    "Enqueue a device copy between images (core 1.0). Both images must have",
    "exactly the same image format; overlapping regions of one image are",
    "rejected natively with CL_MEM_COPY_OVERLAP.", *_GEOMETRY,
    "@param Item A live host command queue in the images' context.",
    "@param Src_Image A live source image.", "@param Dst_Image A live destination image.",
    "@param Src_Origin Pixel origin within the source.",
    "@param Dst_Origin Pixel origin within the destination.",
    "@param Region Width, height and depth in pixels; none may be zero.", *_WAIT_DOCS]
MEMORY_DOCS["clEnqueueCopyImageToBuffer"] = [
    "Enqueue a device copy from an image to a buffer (core 1.0). Pixels are",
    "written tightly packed, width times height times depth times element size.", *_GEOMETRY,
    "@param Item A live host command queue in the objects' context.",
    "@param Src_Image A live source image.", "@param Dst_Buffer A live destination buffer.",
    "@param Src_Origin Pixel origin within the source.",
    "@param Region Width, height and depth in pixels; none may be zero.",
    "@param Dst_Offset Destination byte offset.", *_WAIT_DOCS]
MEMORY_DOCS["clEnqueueCopyBufferToImage"] = [
    "Enqueue a device copy from a buffer to an image (core 1.0). The buffer",
    "bytes are tightly packed, width times height times depth times element size.", *_GEOMETRY,
    "@param Item A live host command queue in the objects' context.",
    "@param Src_Buffer A live source buffer.", "@param Dst_Image A live destination image.",
    "@param Src_Offset Source byte offset.",
    "@param Dst_Origin Pixel origin within the destination.",
    "@param Region Width, height and depth in pixels; none may be zero.", *_WAIT_DOCS]
MEMORY_DOCS["clEnqueueFillImage"] = [
    "Enqueue a device fill of an image region with one color (core 1.2). The",
    "color is four 32-bit components in R, G, B, A order: cl_float for",
    "normalized and floating-point channel types, cl_uint for unnormalized",
    "unsigned and cl_int for unnormalized signed types (one cl_float for",
    "CL_DEPTH). It is converted to the image format by the runtime.", *_GEOMETRY,
    "@param Item A live host command queue in the image's context.",
    "@param Image A live destination image.",
    "@param Fill_Color Address of the read-only color in the representation above.",
    "@param Origin Pixel origin of the filled region.",
    "@param Region Width, height and depth in pixels; none may be zero.", *_WAIT_DOCS]

TYPE_COMMENTS = {
    "cl_channel_order": "Native image channel order, including values unknown to this binding.",
    "cl_channel_type": "Native image channel data type, including values unknown to this binding.",
    "cl_image_info": "Selector for the type and layout of image information.",
    "cl_image_format": "Image channel order and data type (core 1.0).\n"
                       "   --  @field Image_Channel_Order Native cl_channel_order value.\n"
                       "   --  @field Image_Channel_Data_Type Native cl_channel_type value.",
    "cl_image_desc": "Image type and dimensions for Create_Image (core 1.2). The pinned cl.h\n"
                     "   --  declares the final member as `buffer`, or as an anonymous union of\n"
                     "   --  `buffer` and `mem_object` (OpenCL 2.0); every form is one cl_mem.\n"
                     "   --  @field Image_Type An image Mem_Object_Type value.\n"
                     "   --  @field Image_Width Width in pixels.\n"
                     "   --  @field Image_Height Height in pixels (2D, 2D array and 3D images).\n"
                     "   --  @field Image_Depth Depth in pixels (3D images).\n"
                     "   --  @field Image_Array_Size Number of images (image arrays).\n"
                     "   --  @field Image_Row_Pitch Row pitch in bytes; zero without a host pointer.\n"
                     "   --  @field Image_Slice_Pitch Slice pitch in bytes; zero without a host pointer.\n"
                     "   --  @field Num_Mip_Levels Must be zero in core OpenCL.\n"
                     "   --  @field Num_Samples Must be zero.\n"
                     "   --  @field Mem_Object Null, or the buffer or image providing storage.",
    "cl_buffer_create_type": "Selector for the layout of sub-buffer creation information.",
    "cl_map_flags": "Full-width unsigned map flag bitfield (core 1.0).",
    "cl_buffer_region": "Sub-buffer origin and size in bytes, both native size_t (core 1.1).\n"
                        "   --  @field Origin Byte offset in the parent, aligned to the device base alignment.\n"
                        "   --  @field Size Positive byte length of the region.",
    "cl_context": "Opaque context identity. Copying this value does not retain it.",
    "intptr_t": "Native signed pointer-sized integer on the qualified GNAT/Linux ABI.",
    "cl_context_properties": "One native signed element of a context property list.",
    "cl_context_info": "Selector for the type and layout of context information.",
    "cl_command_queue": "Opaque queue identity. Copying this value does not retain it.",
    "cl_command_queue_info": "Selector for the type and layout of queue information.",
    "cl_command_queue_properties": "Full-width queue property bitfield, not a list element.",
    "cl_properties": "Unsigned cl_ulong-based property word in the pinned headers.",
    "cl_queue_properties": "Unsigned element of a command queue property list.",
    "cl_mem": "Opaque memory identity. Copying this value does not retain it.",
    "cl_event": "Opaque event identity. Copying this value does not retain it.",
    "cl_event_info": "Selector for the type and layout of event information.",
    "cl_command_type": "Full-width unsigned command identifier.",
    "cl_profiling_info": "Selector for a device timestamp returned as cl_ulong.",
    "cl_mem_flags": "Full-width unsigned memory flag bitfield.",
    "cl_mem_info": "Selector for the type and layout of memory information.",
    "cl_mem_object_type": "Native memory object kind.",
    "cl_program": "Opaque program identity. Copying this value does not retain it.",
    "cl_program_info": "Selector for the type and layout of program information.",
    "cl_program_build_info": "Selector for per-device build information.",
    "cl_build_status": "Signed compilation status, distinct from a query's return status.",
    "cl_kernel": "Opaque kernel identity. Copying this value does not retain it.",
    "cl_kernel_arg_info": "Selector for one kernel argument's metadata.",
    "cl_kernel_arg_address_qualifier": "Native argument address space.",
    "cl_kernel_arg_access_qualifier": "Native argument access qualifier.",
    "cl_kernel_arg_type_qualifier": "Full native bitfield of argument type qualifiers.",
    "cl_kernel_info": "Selector for the type and layout of kernel information.",
    "cl_kernel_work_group_info": "Selector for per-device kernel work-group information.",
    "cl_sampler": "Opaque sampler identity. Copying this value does not retain it.",
    "cl_sampler_info": "Selector for the type and layout of sampler information.",
    "cl_addressing_mode": "Treatment of out-of-range image coordinates.",
    "cl_filter_mode": "Image sampling filter.",
    "cl_device_partition_property": "One native signed element of a partition property list (core 1.2).",
    "cl_device_affinity_domain": "Full-width unsigned affinity domain bitfield (core 1.2).",
}

PROGRAM_DOCS = {
    "clCreateProgramWithSource": ["Create one owned program reference without compiling.",
                                 "Strings points to Count contiguous source pointers.",
                                 "Lengths is null or points to Count contiguous native size_t values.",
                                 "A null Lengths or zero element selects NUL-terminated input.",
                                 "Errcode_Ret is optional; keep all storage live through the call."],
    "clCreateProgramWithBinary": [
        "Create one program reference from device-specific binaries (core 1.0).",
        "Device_List, Lengths and Binaries each address Num_Devices contiguous",
        "elements in the same order. Binaries are opaque bytes, not C strings.",
        "Binary_Status is null or addresses Num_Devices writable statuses.",
        "Errcode_Ret is optional. The specification returns null on failure, but",
        "some runtimes return a live reference with an error; release it.",
        "@param On_Context The native parent context.",
        "@param Num_Devices Number of devices, at least 1.",
        "@param Device_List Access to the first of Num_Devices identities.",
        "@param Lengths Access to the first of Num_Devices native byte counts.",
        "@param Binaries Access to the first of Num_Devices binary pointers.",
        "@param Binary_Status Optional per-device load statuses.",
        "@param Errcode_Ret Optional writable status storage.",
        "@return The program handle, or null on failure."],
    "clRetainProgram": ["Acquire one native program reference on success."],
    "clReleaseProgram": ["Release one native program reference."],
    "clCompileProgram": [
        "Pair each source header with one NUL-terminated include name.",
        "With zero headers pass null for both arrays. Null notification waits.",
        "@param Item Target source program.",
        "@param Num_Devices Number of devices, zero for null Device_List.",
        "@param Device_List First borrowed device identity, or null.",
        "@param Options NUL-terminated compiler options, or null.",
        "@param Num_Input_Headers Number of elements in each header array.",
        "@param Input_Headers First source program handle, or null.",
        "@param Header_Include_Names First pointer slot, or null.",
        "@param Pfn_Notify Optional notification callback.",
        "@param User_Data Callback data; null without notification.",
        "@return Signed compilation status."],
    "clLinkProgram": [
        "Link compiled objects or libraries. Null notification waits.",
        "Check both the returned program and Errcode_Ret before claiming ownership.",
        "@param On_Context Common input context.",
        "@param Num_Devices Number of devices, zero for null Device_List.",
        "@param Device_List First borrowed context device identity, or null.",
        "@param Options NUL-terminated linker options, or null.",
        "@param Num_Input_Programs Positive number of programs to link.",
        "@param Input_Programs First handle in the ordered input array.",
        "@param Pfn_Notify Optional notification callback.",
        "@param User_Data Callback data; null without notification.",
        "@param Errcode_Ret Optional writable native status.",
        "@return The native program identity or null."],
    "clBuildProgram": ["Device_List and Options are nullable under the native contract.",
                       "A null Pfn_Notify selects synchronous compilation."],
    "clGetProgramInfo": INFO_COMMENT,
    "clGetProgramBuildInfo": INFO_COMMENT,
    "clCreateKernel": ["Create one owned kernel reference from an executable program.",
                       "Keep the read-only NUL-terminated Kernel_Name live through the call.",
                       "Errcode_Ret is nullable and receives the native creation status."],
    "clRetainKernel": ["Acquire one native kernel reference on success."],
    "clReleaseKernel": ["Release one native kernel reference."],
    "clGetKernelInfo": INFO_COMMENT,
    "clGetKernelArgInfo": ["Zero-based argument index. Metadata may be unavailable even on OpenCL 1.2.",
                           *INFO_COMMENT],
    "clGetKernelWorkGroupInfo": INFO_COMMENT,
    "clSetKernelArg": ["Zero-based index, native byte size, and address of read-only argument storage.",
                       "Pass System.Null_Address where allowed (e.g. local memory). Argument bytes",
                       "are copied during the call; the kernel does not retain memory objects."],
    "clEnqueueNDRangeKernel": ["Enqueue without waiting for completion. Geometry pointers, when",
                               "supplied, address Work_Dim contiguous native size_t values.",
                               "Offsets, local sizes, wait list and event output may be null",
                               "under the native contract. No Ada array descriptors are passed."],
    "clRetainEvent": ["Acquire one additional event reference on success (core 1.0).",
                      "@param Item A live event.", "@return The native OpenCL status."],
    "clReleaseEvent": ["Release one event reference; not cancellation (core 1.0).",
                       "@param Item An event with an owned reference.", "@return The native OpenCL status."],
    "clWaitForEvents": ["Host wait for a nonempty contiguous list of same-context events (core 1.0).",
                        "@param Num_Events Number of elements in Event_List.",
                        "@param Event_List Access to the first of Num_Events live event identities.",
                        "@return The native OpenCL status."],
    "clEnqueueMarkerWithWaitList": ["Enqueue a marker (core 1.2). A nonempty list points to its first",
                                    "contiguous event; pass zero and null for an empty list.",
                                    "Optional writable Event_Ret must not alias the wait list."],
    "clEnqueueBarrierWithWaitList": ["Enqueue a barrier (core 1.2), which also orders subsequent commands.",
                                     "Wait-list and output pointers follow the marker contract."],
}

for _command, _description in (("clGetEventInfo", "Event metadata query (core 1.0)."),
                               ("clGetEventProfilingInfo", "Event profiling query (core 1.0).")):
    PROGRAM_DOCS[_command] = [_description, *INFO_COMMENT, "@param Item A live event.",
                              "@param Param_Name Selector determining the native value layout.",
                              "@param Param_Value_Size Capacity in bytes (zero for a size query).",
                              "@param Param_Value Writable aligned storage or System.Null_Address.",
                              "@param Param_Value_Size_Ret Optional writable byte count.",
                              "@return The native OpenCL status."]
for _command in ("clEnqueueMarkerWithWaitList", "clEnqueueBarrierWithWaitList"):
    PROGRAM_DOCS[_command] += ["@param Item A live native queue.",
                               "@param Num_Events_In_Wait_List Length of the native wait list.",
                               "@param Event_Wait_List Null or access to the first contiguous event handle.",
                               "@param Event_Ret Optional writable storage for the resulting owned event.",
                               "@return The native OpenCL status."]

PROGRAM_DOCS.update({
    "clCreateUserEvent": [
        "Create one owned user event (core 1.1). Its initial execution status is",
        "CL_SUBMITTED. Errcode_Ret is optional; the result is null on failure.",
        "@param On_Context A live context.", "@param Errcode_Ret Optional writable status storage.",
        "@return One owned event reference, or Null_Event on failure."],
    "clSetUserEventStatus": [
        "Set the execution status of a user event once (core 1.1) to CL_COMPLETE or",
        "a negative error value, which terminates commands waiting on it. Set waited-on",
        "user events before releasing any non-event OpenCL object.",
        "@param Item A live user event.", "@param Execution_Status CL_COMPLETE or negative.",
        "@return The native OpenCL status."],
    "clCreateSampler": [
        "Create one owned sampler reference on success (core 1.0). Deprecated in",
        "OpenCL 2.0, which is not removal: it remains the OpenCL 1.2 constructor.",
        "@param On_Context The native parent context.",
        "@param Normalized_Coords CL_TRUE or CL_FALSE.",
        "@param Addressing One of the Address_* values.",
        "@param Filtering Filter_Nearest or Filter_Linear.",
        "@param Errcode_Ret Optional writable status storage.",
        "@return The sampler handle, or null on failure."],
    "clRetainSampler": ["Acquire one additional sampler reference on success (core 1.0).",
                        "@param Item A live sampler.", "@return The native OpenCL status."],
    "clReleaseSampler": ["Release one sampler reference (core 1.0).",
                         "@param Item A sampler with an owned reference.", "@return The native OpenCL status."],
    "clGetSamplerInfo": ["Sampler metadata query (core 1.0).", *INFO_COMMENT,
                         "@param Item A live sampler.",
                         "@param Param_Name Selector determining the native value layout.",
                         "@param Param_Value_Size Capacity in bytes (zero for a size query).",
                         "@param Param_Value Writable aligned storage or System.Null_Address.",
                         "@param Param_Value_Size_Ret Optional writable byte count.",
                         "@return The native OpenCL status."],
})

PROGRAM_DOCS.update({
    "clCreateSubDevices": [
        "Partition a device (core 1.2). Pass zero and null Out_Devices for a count",
        "query. A creating call supplies at least as many elements as the count and",
        "yields one owned reference per sub-device.",
        "@param In_Device The device to partition; it may itself be a sub-device.",
        "@param Properties Access to the first word of the zero-terminated list. A",
        "   by-counts list also ends its counts with Device_Partition_By_Counts_List_End.",
        "@param Num_Devices Capacity of Out_Devices.",
        "@param Out_Devices Null, or access to the first of Num_Devices identities.",
        "@param Num_Devices_Ret Optional writable sub-device count.",
        "@return The native OpenCL status."],
    "clRetainDevice": [
        "Acquire one reference to a sub-device (core 1.2). A root device's count is",
        "unchanged and the call still succeeds.",
        "@param Item A live device.", "@return The native OpenCL status."],
    "clReleaseDevice": [
        "Release one owned sub-device reference (core 1.2). A root device's count is",
        "unchanged. Releasing a reference that was not obtained is undefined.",
        "@param Item A sub-device with an owned reference.", "@return The native OpenCL status."],
})


def raw(registry, pins):
    for kind, selected, definitions in (("type", policy.TYPES, registry.types),
                                         ("constant", policy.CONSTANTS, registry.constants),
                                         ("command", policy.COMMANDS, registry.commands)):
        missing = sorted(selected.keys() - definitions.keys())
        if missing:
            raise RegistryError(f"missing selected {kind}: {', '.join(missing)}")

    for name in policy.COMMANDS:
        needed = set(commands.dependencies(registry, registry.commands[name]))
        missing = sorted(needed - policy.TYPES.keys())
        if missing:
            raise RegistryError(f"{name}: select Ada mappings for {', '.join(missing)}")
    for name, (_, c_type) in policy.CONSTANTS.items():
        if c_type not in policy.TYPES:
            raise RegistryError(f"{name}: select Ada mapping for {c_type}")
    if policy.POINTER_RESULTS - policy.COMMANDS.keys():
        raise RegistryError("address result selected for an unselected command")
    if policy.NULL_HANDLES.keys() - policy.TYPES.keys():
        raise RegistryError("null handle selected without an Ada type mapping")
    if policy.PROPERTY_KEYS.keys() - policy.CONSTANTS.keys():
        raise RegistryError("property key selected without its registry constant")

    ns = Namespace()
    for fixed in ("OpenCL", "Raw", "Interfaces", "System"):
        ns.claim(f"scaffolding {fixed}", override=fixed)
    names = {n: ns.claim(n, override=ada) for n, ada in policy.TYPES.items()}
    nulls = {n: ns.claim(f"null {n}", override=ada) for n, ada in policy.NULL_HANDLES.items()}
    representations, required = {}, set()
    for name in names:
        representation, chain = resolve(registry, name)
        representations[name] = representation, chain
        required.update(chain[:-1])
    selected_callbacks = {}
    callbacks = {}
    for name in policy.COMMANDS:
        for param in registry.commands[name].parameters:
            required.update(dep for dep in type_references(param.type) if dep in {"void", "char", "unsigned char"})
            if param.type.kind != "callback":
                continue
            key = (name, param.name)
            if key not in policy.CALLBACKS:
                raise RegistryError(f"{name}: select an Ada callback name for {param.name}")
            ada = policy.CALLBACKS[key]
            if ada not in callbacks:
                ns.claim(f"callback {name}.{param.name}", override=ada)
                callbacks[ada] = param.type
            elif callbacks[ada].callback != param.type.callback:
                raise RegistryError(f"{name}: conflicting declarations for callback {ada}")
            selected_callbacks[key] = ada
    if selected_callbacks.keys() != policy.CALLBACKS.keys():
        raise RegistryError("stale callback naming entries")

    lines = ["--  SPDX-License-Identifier: Apache-2.0",
             "--  Registry definitions copyright 2013-2026 The Khronos Group Inc.",
             "--  C header definitions copyright (c) 2008-2026 The Khronos Group Inc.",
             "--  Generated Ada adaptation; do not edit. See docs/provenance.md.",
             "--  Regenerate with: python3 tools/generate_bindings.py"]
    for key, repository in (("registry", "OpenCL-Docs"), ("headers", "OpenCL-Headers")):
        pin = pins[key]
        lines.append(f"--  {repository} {pin['release']} ({pin['commit']})")
    lines += ["", "with Interfaces;", "with Interfaces.C;", "with System;", "", "package OpenCL.Raw is",
              f'   pragma Linker_Options ("{target.LOADER}");', ""]

    def selected_parents(name):
        representation, chain = representations[name]
        if isinstance(representation, VersionRecord):
            if representation.scalar not in names:
                raise RegistryError(f"{name}: select Ada mapping for {representation.scalar}")
            return (representation.scalar,)
        if isinstance(representation, SizeRecord):
            if "size_t" not in names:
                raise RegistryError(f"{name}: select Ada mapping for size_t")
            return ("size_t",)
        if isinstance(representation, FieldRecord):
            missing = sorted({c_type for _, _, c_type in representation.members} - names.keys())
            if missing:
                raise RegistryError(f"{name}: select Ada mappings for {', '.join(missing)}")
            return tuple(dict.fromkeys(c_type for _, _, c_type in representation.members))
        return tuple(dep for dep in chain[:-1] if dep in names)

    private = []
    conventions = []
    seen_tags = set()
    handles = False
    for name in order(names, selected_parents):
        ada = names[name]
        representation, _ = representations[name]
        if isinstance(representation, (Scalar, NativeInteger, NativeFloat)):
            # Use distinct Ada integer types for semantic checking, even when
            # different C typedef names share a representation. Inherit the
            # qualified fixed-width layout or the compiler's native C layout.
            if name in nulls:
                raise RegistryError(f"{name}: null handle selected for a non-handle type")
            if handles:
                lines.append("")
                handles = False
            parent = representation.ada_parent
            if isinstance(representation, NativeInteger) and (not representation.signed_pointer or name == "intptr_t"):
                declaration = f"subtype {ada} is {parent};"
            else:
                if isinstance(representation, NativeInteger):
                    parent = names.get("intptr_t", parent)
                declaration = f"type {ada} is new {parent};"
            lines.append(f"   {declaration}")
        elif isinstance(representation, VersionRecord):
            if name in nulls:
                raise RegistryError(f"{name}: null handle selected for a record type")
            handles = False
            lines += ["", f"   type {ada} is record",
                      f"      Version : {names[representation.scalar]};",
                      f"      Name    : Interfaces.C.char_array (0 .. {representation.name_size - 1});",
                      "   end record with Convention => C;",
                      "   --  Native version and inline NUL-terminated C name buffer."]
        elif isinstance(representation, SizeRecord):
            if name in nulls:
                raise RegistryError(f"{name}: null handle selected for a record type")
            handles = False
            fields = Namespace()
            members = [fields.claim(field, candidate=field) for field in representation.fields]
            width = max(len(member) for member in members)
            lines += ["", f"   type {ada} is record",
                      *(f"      {member:<{width}} : {names['size_t']};" for member in members),
                      "   end record with Convention => C;"]
        elif isinstance(representation, FieldRecord):
            if name in nulls:
                raise RegistryError(f"{name}: null handle selected for a record type")
            handles = False
            fields = Namespace()
            members = [(fields.claim(key, candidate=key, override=override), names[c_type])
                       for key, override, c_type in representation.members]
            width = max(len(member) for member, _ in members)
            # A handle member's full view is private; the aspect would freeze
            # the record first, so give its C convention in the private part.
            deferred = any(c_type in policy.NULL_HANDLES for _, _, c_type in representation.members)
            lines += ["", f"   type {ada} is record",
                      *(f"      {member:<{width}} : {typ};" for member, typ in members),
                      "   end record;" if deferred else "   end record with Convention => C;"]
            if deferred:
                conventions.append(f"   pragma Convention (C, {ada});")
        else:
            if representation.target in seen_tags:
                raise RegistryError(f"{name}: selected handles must have distinct C struct tags")
            seen_tags.add(representation.target)
            if not handles:
                lines.append("")
                handles = True
            lines.append(f"   type {ada} is private;")
            private.append(f"   type {ada} is new {target.ADDRESS};")
        if name in TYPE_COMMENTS:
            lines.append(f"   --  {TYPE_COMMENTS[name]}")
    for name, null in nulls.items():
        ada = names[name]
        lines.append(f"   {null} : constant {ada};")
        if name == "cl_context":
            lines.append("   --  No native context identity.")
        elif name == "cl_command_queue":
            lines.append("   --  No native queue identity.")
        elif name in ("cl_mem", "cl_event"):
            lines.append("   --  No native memory or event identity.")
        elif name == "cl_program":
            lines.append("   --  No native program identity.")
        elif name == "cl_kernel":
            lines.append("   --  No native kernel identity.")
        elif name == "cl_sampler":
            lines.append("   --  No native sampler identity.")
        private.append(f"   {null} : constant {ada} := {ada} (System.Null_Address);")

    emitted = {"type": names, "enum": {}, "command": {}}
    lines.append("")
    for name, (spelling, c_type) in policy.CONSTANTS.items():
        ada = ns.claim(name, override=spelling)
        scalar, _ = representations[c_type]
        if isinstance(scalar, NativeInteger) and scalar.signed_pointer:
            # Conservatively restrict literals to the signed minimum width of
            # the target profiles; the Ada compiler checks the actual range.
            scalar = Scalar(32, True)
        if not isinstance(scalar, Scalar):
            raise RegistryError(f"{name}: constant requires an integer type")
        value = literal(registry.constants[name], registry.constants, bits=scalar.bits, signed=scalar.signed)
        lines.append(f"   {ada} : constant {names[c_type]} := {value};")
        if name.startswith(("CL_CONTEXT_", "CL_QUEUE_")) or name in {
            "CL_INVALID_CONTEXT", "CL_INVALID_PROPERTY", "CL_INVALID_DEVICE_TYPE",
            "CL_INVALID_OPERATION", "CL_OUT_OF_RESOURCES", "CL_OUT_OF_HOST_MEMORY",
            "CL_INVALID_COMMAND_QUEUE", "CL_INVALID_QUEUE_PROPERTIES",
        }:
            lines.append(f"   --  Khronos {name}.")
        emitted["enum"][name] = ada

    for name, (spelling, c_type) in policy.PROPERTY_KEYS.items():
        ada = ns.claim(f"property key {name}", override=spelling)
        scalar, _ = representations[c_type]
        if not isinstance(scalar, Scalar) or scalar.signed:
            raise RegistryError(f"{name}: expected an unsigned fixed-width property key type")
        value = literal(registry.constants[name], registry.constants, bits=scalar.bits, signed=False)
        lines.append(f"   {ada} : constant {names[c_type]} := {value};")
        lines.append(f"   --  Khronos {name} as a property-list key.")

    selected = [(cmd, arg) for cmd, arg in policy.SOURCE_PARAMETERS if cmd in policy.COMMANDS]
    if selected:
        for cmd, arg in selected:
            if not any(p.name == arg for p in registry.commands[cmd].parameters):
                raise RegistryError(f"missing selected source pointer parameter: {cmd}.{arg}")
        source_pointer = ns.claim("source pointer element", override=policy.SOURCE_POINTER)
        lines += ["", f"   type {source_pointer} is access constant Interfaces.C.char",
                  "     with Convention => C;",
                  "   --  A thin pointer to read-only source bytes. The native pointer slots",
                  "   --  themselves are not const in the pinned declaration."]

    if policy.BINARY_PARAMETER[0] in policy.COMMANDS:
        if not any(p.name == policy.BINARY_PARAMETER[1]
                   for p in registry.commands[policy.BINARY_PARAMETER[0]].parameters):
            raise RegistryError("missing selected binary pointer parameter")
        binary_pointer = ns.claim("binary pointer element", override=policy.BINARY_POINTER)
        lines += ["", f"   type {binary_pointer} is access constant Interfaces.C.unsigned_char",
                  "     with Convention => C;",
                  "   --  A thin pointer to read-only opaque binary bytes. The native",
                  "   --  pointer slots themselves are not const in the pinned declaration."]

    for ada, decl in callbacks.items():
        lines.append("")
        lines.extend(commands.callback(registry, decl, ada, names))
        if ada == "Program_Notify":
            lines += ["   --  Nullable C build notification. Keep the callback and User_Data",
                      "   --  valid through notification; contain Ada exceptions before returning to C."]
        else:
            lines += ["   --  Nullable C callback; the runtime may invoke it asynchronously.",
                  "   --  Keep the callback and User_Data valid for the context lifetime.",
                  "   --  A release need not destroy the context. Contain all Ada exceptions",
                  "   --  before returning to C. Nested callbacks/trampolines are not qualified."]

    if {cmd for cmd, _ in policy.PARAM_NAMES} - policy.COMMANDS.keys():
        raise RegistryError("parameter naming override for an unselected command")
    for name, spelling in policy.COMMANDS.items():
        ada = ns.claim(name, override=spelling)
        lines.append("")
        lines.extend(f"   --  {line}" for line in COMMENTS.get(name, ()))
        lines.extend(commands.emit(registry, registry.commands[name], ada, names, policy.PARAM_NAMES,
                                   selected_callbacks))
        lines.extend(f"   --  {line}" for line in QUEUE_DOCS.get(name, ()))
        lines.extend(f"   --  {line}" for line in MEMORY_DOCS.get(name, ()))
        lines.extend(f"   --  {line}" for line in PROGRAM_DOCS.get(name, ()))
        emitted["command"][name] = ada
    lines += ["", "private", *private, *conventions, "end OpenCL.Raw;", ""]
    return "\n".join(lines), emitted, required