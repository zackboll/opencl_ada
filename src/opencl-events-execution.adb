--  SPDX-License-Identifier: Apache-2.0

with OpenCL.ND_Ranges;

package body OpenCL.Events.Execution is
   package CL renames Raw;
   package Q renames Command_Queues;
   package K renames Kernels;
   package R renames Results;
   package Geometry renames OpenCL.Execution;
   use type CL.Int, R.Outcome_Kind;

   procedure Enqueue
     (Queue : Q.Command_Queue; Item : K.Kernel;
      Global_Size : Geometry.Work_Vector; After : Dependencies; Owner : in out Event;
      Result : out Submission_Result;
      Global_Offset : Geometry.Work_Vector := Geometry.No_Geometry;
      Local_Size : Geometry.Work_Vector := Geometry.No_Geometry;
      Launch_Budget : Geometry.Limits := Geometry.Default_Limits;
      Dependency_Budget : Limits := Default_Limits)
   is
      Dispatched : Boolean := False;
      procedure Dispatch (Count : CL.UInt; First : access constant CL.Event; Outcome : out R.Outcome) is
         function Call (Output : access CL.Event) return CL.Int is
           (ND_Ranges.Enqueue (Queue, Item, Global_Size, Global_Offset, Local_Size, Count, First, Output));
      begin
         Acquire (Owner, Call'Access, Outcome);
         Dispatched := Outcome.Status.Present;
      end Dispatch;

      procedure Reject (Outcome : R.Outcome) is
      begin
         Result.Validation := Outcome;
         Result.State := (if Outcome.Status.Present and then Outcome.Status.Code /= CL.Success
                          then Metadata_Failed else Validation_Rejected);
      end Reject;

      Outcome : R.Outcome;
   begin
      Result := (others => <>);
      if Is_Open (Owner) then
         return;
      end if;
      Result.Phase := Dependency_List;
      Outcome := List_Preflight (After, Dependency_Budget);
      if Outcome.Kind /= R.Success then
         Reject (Outcome);
         return;
      end if;

      Result.Phase := Launch;
      declare
         Check : constant ND_Ranges.Validation_Report :=
           ND_Ranges.Validate (Queue, Item, Global_Size, Global_Offset, Local_Size, Launch_Budget);
      begin
         Result.Rejected_At := Check.Rejected_At;
         Result.Local_Memory := Check.Local_Memory;
         if Check.Validation.Kind /= R.Success then
            Reject (Check.Validation);
            return;
         end if;
         Result.Phase := Dependency_Marshalling;
         With_List (After, Check.Context, Dependency_Budget, Dispatch'Access, Outcome);
      end;
      if not Dispatched then
         Reject (Outcome);
         return;
      end if;

      Result.Phase := Validated;
      Result.Validation := (Kind => R.Success, Status => <>);
      Result.Acquisition := Outcome;
      Result.State :=
        (case Outcome.Kind is
            when R.Success => Accepted,
            when R.Inconsistent_Response =>
              (if Outcome.Status.Code = CL.Success then Accepted_Without_Event else Failure_With_Event),
            when others => Enqueue_Failed);
   end Enqueue;
end OpenCL.Events.Execution;