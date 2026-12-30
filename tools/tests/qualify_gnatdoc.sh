#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# GNATdoc is a development tool, not a crate dependency.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
if [ "$#" -eq 0 ]; then
    out=$(mktemp -d)
    trap 'rm -rf "$out"' EXIT
elif [ "$#" -eq 1 ]; then
    # Preserve the exact qualified output for the website build. Never reuse
    # an existing directory: stale package pages could mask a regression.
    mkdir -- "$1"
    out=$(CDPATH='' cd -- "$1" && pwd)
else
    echo "usage: $0 [new-output-directory]" >&2
    exit 2
fi
cd "$root"
# GNATdoc 26 prints its version on stderr and exits 1 for --version.
# The Alire binary release also appends an eight-digit build date.
version=$(alr -n exec -- "${GNATDOC:-gnatdoc}" --version 2>&1 || :)
printf '%s\n' "$version" | grep -Exq 'GNATdoc 26\.0\.0( \([0-9]{8}\))?' || {
    printf 'Unexpected GNATdoc: %s\n' "$version" >&2
    exit 1
}
alr -n exec -- "${GNATDOC:-gnatdoc}" -P "$root/opencl_ada.gpr" \
    -XOPENCL_API_REFERENCE=canonical \
    --style=trailing --generate=public --backend=html --warnings --output-dir "$out"
