--  SPDX-License-Identifier: Apache-2.0

with OpenCL.ND_Ranges;
with OpenCL.Raw;

package body OpenCL.Execution is
   package CL renames Raw;
   package Q renames Command_Queues;
   package K renames Kernels;
   package R renames Results;
   use type CL.Int, R.Outcome_Kind;

   function Run
     (Queue : Q.Command_Queue; Item : K.Kernel;
      Global_Size : Work_Vector; Global_Offset : Work_Vector := No_Geometry;
      Local_Size : Work_Vector := No_Geometry; Budget : Limits := Default_Limits)
       return Execution_Result
   is
      Check : constant ND_Ranges.Validation_Report :=
        ND_Ranges.Validate (Queue, Item, Global_Size, Global_Offset, Local_Size, Budget);
      Report : Execution_Result :=
        (Rejected_At => Check.Rejected_At, Validation => Check.Validation, Local_Memory => Check.Local_Memory,
         others => <>);
   begin
      if Check.Validation.Kind /= R.Success then
         return Report;
      end if;
      declare
         Code : constant CL.Int := ND_Ranges.Enqueue (Queue, Item, Global_Size, Global_Offset, Local_Size, 0, null, null);
      begin
         Report.Enqueue_Status := (True, Code);
         if Code /= CL.Success then
            Report.State := Enqueue_Failed;
            return Report;
         end if;
      end;
      declare
         Completion : constant CL.Int := CL.Finish (Q.Borrow (Queue));
      begin
         Report.Finish_Status := (True, Completion);
         Report.State := (if Completion = CL.Success then Completed else Completion_Unknown);
         if Completion /= CL.Success then
            --  The command may still be pending, and some runtimes do not keep
            --  a released sampler alive for it. Retain each bound sampler once
            --  and never release that reference.
            for Sampler of K.Bound_Samplers (Item) loop
               declare
                  Ignored : constant CL.Int := CL.Retain_Sampler (Sampler);
                  pragma Unreferenced (Ignored);
               begin
                  null;
               end;
            end loop;
         end if;
      end;
      return Report;
   end Run;
end OpenCL.Execution;