--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Discovery;
with OpenCL.Raw;
with OpenCL.Results;

package OpenCL.Images.Operations is
   --  Synchronous device-side operations on managed 2D images: image copy,
   --  typed image fill and copies between images and buffers.
   --
   --  Each operation validates locally and through native metadata, enqueues
   --  one native command without events, and only if the enqueue was accepted
   --  calls clFinish once on the same queue. Finish waits for all prior work
   --  on that queue, not just this command, and can block indefinitely. On an
   --  out-of-order queue the caller must establish ordering against previously
   --  submitted conflicting commands before calling. There is no Flush, event,
   --  dependency insertion, retry, resubmission, timeout or cancellation, and
   --  no asynchronous form. No host staging, host allocation, format
   --  conversion, scaling or software fallback is used.
   --
   --  Image support is an optional device capability; see Supports_Images.
   --  Only the four Managed_Format formats are accepted. Caller-owned objects
   --  stay owned by the caller, and no context or queue is created. Callers
   --  must synchronize use of the owners with their closure and finalization.

   type Color_Channel is (Red, Green, Blue, Alpha);
   --  Component order of a native fill color: R, G, B, A.
   --  @enum Red First component.
   --  @enum Green Second component.
   --  @enum Blue Third component.
   --  @enum Alpha Fourth component.

   type Unsigned_Color is array (Color_Channel) of Raw.UInt
     with Component_Size => 32, Alignment => 16, Convention => C;
   --  Four cl_uint values with the layout of cl_uint4. This is the native fill
   --  color for unnormalized unsigned integer formats (R_Unsigned_Int8 and
   --  RGBA_Unsigned_Int8), including the single-channel format. It is not the
   --  stored pixel representation: the runtime converts it.

   type Float_Color is array (Color_Channel) of Raw.Float
     with Component_Size => 32, Alignment => 16, Convention => C;
   --  Four cl_float values with the layout of cl_float4. This is the native
   --  fill color for normalized and floating-point formats (RGBA_Unorm_Int8
   --  and RGBA_Float32). A normalized format is filled with values such as
   --  1.0, not with packed bytes.

   type Command_State is (Not_Enqueued, Enqueue_Failed, Completed, Completion_Unknown);
   --  Phase reached by a synchronous image command.
   --  @enum Not_Enqueued Validation rejected the request; no command was enqueued.
   --  @enum Enqueue_Failed Native enqueue returned an error; Finish was not called.
   --  @enum Completed Enqueue was accepted and the following clFinish succeeded.
   --  @enum Completion_Unknown Enqueue was accepted but clFinish failed. The
   --        command may still be running or may have finished; do not rely on
   --        the affected bytes, reuse them or resubmit until the queue is
   --        synchronized again.

   type Command_Step is
     (No_Rejection, Owners, Empty_Region, Source_Format, Destination_Format, Unsupported_Format,
      Source_Element_Size, Destination_Element_Size, Format_Mismatch, Color_Mismatch, Byte_Count,
      Transfer_Limit, Source_Range, Destination_Range, Overlap, Queue_Context, Source_Context,
      Destination_Context);
   --  Validation step that rejected the request. The source is the object read
   --  by the command and the destination the object written; a fill has only a
   --  destination.
   --  @enum No_Rejection Validation succeeded.
   --  @enum Owners A queue, image or buffer owner was closed.
   --  @enum Empty_Region The region width or height was zero.
   --  @enum Source_Format The source image format query failed.
   --  @enum Destination_Format The destination image format query failed.
   --  @enum Unsupported_Format The managed policy does not size an image format.
   --  @enum Source_Element_Size The source element-size query failed or differs
   --        from the managed policy.
   --  @enum Destination_Element_Size The destination element-size query failed
   --        or differs from the managed policy.
   --  @enum Format_Mismatch The two images do not have the same native format.
   --  @enum Color_Mismatch The color type is not the representation the image's
   --        channel data type requires.
   --  @enum Byte_Count The region's byte count overflows native size_t.
   --  @enum Transfer_Limit The byte count exceeds Max_Transfer_Bytes.
   --  @enum Source_Range A source size query failed, or the region or byte
   --        range does not lie within the source.
   --  @enum Destination_Range A destination size query failed, or the region or
   --        byte range does not lie within the destination.
   --  @enum Overlap A copy within one image has overlapping rectangles.
   --  @enum Queue_Context The queue context query failed.
   --  @enum Source_Context The source context query failed or differs from the queue's.
   --  @enum Destination_Context The destination context query failed or differs.

   type Command_Result is record
      State          : Command_State := Not_Enqueued;
      Rejected_At    : Command_Step := No_Rejection;
      Validation     : Results.Outcome;
      Enqueue_Status : Results.Runtime_Status;
      Finish_Status  : Results.Runtime_Status;
   end record;
   --  Enqueue and completion statuses are kept separately and are present only
   --  when the corresponding native call was made, including success.
   --  @field State Phase reached; only Completed means the result is ready.
   --  @field Rejected_At Validation step that prevented enqueue, or No_Rejection.
   --  @field Validation Local rejection, preserved native query failure, or success.
   --  @field Enqueue_Status Exact native enqueue status, if enqueue was called.
   --  @field Finish_Status Exact native clFinish status, if Finish was called.

   procedure Copy
     (Queue : Command_Queues.Command_Queue; Source, Destination : Image;
      Source_X, Source_Y, Destination_X, Destination_Y, Width, Height : Discovery.Native_Size;
      Result : out Command_Result;
      Max_Transfer_Bytes : Discovery.Native_Size := Default_Max_Transfer_Bytes;
      Budget : Discovery.Limits := Discovery.Default_Limits);
   --  Copy a rectangle between images with clEnqueueCopyImage (core 1.0), then
   --  clFinish. Both images must have the same managed format. Within one
   --  image, disjoint rectangles are allowed and overlapping ones are rejected
   --  locally. Overlap is detected between uses of one native image identity.
   --  @param Queue Open queue in the same native context as both images.
   --  @param Source Open source image owner.
   --  @param Destination Open destination image owner; may be Source.
   --  @param Source_X Pixel column of the source rectangle.
   --  @param Source_Y Pixel row of the source rectangle.
   --  @param Destination_X Pixel column of the destination rectangle.
   --  @param Destination_Y Pixel row of the destination rectangle.
   --  @param Width Positive rectangle width in pixels.
   --  @param Height Positive rectangle height in pixels.
   --  @param Result Validation, enqueue and completion outcomes.
   --  @param Max_Transfer_Bytes Maximum bytes for this call (zero disables copies).
   --  @param Budget Bounds each validation information query.

   procedure Fill
     (Queue : Command_Queues.Command_Queue; Owner : Image; Color : Unsigned_Color;
      X, Y, Width, Height : Discovery.Native_Size; Result : out Command_Result;
      Max_Transfer_Bytes : Discovery.Native_Size := Default_Max_Transfer_Bytes;
      Budget : Discovery.Limits := Discovery.Default_Limits);
   --  Fill a rectangle of an unsigned integer image with clEnqueueFillImage
   --  (core 1.2), then clFinish. The four components are passed unchanged and
   --  converted by the runtime; R_Unsigned_Int8 stores only Red. Components
   --  above 255 are not rejected, but the pinned specification does not state
   --  how a fill narrows them and runtimes differ, so keep them in 0 .. 255.
   --  @param Queue Open queue in the same native context as Owner.
   --  @param Owner Open destination image in an unsigned integer managed format.
   --  @param Color Native unsigned fill color.
   --  @param X Pixel column of the filled rectangle.
   --  @param Y Pixel row of the filled rectangle.
   --  @param Width Positive rectangle width in pixels.
   --  @param Height Positive rectangle height in pixels.
   --  @param Result Validation, enqueue and completion outcomes.
   --  @param Max_Transfer_Bytes Maximum image bytes for this call (zero disables fills).
   --  @param Budget Bounds each validation information query.

   procedure Fill
     (Queue : Command_Queues.Command_Queue; Owner : Image; Color : Float_Color;
      X, Y, Width, Height : Discovery.Native_Size; Result : out Command_Result;
      Max_Transfer_Bytes : Discovery.Native_Size := Default_Max_Transfer_Bytes;
      Budget : Discovery.Limits := Discovery.Default_Limits);
   --  Fill a rectangle of a normalized or floating-point image with
   --  clEnqueueFillImage (core 1.2), then clFinish. The four components are
   --  passed unchanged and converted by the runtime; no host conversion is
   --  made. For RGBA_Unorm_Int8 expect the specification's image write
   --  conversion: saturation to 0.0 .. 1.0 and scaling by 255. Rounding may
   --  differ between runtimes, so only values whose product with 255 is an
   --  integer are portable; infinities and NaN are implementation-defined.
   --  @param Queue Open queue in the same native context as Owner.
   --  @param Owner Open destination image in a normalized or float managed format.
   --  @param Color Native floating-point fill color.
   --  @param X Pixel column of the filled rectangle.
   --  @param Y Pixel row of the filled rectangle.
   --  @param Width Positive rectangle width in pixels.
   --  @param Height Positive rectangle height in pixels.
   --  @param Result Validation, enqueue and completion outcomes.
   --  @param Max_Transfer_Bytes Maximum image bytes for this call (zero disables fills).
   --  @param Budget Bounds each validation information query.

   procedure Copy_To_Buffer
     (Queue : Command_Queues.Command_Queue; Source : Image; Destination : Buffers.Buffer;
      X, Y, Width, Height : Discovery.Native_Size; Destination_Offset : Discovery.Byte_Count;
      Result : out Command_Result;
      Max_Transfer_Bytes : Discovery.Native_Size := Default_Max_Transfer_Bytes;
      Budget : Discovery.Limits := Discovery.Default_Limits);
   --  Copy an image rectangle into a buffer with clEnqueueCopyImageToBuffer
   --  (core 1.0), then clFinish. The buffer receives exactly Width times Height
   --  times element-size bytes, rows top to bottom without padding. The pinned
   --  specification states no alignment rule for this byte offset, so none is
   --  imposed here; native statuses are preserved.
   --  @param Queue Open queue in the same native context as both objects.
   --  @param Source Open source image owner.
   --  @param Destination Open destination buffer owner.
   --  @param X Pixel column of the source rectangle.
   --  @param Y Pixel row of the source rectangle.
   --  @param Width Positive rectangle width in pixels.
   --  @param Height Positive rectangle height in pixels.
   --  @param Destination_Offset Byte offset of the first pixel in Destination.
   --  @param Result Validation, enqueue and completion outcomes.
   --  @param Max_Transfer_Bytes Maximum bytes for this call (zero disables copies).
   --  @param Budget Bounds each validation information query.

   procedure Copy_From_Buffer
     (Queue : Command_Queues.Command_Queue; Source : Buffers.Buffer; Destination : Image;
      Source_Offset : Discovery.Byte_Count; X, Y, Width, Height : Discovery.Native_Size;
      Result : out Command_Result;
      Max_Transfer_Bytes : Discovery.Native_Size := Default_Max_Transfer_Bytes;
      Budget : Discovery.Limits := Discovery.Default_Limits);
   --  Copy tightly packed pixels from a buffer into an image rectangle with
   --  clEnqueueCopyBufferToImage (core 1.0), then clFinish. The buffer supplies
   --  exactly Width times Height times element-size bytes, rows top to bottom
   --  without padding.
   --  @param Queue Open queue in the same native context as both objects.
   --  @param Source Open source buffer owner.
   --  @param Destination Open destination image owner.
   --  @param Source_Offset Byte offset of the first pixel in Source.
   --  @param X Pixel column of the destination rectangle.
   --  @param Y Pixel row of the destination rectangle.
   --  @param Width Positive rectangle width in pixels.
   --  @param Height Positive rectangle height in pixels.
   --  @param Result Validation, enqueue and completion outcomes.
   --  @param Max_Transfer_Bytes Maximum bytes for this call (zero disables copies).
   --  @param Budget Bounds each validation information query.
end OpenCL.Images.Operations;