test -s "$out/index.html"
page=$(grep -ilF '<h1>OpenCL.Buffers</h1>' "$out"/*.html)
test -n "$page"
for entity in Default_Max_Transfer_Bytes Byte_Array Associated_Context Reference_Count Object_Type Write Read Close; do
    grep -Fqi "$entity" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes the managed buffer API'
for entity in Copy Fill Command_State Command_Step Command_Result Completion_Unknown Enqueue_Status Finish_Status; do
    grep -Eiq ">$entity<" "$page"
done
for phrase in 'never emulated' 'Overlap is detected only' 'clFinish'; do
    grep -Fqi "$phrase" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes synchronous buffer copy and fill'
page=$(grep -ilF '<h1>OpenCL.Buffers.Mapping</h1>' "$out"/*.html)
test -n "$page"
for entity in Mapped_Region Map Is_Mapped Length Access_Mode Read Write Unmap Synchronize Close \
              Map_Mode Region_State Map_Result Unmap_Result Synchronization_Result Cleanup_Result; do
    grep -Eiq ">$entity<" "$page"
done
for phrase in 'FINALIZATION MAY BLOCK INDEFINITELY' 'never resubmitted' 'immediately' 'deliberately abandoned'; do
    grep -Fqi "$phrase" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes managed buffer mapping'
page=$(grep -ilF '<h1>OpenCL.Images</h1>' "$out"/*.html)
test -n "$page"
for entity in Image Create_2D Close Is_Open Borrow Width Height Format Element_Size Reference_Count \
              Associated_Context Supports_Images Max_2D_Size Supported_Formats Managed_Format \
              Managed_Element_Size Write Read Transfer_Result Transfer_Step; do
    grep -Eiq ">$entity<" "$page"
done
for phrase in 'optional device capability' 'not proof' 'may have modified' 'No other constructor is ever tried'; do
    grep -Fqi "$phrase" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes managed images and the capability contract'
page=$(grep -ilF '<h1>OpenCL.Images.Operations</h1>' "$out"/*.html)
test -n "$page"
for entity in Color_Channel Unsigned_Color Float_Color Command_State Command_Step Command_Result Copy Fill \
              Copy_To_Buffer Copy_From_Buffer; do
    grep -Eiq ">$entity<" "$page"
done
for phrase in 'Completion_Unknown' 'can block indefinitely' 'out-of-order' 'cl_uint4' 'cl_float4' 'No host staging'; do
    grep -Fqi "$phrase" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes managed image operations and the completion contract'
page=$(grep -ilF '<h1>OpenCL.Samplers</h1>' "$out"/*.html)
test -n "$page"
for entity in Sampler Addressing Filtering Create Close Is_Open Borrow Reference_Count Associated_Context \
              Normalized_Coordinates Addressing_Mode Filter_Mode Mirrored_Repeat; do
    grep -Eiq ">$entity<" "$page"
done
for phrase in 'deprecated in 2.0' 'CL_INVALID_OPERATION' 'rejected locally' 'Inconsistent_Response'; do
    grep -Fqi "$phrase" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes managed samplers'
for package in OpenCL.Discovery.Versions OpenCL.Discovery.Platforms OpenCL.Discovery.Devices; do
    page=$(grep -ilF "<h1>$package</h1>" "$out"/*.html)
    case "$package" in
        OpenCL.Discovery.Versions) entities='Decode Compare Meets_Minimum Comparison Complete_Comparison Requirement_Result Report Inventory Find Image' ;;
        OpenCL.Discovery.Platforms) entities='Runtime_Version Extension_Inventory' ;;
        OpenCL.Discovery.Devices) entities='Runtime_Version Extension_Inventory Compiler_Available OpenCL_C_Version OpenCL_C_Versions OpenCL_C_Features' ;;
    esac
    for entity in $entities; do
        grep -Eiq ">$entity<" "$page"
    done
done
printf '%s\n' 'PASS: GNATdoc public HTML includes structured versions and capability inventories'
page=$(grep -ilF '<h1>OpenCL.Programs</h1>' "$out"/*.html)
test -n "$page"
for entity in Create_From_Source Close Is_Open Is_Failed_Link Borrow Associated_Context Reference_Count Number_Of_Devices \
              Associated_Devices Build Build_Status Build_Options Build_Log Default_Max_Source_Bytes Build_Limits; do
    grep -Eiq ">$entity<" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes the managed program API'
page=$(grep -ilF '<h1>OpenCL.Kernels</h1>' "$out"/*.html)
test -n "$page"
for entity in Kernel Create Close Is_Open Borrow Default_Max_Name_Bytes Function_Name Number_Of_Arguments \
              Reference_Count Associated_Context Associated_Program Attributes Work_Group_Dimensions Work_Group_Size \
              Compile_Work_Group_Size Local_Memory_Size Preferred_Work_Group_Size_Multiple Private_Memory_Size; do
    grep -Eiq ">$entity<" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes the managed kernel API'
for entity in Argument_Index Scalar_Representation Binding_State Argument_Limits Assignment_Result \
              Set_Argument Set_Local_Argument Argument_State Number_Of_Assigned_Arguments Arguments_Ready \
              Bound_Local_Memory_Bytes Has_Pending_Cleanup Retry_Cleanup Sampler_Identities Bound_Samplers; do
    grep -Eiq ">$entity<" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes the managed argument API'
page=$(grep -ilF '<h1>OpenCL.Execution</h1>' "$out"/*.html)
test -n "$page"
for entity in Run Work_Size Work_Vector No_Geometry Limits Default_Limits Execution_State \
              Validation_Step Execution_Result Local_Memory_Report Byte_Observation Capacity_Decision; do
    grep -Eiq ">$entity<" "$page"
done
page=$(grep -ilF '<h1>OpenCL.Discovery.Devices</h1>' "$out"/*.html)
for entity in Local_Memory_Size Address_Bits Double_Precision Supports_Out_Of_Order; do
    grep -Eiq ">$entity<" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes execution and device capabilities'
page=$(grep -ilF '<h1>OpenCL.Events</h1>' "$out"/*.html)
test -n "$page"
for entity in Event Identity Borrow Close Is_Open Dependencies No_Dependencies Default_Max_Events Limits \
              Associated_Context Associated_Queue Command_Type Execution_Status Reference_Count \
              Execution_Observation Wait Enqueue_Marker Enqueue_Barrier Profiling Timestamp; do
    grep -Eiq ">$entity<" "$page"
done
page=$(grep -ilF '<h1>OpenCL.Events.Borrowing</h1>' "$out"/*.html)
for entity in Borrow View; do
    grep -Eiq ">$entity<" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes managed events and the borrowing bridge'
page=$(grep -ilF '<h1>OpenCL.Events.Execution</h1>' "$out"/*.html)
test -n "$page"
for entity in Enqueue Submission_State Preflight_Phase Submission_Result Accepted_Without_Event Failure_With_Event \
              Metadata_Failed Acquisition Dependency_Budget Launch_Budget Sampler_Retention Sampler_Cleanup; do
    grep -Fqi "$entity" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes asynchronous NDRange execution'
page=$(grep -ilF '<h1>OpenCL.Events.Transfers</h1>' "$out"/*.html)
test -n "$page"
for entity in Transfer Direction Transfer_State Limits Default_Limits Default_Max_Staging_Bytes Submission_State \
              Preflight_Phase Submission_Result Observation Completion_Result Cleanup_Result Status_Report \
              Enqueue_Write Enqueue_Read Is_Open State Status Borrow Poll Wait Synchronize Copy_Result Close; do
    grep -Eiq ">$entity<" "$page"
done
for phrase in 'not zero-copy' 'MAY BLOCK INDEFINITELY' 'abandoned' 'Queue_Finished' 'Cleanup_Debt' 'Needs_Sync' 'Failed_Needs_Sync' 'host synchronization point'; do
    grep -Fqi "$phrase" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes managed nonblocking transfers and lifetime contract'
page=$(grep -ilF '<h1>OpenCL.Events.User_Events</h1>' "$out"/*.html)
test -n "$page"
for entity in User_Event Signal_State Finalization_Status Create Is_Open Borrow State Execution_Status Complete Fail Close; do
    grep -Eiq ">$entity<" "$page"
done
for phrase in 'PENDING USER EVENTS RESTRICT RELEASE' 'FINALIZATION TRIES TO FAIL AN UNSIGNALED EVENT' 'deliberately abandoned' \
              'not a host synchronization point'; do
    grep -Fqi "$phrase" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes managed user events and their release restriction'
page=$(grep -ilF '<h1>OpenCL.Programs.Binaries</h1>' "$out"/*.html)
test -n "$page"
for entity in Binary_Limits Binary_Sizes Binary_Size Binary_Type Binary_Class Export_Binary Export_State Export_Result \
              Create_From_Binary Creation_State Creation_Result Default_Max_Binary_Bytes Default_Max_Total_Bytes; do
    grep -Eiq ">$entity<" "$page"
done
for phrase in 'BINARIES ARE NOT PORTABLE' 'opaque' 'released exactly once'; do
    grep -Fqi "$phrase" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes managed program binaries and their portability limit'
page=$(grep -ilF '<h1>OpenCL.Programs.Compilation</h1>' "$out"/*.html)
test -n "$page"
for entity in Header Header_List Input Program_List Output_Kind Limits Compile Link; do
    grep -Eiq ">$entity<" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes managed separate compilation and linking'

page=$(grep -ilF '<h1>OpenCL.Images.Mapping</h1>' "$out"/*.html)
test -n "$page"
for entity in Mapped_Region Map Is_Mapped State Access_Mode Status Width Height Element_Size Row_Pitch \
              Read Write Unmap Synchronize Close; do
    grep -Eiq ">$entity<" "$page"
done
for phrase in 'Mapped_Inaccessible' 'Max_Span_Bytes' 'FINALIZATION MAY BLOCK INDEFINITELY'; do
    grep -Fqi "$phrase" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes pitched managed image mapping'

page=$(grep -ilF '<h1>OpenCL.Kernels.Argument_Info</h1>' "$out"/*.html)
test -n "$page"
for entity in Argument_Name Argument_Type_Name Address_Qualifier Access_Qualifier Type_Qualifiers \
              Is_Unavailable Address_Info Access_Info Type_Info; do
    grep -Eiq ">$entity<" "$page"
done
for phrase in 'Observational only' 'cl-kernel-arg-info' 'CL_KERNEL_ARG_INFO_NOT_AVAILABLE'; do
    grep -Fqi "$phrase" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes optional kernel argument metadata'

page=$(grep -ilF '<h1>OpenCL.Devices.Partitioning</h1>' "$out"/*.html)
test -n "$page"
for entity in Sub_Devices Compute_Unit_Counts Limits Partition_Stage Partition_Result Partition_Equally \
              Partition_By_Counts Partition_By_Affinity_Domain Retain Close Is_Open Length Held_References \
              Borrow Borrow_All; do
    grep -Eiq ">$entity<" "$page"
done
for phrase in 'never releases an identity it did not acquire' 'PENDING USER EVENTS RESTRICT RELEASE' \
              'ONE RELEASE PASS'; do
    grep -Fqi "$phrase" "$page"
done
page=$(grep -ilF '<h1>OpenCL.Discovery.Devices</h1>' "$out"/*.html)
test -n "$page"
for entity in Parent Lineage Max_Sub_Devices Partition_Properties Partition_Affinity_Domains Partition_Type \
              Reference_Count Affinity_Domain Partition_Property; do
    grep -Eiq ">$entity<" "$page"
done
printf '%s\n' 'PASS: GNATdoc public HTML includes device partitioning and managed sub-device ownership'
