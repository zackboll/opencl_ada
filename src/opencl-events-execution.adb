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
      Retention_Failed : Boolean := False;

      --  Retain every bound sampler, or none. A refused rollback release stays
      --  in Owner for Close to retry.
      procedure Retain_Samplers (Held : out Sampler_Holds_Access; Outcome : out R.Outcome) is
         Bound : constant K.Sampler_Identities := K.Bound_Samplers (Item);
      begin
         Held := null;
         Outcome := (Kind => R.Success, Status => <>);
         if Bound'Length = 0 then
            return;
         end if;
         begin
            Held := new Sampler_Holds'(1 .. Bound'Length => CL.Null_Sampler);
         exception
            when Storage_Error =>
               Outcome := (Kind => R.Resource_Limit, Status => <>);
               return;
         end;
         for Index in Held'Range loop
            declare
               Sampler : constant CL.Sampler := Bound (Bound'First + Index - 1);
               Code : constant CL.Int := CL.Retain_Sampler (Sampler);
            begin
               if Code /= CL.Success then
                  Outcome := (Kind => R.Runtime_Failure, Status => (True, Code));
                  Release_Holds (Held, Result.Sampler_Cleanup);
                  Owner.Held := Held;
                  Held := null;
                  return;
               end if;
               Held (Index) := Sampler;
            end;
         end loop;
      end Retain_Samplers;

      procedure Dispatch (Count : CL.UInt; First : access constant CL.Event; Outcome : out R.Outcome) is
         function Call (Output : access CL.Event) return CL.Int is
           (ND_Ranges.Enqueue (Queue, Item, Global_Size, Global_Offset, Local_Size, Count, First, Output));
         Held : Sampler_Holds_Access;
      begin
         Retain_Samplers (Held, Outcome);
         if Outcome.Kind /= R.Success then
            Retention_Failed := True;
            return;
         end if;
         Acquire (Owner, Call'Access, Outcome);
         Dispatched := Outcome.Status.Present;
         if Outcome.Kind = R.Success then
            Owner.Held := Held;
         elsif Outcome.Kind = R.Inconsistent_Response then
            --  Success without an event, or failure that wrote one: a command
            --  may be pending with no event to track it. The references are
            --  deliberately never released.
            Result.Abandoned_Samplers := (if Held = null then 0 else Held'Length);
            Abandon_Holds (Held);
         else
            --  Not accepted: nothing uses them.
            Release_Holds (Held, Result.Sampler_Cleanup);
            Owner.Held := Held;
         end if;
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
      if Is_Open (Owner) or else Holds_Samplers (Owner) then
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
      if Retention_Failed then
         Result.Phase := Sampler_Retention;
         Reject (Outcome);
         return;
      end if;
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