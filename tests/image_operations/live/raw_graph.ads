--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Images;

package Raw_Graph is
   --  The interoperability graph expressed only with Raw commands.
   function Run
     (Parent : OpenCL.Contexts.Context; Queue : OpenCL.Command_Queues.Command_Queue;
      Kind : OpenCL.Images.Managed_Format; Data, First_Pixels, Second_Pixels : OpenCL.Buffers.Byte_Array;
      Final_Length : Natural) return OpenCL.Buffers.Byte_Array;
   --  Data is the source buffer; the images start with the given pixels and
   --  the destination buffer with 16#5D# sentinels. Returns that buffer.
end Raw_Graph;
