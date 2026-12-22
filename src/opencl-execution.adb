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
      --  Taken before the first retain: nothing allocates after that.
      Bound : constant K.Sampler_Identities := K.Bound_Samplers (Item);
      Retained : Natural := 0;

      --  Run has no owner to keep a refused release for retry: count it.
      procedure Release_Retained is
      begin
         for Index in Bound'First .. Bound'First + Retained - 1 loop
            declare
               Code : constant CL.Int := CL.Release_Sampler (Bound (Index));
            begin
               if Code /= CL.Success then
                  Report.Abandoned_Samplers := Report.Abandoned_Samplers + 1;
                  if Report.Sampler_Cleanup.Kind = R.Success then
                     Report.Sampler_Cleanup := (R.Runtime_Failure, (True, Code));
                  end if;
               end if;
            end;
         end loop;
      end Release_Retained;
   begin
      if Check.Validation.Kind /= R.Success then
         return Report;
      end if;
      while Retained < Bound'Length loop
         declare
            Code : constant CL.Int := CL.Retain_Sampler (Bound (Bound'First + Retained));
         begin
            if Code /= CL.Success then
               Report.Rejected_At := Sampler_Retention;
               Report.Validation := (R.Runtime_Failure, (True, Code));
               Release_Retained;
               return Report;
            end if;
         end;
         Retained := Retained + 1;
      end loop;
      declare
         Code : constant CL.Int := ND_Ranges.Enqueue (Queue, Item, Global_Size, Global_Offset, Local_Size, 0, null, null);
      begin
         Report.Enqueue_Status := (True, Code);
         if Code /= CL.Success then
            Report.State := Enqueue_Failed;
            Release_Retained;
            return Report;
         end if;
      end;
      declare
         Completion : constant CL.Int := CL.Finish (Q.Borrow (Queue));
      begin
         Report.Finish_Status := (True, Completion);
         Report.State := (if Completion = CL.Success then Completed else Completion_Unknown);
         if Completion = CL.Success then
            Release_Retained;
         else
            --  The command may still be pending, and some runtimes do not keep
            --  a released sampler alive for it: never release.
            Report.Abandoned_Samplers := Retained;
         end if;
      end;
      return Report;
   end Run;
end OpenCL.Execution;