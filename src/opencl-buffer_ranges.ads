--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Discovery;
with OpenCL.Raw;
with OpenCL.Results;

private package OpenCL.Buffer_Ranges is
   --  Shared validation for blocking and nonblocking buffer transfers. Both
   --  paths reject identical inputs identically before any native transfer.

   function Fits_Native (Bytes : Discovery.Byte_Count) return Boolean;
   --  Test representability without truncation.
   --  @param Bytes Full-width byte count.
   --  @return Whether the count fits native size_t.

   type Validation_Report is record
      Validation : Results.Outcome;
      Offset     : Raw.Size_T := 0;
      Count      : Raw.Size_T := 0;
      Context    : Raw.Context := Raw.Null_Context;
   end record;
   --  Native values are meaningful only on successful validation.
   --  @field Validation Local rejection, native query failure, or success.
   --  @field Offset Native byte offset.
   --  @field Count Native byte count.
   --  @field Context Shared borrowed context of the queue and buffer.

   function Validate
     (Queue : Command_Queues.Command_Queue; Owner : Buffers.Buffer;
      Offset, Length : Discovery.Byte_Count; Max_Transfer_Bytes : Discovery.Native_Size;
      Budget : Discovery.Limits) return Validation_Report;
   --  Check owners, positive length, the transfer cap, native size_t
   --  representability, checked offset-plus-length against the native buffer
   --  size, and queue/buffer context identity. Lengths are checked in the
   --  full-width Ada byte count before any conversion.
   --  @param Queue Managed queue owner.
   --  @param Owner Managed buffer owner.
   --  @param Offset Requested byte offset.
   --  @param Length Requested byte count.
   --  @param Max_Transfer_Bytes Configured transfer cap.
   --  @param Budget Bounds each native information query.
   --  @return Validation outcome and, on success, native offset, count and context.
end OpenCL.Buffer_Ranges;
