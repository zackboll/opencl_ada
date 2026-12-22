--  SPDX-License-Identifier: Apache-2.0

private with Ada.Finalization;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery;
with OpenCL.Raw;
with OpenCL.Results;

package OpenCL.Images is
   --  Ownership of one native two-dimensional image reference, image
   --  capability and format discovery, and bounded blocking transfers of
   --  tightly packed rectangular regions.
   --
   --  Image support is an optional device capability. It is not implied by
   --  any OpenCL version report, including 3.x, nor by the presence of image
   --  constants or entry points: query Supports_Images and Supported_Formats.
   --  Callers must synchronize use of an owner with its creation, closure and
   --  finalization, and overlapping access to host storage.

   type Image is limited private;
   --  Starts empty and cannot be copied. Finalization attempts one best-effort
   --  release if open, suppressing failures and exceptions. No queue is used.

   type Kernel_Access is (Read_Write, Read_Only, Write_Only);
   --  Kernel access only; none of these modes restricts host reads or writes.
   --  @enum Read_Write Kernels may read and write the image (CL_MEM_READ_WRITE).
   --  @enum Read_Only Kernels may only read the image (CL_MEM_READ_ONLY).
   --  @enum Write_Only Kernels may only write the image (CL_MEM_WRITE_ONLY).

   type Image_Type is (Image_1D, Image_1D_Buffer, Image_1D_Array, Image_2D, Image_2D_Array, Image_3D);
   --  Image type for a format query. Only Image_2D is created by this package.
   --  The 1D and array types are OpenCL 1.2 values.
   --  @enum Image_1D CL_MEM_OBJECT_IMAGE1D.
   --  @enum Image_1D_Buffer CL_MEM_OBJECT_IMAGE1D_BUFFER.
   --  @enum Image_1D_Array CL_MEM_OBJECT_IMAGE1D_ARRAY.
   --  @enum Image_2D CL_MEM_OBJECT_IMAGE2D.
   --  @enum Image_2D_Array CL_MEM_OBJECT_IMAGE2D_ARRAY.
   --  @enum Image_3D CL_MEM_OBJECT_IMAGE3D.

   subtype Channel_Order is Raw.Channel_Order;
   --  Full native channel order, including values unknown to this binding.
   subtype Channel_Type is Raw.Channel_Type;
   --  Full native channel data type, including values unknown to this binding.

   type Image_Format is record
      Order     : Channel_Order := 0;
      Data_Type : Channel_Type := 0;
   end record;
   --  A native image format with its exact numeric identity. The presence of
   --  a value among the OpenCL constants does not mean that it is supported.
   --  @field Order Native cl_channel_order.
   --  @field Data_Type Native cl_channel_type.

   type Format_List is array (Positive range <>) of Image_Format;
   --  Formats in native enumeration order.

   package Format_Lists is new Results.Sequences (Image_Format, Format_List);
   --  Results carrying a possibly empty format list.
   package Formats is new Results.Scalars (Image_Format);
   --  Results carrying one native image format.
   package Sizes is new Results.Scalars (Discovery.Native_Size);
   --  Results carrying a full native size_t.
   package Counts is new Results.Scalars (Discovery.Count);
   --  Results carrying a full native count.
   package Flags is new Results.Scalars (Boolean);
   --  Results carrying a validated OpenCL Boolean.
   subtype Context_Identity is Command_Queues.Context_Identity;
   --  Borrowed native context identity. Keep the issuing image open while
   --  using it. Equality compares native identities, not Ada owners.
   package Context_Identities is new Results.Scalars (Context_Identity);
   --  Results carrying a borrowed context identity.

   type Extent_2D is record
      Width  : Discovery.Native_Size := 0;
      Height : Discovery.Native_Size := 0;
   end record;
   --  Two-dimensional size in pixels.
   --  @field Width Pixels per row.
   --  @field Height Rows.
   package Extents is new Results.Scalars (Extent_2D);
   --  Results carrying a two-dimensional size.

   --  Capability and format discovery ----------------------------------------

   function Supports_Images (Item : Discovery.Device; Budget : Discovery.Limits := Discovery.Default_Limits)
                             return Flags.Result;
   --  Query CL_DEVICE_IMAGE_SUPPORT (core 1.0). Any cl_bool other than
   --  CL_FALSE or CL_TRUE is an inconsistent response.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound.
   --  @return Whether the device supports images, or a failure.

   function Max_2D_Size (Item : Discovery.Device; Budget : Discovery.Limits := Discovery.Default_Limits)
                         return Extents.Result;
   --  Query CL_DEVICE_IMAGE2D_MAX_WIDTH and CL_DEVICE_IMAGE2D_MAX_HEIGHT. The
   --  values are meaningful only when Supports_Images returns True.
   --  @param Item A borrowed device identity.
   --  @param Budget Information byte bound for each query.
   --  @return The native maximum 2D width and height, or a failure.

   function Supported_Formats
     (On_Context : Contexts.Context; Kind : Image_Type; Mode : Kernel_Access;
      Budget : Discovery.Limits := Discovery.Default_Limits) return Format_Lists.Result;
   --  Enumerate with clGetSupportedImageFormats (core 1.0). The result is the
   --  union over all devices in the context, so a listed format is not proof
   --  that every device of a multi-device context supports it. An empty list
   --  (for example, when no device supports images) is a success. Unknown
   --  channel values are preserved. If the list grows between the count and
   --  fill calls, the query is retried with the new count within
   --  Budget.Max_Attempts, then reported as Retry_Exhausted. If it shrinks,
   --  the validated written prefix of the new count is returned without
   --  another retry. Storage is bounded by Budget.Max_Information_Bytes.
   --  @param On_Context An open context owner.
   --  @param Kind Image type to query.
   --  @param Mode Kernel access to query.
   --  @param Budget Bounds the native list bytes and fill attempts.
   --  @return The formats in native order, or a failure.

   --  Managed transfer format policy -----------------------------------------

   type Managed_Format is (R_Unsigned_Int8, RGBA_Unsigned_Int8, RGBA_Unorm_Int8, RGBA_Float32);
   --  Reviewed formats with an unambiguous, unpadded host byte layout. A
   --  runtime need not support any of them; check Supported_Formats.
   --  @enum R_Unsigned_Int8 CL_R, CL_UNSIGNED_INT8: one byte per pixel.
   --  @enum RGBA_Unsigned_Int8 CL_RGBA, CL_UNSIGNED_INT8: four bytes, R G B A.
   --  @enum RGBA_Unorm_Int8 CL_RGBA, CL_UNORM_INT8: four bytes, R G B A.
   --  @enum RGBA_Float32 CL_RGBA, CL_FLOAT: sixteen bytes, four native floats.

   function To_Format (Kind : Managed_Format) return Image_Format;
   --  Native identity of a reviewed managed format.
   --  @param Kind A reviewed managed format.
   --  @return Its exact native channel order and data type.

   function Managed_Element_Size (Format : Image_Format) return Discovery.Native_Size;
   --  Expected bytes per pixel under the managed policy. Packed, padded and
   --  all other formats, known or not, are not sized here and return zero.
   --  @param Format A native image format.
   --  @return Bytes per pixel, or zero when managed transfers are unsupported.

   --  Ownership --------------------------------------------------------------

   procedure Create_2D
     (Owner : in out Image; On_Context : Contexts.Context; Format : Image_Format;
      Width, Height : Discovery.Native_Size; Mode : Kernel_Access; Result : out Results.Outcome);
   --  Create an ordinary 2D image with clCreateImage (core 1.2), which the
   --  loader and runtime must provide. No other constructor is ever tried.
   --  Passes a null host pointer, no host-memory flags, no buffer or image
   --  association, zero pitches and no mipmaps or samples. The native image
   --  keeps its context alive; no extra context retain or link to the Ada
   --  context owner is held.
   --  @param Owner Must be empty; acquires one reference only on validated success.
   --  @param On_Context Explicit open context owner, required only during Create_2D.
   --  @param Format Any native format; the runtime decides whether it is supported.
   --  @param Width Positive width in pixels; device maxima are checked natively.
   --  @param Height Positive height in pixels; device maxima are checked natively.
   --  @param Mode Kernel access qualifier.
   --  @param Result Outcome with the exact runtime status on native failure.

   procedure Close (Owner : in out Image; Result : out Results.Outcome);
   --  Closing an empty owner makes no native call. No Flush or Finish is issued.
   --  @param Owner Image owner; remains open if native release fails, for retry.
   --  @param Result Outcome with the exact runtime status on native failure.

   function Is_Open (Owner : Image) return Boolean;
   --  Inspect only the Ada owner's state.
   --  @param Owner The image owner.
   --  @return Whether Owner holds a reference; not a native validity check.

   function Borrow (Owner : Image) return Raw.Mem;
   --  No ownership is transferred. Keep the owner open while using the view.
   --  @param Owner The image owner.
   --  @return The exact native identity, or Raw.Null_Mem.

   function Width (Owner : Image; Budget : Discovery.Limits := Discovery.Default_Limits) return Sizes.Result;
   --  Query CL_IMAGE_WIDTH.
   --  @param Owner An open image owner.
   --  @param Budget Bounds native information storage.
   --  @return The positive native width in pixels, or a failure.

   function Height (Owner : Image; Budget : Discovery.Limits := Discovery.Default_Limits) return Sizes.Result;
   --  Query CL_IMAGE_HEIGHT.
   --  @param Owner An open image owner.
   --  @param Budget Bounds native information storage.
   --  @return The positive native height in pixels, or a failure.

   function Format (Owner : Image; Budget : Discovery.Limits := Discovery.Default_Limits) return Formats.Result;
   --  Query CL_IMAGE_FORMAT without translating unknown values.
   --  @param Owner An open image owner.
   --  @param Budget Bounds native information storage.
   --  @return The native format, or a failure.

   function Element_Size (Owner : Image; Budget : Discovery.Limits := Discovery.Default_Limits)
                          return Sizes.Result;
   --  Query CL_IMAGE_ELEMENT_SIZE, the runtime's bytes per pixel.
   --  @param Owner An open image owner.
   --  @param Budget Bounds native information storage.
   --  @return The positive native element size, or a failure.

   function Reference_Count (Owner : Image; Budget : Discovery.Limits := Discovery.Default_Limits)
                             return Counts.Result;
   --  Reference counts are observations, not synchronization guarantees.
   --  @param Owner An open image owner.
   --  @param Budget Bounds native information storage.
   --  @return Full native reference count or a failure.

   function Associated_Context (Owner : Image; Budget : Discovery.Limits := Discovery.Default_Limits)
                                return Context_Identities.Result;
   --  Does not retain the context and does not require the original Ada owner.
   --  @param Owner An open image owner.
   --  @param Budget Bounds native information storage.
   --  @return Associated non-null borrowed native context identity or a failure.

   --  Blocking transfers -----------------------------------------------------

   subtype Byte is Buffers.Byte;
   --  One unsigned octet of host pixel data.
   subtype Byte_Array is Buffers.Byte_Array;
   --  Contiguous octets; see Buffers.Byte_Array for aliasing guidance.

   Default_Max_Transfer_Bytes : constant Discovery.Native_Size := 1_048_576;
   --  Default one-MiB transfer cap, independent of the information-query budget.

   type Transfer_State is (Not_Enqueued, Transfer_Failed, Completed);
   --  Phase reached by a blocking image transfer.
   --  @enum Not_Enqueued Validation rejected the request; no native transfer was made.
   --  @enum Transfer_Failed The native blocking transfer returned an error. A
   --        failed read may already have modified the destination bytes.
   --  @enum Completed The native blocking transfer returned CL_SUCCESS.

   type Transfer_Step is
     (No_Rejection, Owners, Empty_Region, Image_Format_Query, Unsupported_Format, Element_Size_Query,
      Element_Size_Mismatch, Byte_Count, Transfer_Limit, Host_Length, Image_Size_Query, Image_Bounds,
      Queue_Context, Image_Context);
   --  Validation step that rejected the request, in evaluation order.
   --  @enum No_Rejection Validation succeeded.
   --  @enum Owners The queue or image owner was closed.
   --  @enum Empty_Region The region width or height was zero.
   --  @enum Image_Format_Query The native format query failed.
   --  @enum Unsupported_Format The managed policy does not size this format.
   --  @enum Element_Size_Query The native element-size query failed.
   --  @enum Element_Size_Mismatch The native element size differs from the policy.
   --  @enum Byte_Count The region's byte count overflows native size_t.
   --  @enum Transfer_Limit The byte count exceeds Max_Transfer_Bytes.
   --  @enum Host_Length The host array length differs from the exact byte count.
   --  @enum Image_Size_Query A native width or height query failed.
   --  @enum Image_Bounds The region does not lie within the image.
   --  @enum Queue_Context The queue context query failed.
   --  @enum Image_Context The image context query failed or differs from the queue's.

   type Transfer_Result is record
      State           : Transfer_State := Not_Enqueued;
      Rejected_At     : Transfer_Step := No_Rejection;
      Validation      : Results.Outcome;
      Transfer_Status : Results.Runtime_Status;
   end record;
   --  The native status is present only when the native transfer was called.
   --  @field State Phase reached; only Completed means the bytes were transferred.
   --  @field Rejected_At Validation step that prevented the transfer, or No_Rejection.
   --  @field Validation Local rejection, preserved native query failure, or success.
   --  @field Transfer_Status Exact native transfer status, if the transfer was called.

   procedure Write
     (Queue : Command_Queues.Command_Queue; Owner : Image; X, Y, Width, Height : Discovery.Native_Size;
      Host : aliased in Byte_Array; Result : out Transfer_Result;
      Max_Transfer_Bytes : Discovery.Native_Size := Default_Max_Transfer_Bytes;
      Budget : Discovery.Limits := Discovery.Default_Limits);
   --  Write a tightly packed rectangle with one blocking clEnqueueWriteImage:
   --  origin (X, Y, 0), region (Width, Height, 1), row pitch Width times the
   --  element size, slice pitch 0. Host holds the rows top to bottom with no
   --  padding. No conversion, reinterpretation or hidden host copy is made.
   --  Returns after the host bytes may be reused. Does not retain owners or
   --  issue Flush or Finish. No timeout or cancellation is provided.
   --  @param Queue Open queue in the same native context as Owner.
   --  @param Owner Open destination 2D image in a managed format.
   --  @param X Pixel column of the region's first pixel.
   --  @param Y Pixel row of the region's first pixel.
   --  @param Width Positive region width in pixels.
   --  @param Height Positive region height in pixels.
   --  @param Host Exactly Width times Height times element-size bytes.
   --  @param Result Validation step, outcome and exact native status.
   --  @param Max_Transfer_Bytes Maximum bytes for this call (zero disables transfers).
   --  @param Budget Bounds each validation information query.

   procedure Read
     (Queue : Command_Queues.Command_Queue; Owner : Image; X, Y, Width, Height : Discovery.Native_Size;
      Host : aliased in out Byte_Array; Result : out Transfer_Result;
      Max_Transfer_Bytes : Discovery.Native_Size := Default_Max_Transfer_Bytes;
      Budget : Discovery.Limits := Discovery.Default_Limits);
   --  Read a tightly packed rectangle with one blocking clEnqueueReadImage;
   --  geometry and pitches are as for Write. On success the bytes are in Host.
   --  As for blocking buffer reads, a failed native read may have modified
   --  Host. Does not retain owners or issue Flush or Finish.
   --  @param Queue Open queue in the same native context as Owner.
   --  @param Owner Open source 2D image in a managed format.
   --  @param X Pixel column of the region's first pixel.
   --  @param Y Pixel row of the region's first pixel.
   --  @param Width Positive region width in pixels.
   --  @param Height Positive region height in pixels.
   --  @param Host Exactly Width times Height times element-size bytes.
   --  @param Result Validation step, outcome and exact native status.
   --  @param Max_Transfer_Bytes Maximum bytes for this call (zero disables transfers).
   --  @param Budget Bounds each validation information query.

private
   type Image is new Ada.Finalization.Limited_Controlled with record
      ID : Raw.Mem := Raw.Null_Mem;
   end record;
   --  @exclude
   overriding procedure Finalize (Owner : in out Image);
   --  Try to release the reference if it is still owned.
   --  @param Owner The owner leaving scope.
   --  @exclude
end OpenCL.Images;
