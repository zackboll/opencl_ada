--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Command_Queues;
with OpenCL.Execution;
with OpenCL.Kernels;
with OpenCL.Raw;
with OpenCL.Results;

private package OpenCL.ND_Ranges is
   type Validation_Report is record
      Rejected_At : Execution.Validation_Step := Execution.No_Rejection;
      Validation : Results.Outcome;
      Local_Memory : Execution.Local_Memory_Report;
      Context : Raw.Context := Raw.Null_Context;
   end record;

   function Validate
     (Queue : Command_Queues.Command_Queue; Item : Kernels.Kernel;
      Global_Size, Global_Offset, Local_Size : Execution.Work_Vector; Budget : Execution.Limits)
      return Validation_Report;

   --  Call only after successful validation of these exact inputs. Geometry
   --  and optional event pointers remain live only through the native call.
   function Enqueue
     (Queue : Command_Queues.Command_Queue; Item : Kernels.Kernel;
      Global_Size, Global_Offset, Local_Size : Execution.Work_Vector;
      Count : Raw.UInt; First : access constant Raw.Event; Output : access Raw.Event)
      return Raw.Int;

private
   --  After shape validation, adding Position - 1 cannot overflow even
   --  when the caller uses Integer'First or Integer'Last as an index.
   function At_Position (V : Execution.Work_Vector; Position : Positive) return Execution.Work_Size is
     (V (V'First + (Position - 1)));
end OpenCL.ND_Ranges;