--  SPDX-License-Identifier: Apache-2.0

with Ada.Unchecked_Deallocation;
with OpenCL.Buffer_Ranges;

package body OpenCL.Events.Transfers is
   package CL renames Raw;
   package D renames Discovery;
   package Q renames Command_Queues;
   package R renames Results;
   use type CL.Command_Queue, CL.Event, CL.Int, D.Byte_Count, R.Outcome_Kind;

   No_Status : constant R.Runtime_Status := (Present => False);

   function Native (Code : CL.Int) return R.Outcome is
     (if Code = CL.Success then (R.Success, (True, Code)) else (R.Runtime_Failure, (True, Code)));
   --  Keep the exact native status, including success, for every native call.

   procedure Free is new Ada.Unchecked_Deallocation (Buffers.Byte_Array, Staging_Access);

   function Is_Open (Owner : Transfer) return Boolean is (Owner.Current /= Empty);
   function State (Owner : Transfer) return Transfer_State is (Owner.Current);
   function Borrow (Owner : Transfer) return Identity is (Borrow (Owner.Completion));

   function Status (Owner : Transfer) return Status_Report is
     ((State => Owner.Current, Kind => Owner.Kind, Bytes => Owner.Bytes, Submission => Owner.Submission,
       Last => Owner.Last, Staging_Held => Owner.Staging /= null, Event_Owned => Is_Open (Owner.Completion),
       Queue_Retained => Owner.Queue /= CL.Null_Command_Queue));

   --  Release whatever native references remain once staging is reclaimed.
   --  Each reference is released at most once; a failure keeps exactly it.
   procedure Release_References (Owner : in out Transfer; Result : in out Cleanup_Result) is
   begin
      if Owner.Completion.ID /= CL.Null_Event then
         Result.Event_Release := Native (CL.Release_Event (Owner.Completion.ID));
         if Result.Event_Release.Kind = R.Success then
            Owner.Completion.ID := CL.Null_Event;
         end if;
      end if;
      if Owner.Queue /= CL.Null_Command_Queue then
         Result.Queue_Release := Native (CL.Release_Command_Queue (Owner.Queue));
         if Result.Queue_Release.Kind = R.Success then
            Owner.Queue := CL.Null_Command_Queue;
         end if;
      end if;
      if Owner.Completion.ID /= CL.Null_Event then
         Owner.Current := Cleanup_Debt;
         Result.Result := Result.Event_Release;
      elsif Owner.Queue /= CL.Null_Command_Queue then
         Owner.Current := Cleanup_Debt;
         Result.Result := Result.Queue_Release;
      else
         Owner.Current := Empty;
         Result.Result := (R.Success, No_Status);
      end if;
      Result.Remaining := Owner.Current;
   end Release_References;

   procedure Enqueue
     (Kind : Direction; Queue : Q.Command_Queue; Memory : Buffers.Buffer; Offset, Length : D.Byte_Count;
      Source : Buffers.Byte_Array; After : Dependencies; Owner : in out Transfer;
      Result : out Submission_Result; Budget : Limits; On_Rejection : Rejection_Policy)
   is
      Storage : Staging_Access;
      Retained : CL.Command_Queue := CL.Null_Command_Queue;
      Check : Buffer_Ranges.Validation_Report;
      Called : Boolean := False;

      procedure Dispatch (Count : CL.UInt; First : access constant CL.Event; Outcome : out R.Outcome) is
         function Call (Output : access CL.Event) return CL.Int is
           (case Kind is
               when To_Device => CL.Enqueue_Write_Buffer
                 (Q.Borrow (Queue), Buffers.Borrow (Memory), CL.False_Value, Check.Offset, Check.Count,
                  Storage (Storage'First)'Address, Count, First, Output),
               when From_Device => CL.Enqueue_Read_Buffer
                 (Q.Borrow (Queue), Buffers.Borrow (Memory), CL.False_Value, Check.Offset, Check.Count,
                  Storage (Storage'First)'Address, Count, First, Output));
      begin
         --  All dependency contexts are checked; only now allocate staging.
         Result.Phase := Staging;
         begin
            Storage := new Buffers.Byte_Array (1 .. Natural (Length));
         exception
            when Storage_Error =>
               Outcome := (R.Resource_Limit, No_Status);
               return;
         end;
         if Kind = To_Device then
            Storage.all := Source;  --  The exact submitted snapshot.
         end if;

         Result.Phase := Queue_Reference;
         Result.Retain := Native (CL.Retain_Command_Queue (Q.Borrow (Queue)));
         if Result.Retain.Kind /= R.Success then
            Outcome := Result.Retain;
            return;
         end if;
         Retained := Q.Borrow (Queue);

         Result.Phase := Dispatched;
         Called := True;
         Acquire (Owner.Completion, Call'Access, Outcome);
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
      if Owner.Current /= Empty then
         return;
      end if;

      Result.Phase := Dependency_List;
      Outcome := List_Preflight (After, Budget.Dependencies);
      if Outcome.Kind /= R.Success then
         Reject (Outcome);
         return;
      end if;

      --  Check both payload limits in the full-width type before any
      --  conversion to a native count or Ada array bound.
      if Length > D.Byte_Count (Budget.Max_Transfer_Bytes) then
         Result.Phase := Transfer_Range;
         Reject ((R.Resource_Limit, No_Status));
         return;
      elsif Length > D.Byte_Count (Budget.Max_Staging_Bytes) or else Length > D.Byte_Count (Natural'Last) then
         Result.Phase := Staging_Budget;
         Reject ((R.Resource_Limit, No_Status));
         return;
      end if;

      Result.Phase := Transfer_Range;
      Check := Buffer_Ranges.Validate
        (Queue, Memory, Offset, Length, Budget.Max_Transfer_Bytes, Budget.Dependencies.Information);
      if Check.Validation.Kind /= R.Success then
         Reject (Check.Validation);
         return;
      end if;

      Result.Phase := Dependency_Marshalling;
      With_List (After, Check.Context, Budget.Dependencies, Dispatch'Access, Outcome);

      if not Called then
         --  No native transfer ran, so OpenCL never saw the staging address.
         Free (Storage);
         if Result.Phase = Queue_Reference then
            Result.Validation := (R.Success, No_Status);
            Result.State := Retain_Failed;
         else
            Reject (Outcome);
         end if;
         return;
      end if;

      Result.Validation := (R.Success, No_Status);
      Result.Acquisition := Outcome;
      Owner.Kind := Kind;
      Owner.Bytes := Length;
      Owner.Staging := Storage;
      Owner.Queue := Retained;
      Owner.Last := (others => <>);
      case Outcome.Kind is
         when R.Success =>
            Result.State := Accepted;
            Owner.Current := Pending;
         when R.Inconsistent_Response =>
            --  Native success without an event, or native failure that wrote
            --  an unowned event. A command may access staging: keep it and the
            --  queue reference until explicit synchronization.
            Result.State := (if Outcome.Status.Code = CL.Success then Accepted_Without_Event
                             else Failure_With_Event);
            Owner.Current := Untracked;
         when others =>
            --  Native failure without an event accepted no command.
            Result.State := Enqueue_Failed;
            Free (Owner.Staging);
            if On_Rejection = Defer_Release then
               --  Releasing the queue is undefined while any command waits on an
               --  unsignaled user event, whatever After lists. Only the caller
               --  knows when that has ended.
               Result.Rollback_Deferred := True;
               Owner.Current := Cleanup_Debt;
            else
               Result.Rollback := Native (CL.Release_Command_Queue (Owner.Queue));
               if Result.Rollback.Kind = R.Success then
                  Owner.Queue := CL.Null_Command_Queue;
                  Owner.Current := Empty;
               else
                  Owner.Current := Cleanup_Debt;
               end if;
            end if;
      end case;
      Owner.Submission := Result;
   end Enqueue;

   procedure Enqueue_Write
     (Queue : Q.Command_Queue; Target : Buffers.Buffer; Offset : D.Byte_Count;
      Source : Buffers.Byte_Array; After : Dependencies; Owner : in out Transfer;
      Result : out Submission_Result; Budget : Limits := Default_Limits;
      On_Rejection : Rejection_Policy := Release_Reference) is
   begin
      Enqueue (To_Device, Queue, Target, Offset, Source'Length, Source, After, Owner, Result, Budget,
               On_Rejection);
   end Enqueue_Write;

   procedure Enqueue_Read
     (Queue : Q.Command_Queue; Source : Buffers.Buffer; Offset : D.Byte_Count;
      Length : D.Byte_Count; After : Dependencies; Owner : in out Transfer;
      Result : out Submission_Result; Budget : Limits := Default_Limits;
      On_Rejection : Rejection_Policy := Release_Reference)
   is
      None : constant Buffers.Byte_Array (1 .. 0) := [];
   begin
      Enqueue (From_Device, Queue, Source, Offset, Length, None, After, Owner, Result, Budget, On_Rejection);
   end Enqueue_Read;

   --  A status query never authorizes host access, even on termination.
   function Observe (Owner : Transfer; Detail : in out Observation; Budget : D.Limits) return Transfer_State is
      Reply : constant Execution_Statuses.Result := Execution_Status (Borrow (Owner.Completion), Budget);
   begin
      Detail.Queried := Reply.Kind /= R.Resource_Limit;
      Detail.Query := (if Reply.Kind = R.Success then Native (CL.Success) else (Reply.Kind, Reply.Status));
      if Reply.Kind /= R.Success then
         return Unknown;
      end if;
      Detail.Observed := True;
      Detail.Execution := Reply.Value;
      return (case Reply.Value.State is
                 when Complete => Needs_Sync,
                 when Execution_State'(Failed) => Failed_Needs_Sync,
                 when Queued | Submitted | Running => Pending,
                 when Unrecognized => Unknown);
   end Observe;

   procedure Record_Result (Owner : in out Transfer; Result : in out Completion_Result) is
   begin
      --  A known negative status is final. Recovery needs no second query
      --  and cannot overwrite the failure, even on a contradictory wait.
      if Owner.Current in Failed_Needs_Sync | Failed and then not Result.Detail.Observed then
         Result.Detail.Observed := True;
         Result.Detail.Execution := Owner.Last.Execution;
      end if;
      Owner.Last := Result.Detail;
      Result.State := Owner.Current;
   end Record_Result;

   procedure Poll (Owner : in out Transfer; Result : out Completion_Result;
                   Budget : D.Limits := D.Default_Limits) is
   begin
      Result := (State => Owner.Current, others => <>);
      if Owner.Current not in Pending | Unknown then
         return;
      end if;
      Owner.Current := Observe (Owner, Result.Detail, Budget);
      Result.Result :=
        (if not Result.Detail.Observed then Result.Detail.Query
         elsif Owner.Current = Unknown then (R.Inconsistent_Response, (True, Result.Detail.Execution.Code))
         else (R.Success, No_Status));
      Record_Result (Owner, Result);
   end Poll;

   procedure Wait (Owner : in out Transfer; Result : out Completion_Result;
                   Budget : D.Limits := D.Default_Limits)
   is
      List : aliased CL.Event;
      Observed : Transfer_State;
   begin
      Result := (State => Owner.Current, others => <>);
      if Owner.Current not in Pending | Unknown | Needs_Sync | Failed_Needs_Sync then
         return;
      end if;
      List := Owner.Completion.ID;
      Result.Detail.Waited := True;
      Result.Detail.Wait := Native (CL.Wait_For_Events (1, List'Access));
      if Result.Detail.Wait.Kind = R.Success then
         if Owner.Current = Failed_Needs_Sync then
            Owner.Current := Failed;
            Result.Result := (R.Inconsistent_Response, Result.Detail.Wait.Status);
         else
            Owner.Current := Completed;
            Result.Result := (R.Success, No_Status);
         end if;
      else
         Observed := (if Owner.Current = Failed_Needs_Sync then Failed_Needs_Sync
                      else Observe (Owner, Result.Detail, Budget));
         --  For this single event, -14 is the specified synchronizing wait
         --  outcome for negative execution. Other errors prove no ordering.
         if Observed = Failed_Needs_Sync and then
           Result.Detail.Wait.Status.Code = CL.Exec_Status_Error_For_Events_In_Wait_List
         then
            Owner.Current := Failed;
            Result.Result := (R.Success, No_Status);
         elsif Observed = Failed_Needs_Sync then
            Owner.Current := Failed_Needs_Sync;
            Result.Result := Result.Detail.Wait;
         elsif Observed = Needs_Sync then
            Owner.Current := Unknown;
            Result.Result := (R.Inconsistent_Response, Result.Detail.Wait.Status);
         else
            Owner.Current := Unknown;
            Result.Result := Result.Detail.Wait;
         end if;
      end if;
      Record_Result (Owner, Result);
   end Wait;

   procedure Synchronize (Owner : in out Transfer; Result : out Completion_Result;
                          Budget : D.Limits := D.Default_Limits)
   is
      Observed : Transfer_State;
   begin
      Result := (State => Owner.Current, others => <>);
      if Owner.Current not in Pending | Unknown | Needs_Sync | Failed_Needs_Sync | Untracked then
         return;
      end if;
      Result.Detail.Finished := True;
      Result.Detail.Finish := Native (CL.Finish (Owner.Queue));
      if Result.Detail.Finish.Kind /= R.Success then
         --  Native access may continue; keep every resource and the state.
         Result.Result := Result.Detail.Finish;
         Record_Result (Owner, Result);
         return;
      end if;
      Result.Result := (R.Success, No_Status);
      if Owner.Current = Failed_Needs_Sync then
         Owner.Current := Failed;
      elsif Owner.Completion.ID = CL.Null_Event then
         --  No command-specific status exists; never fabricate success.
         Owner.Current := Queue_Finished;
      else
         Observed := Observe (Owner, Result.Detail, Budget);
         Owner.Current := (case Observed is
                              when Needs_Sync => Completed,
                              when Failed_Needs_Sync => Failed,
                              when others => Queue_Finished);
         if Result.Detail.Observed and then Owner.Current = Queue_Finished then
            --  clFinish ended native access, yet the event is not terminal.
            Result.Result := (R.Inconsistent_Response, (True, Result.Detail.Execution.Code));
         end if;
      end if;
      Record_Result (Owner, Result);
   end Synchronize;

   procedure Copy_Result (Owner : Transfer; Destination : in out Buffers.Byte_Array;
                          Result : out R.Outcome) is
   begin
      if Owner.Kind /= From_Device or else Owner.Current /= Completed or else Owner.Staging = null
        or else D.Byte_Count (Destination'Length) /= Owner.Bytes
      then
         Result := (R.Invalid_Argument, No_Status);
         return;
      end if;
      Destination := Owner.Staging.all;
      Result := (R.Success, No_Status);
   end Copy_Result;

   procedure Close (Owner : in out Transfer; Result : out Cleanup_Result) is
   begin
      Result := (Result => (R.Success, No_Status), Remaining => Owner.Current, others => <>);
      case Owner.Current is
         when Empty =>
            null;
         when Pending | Unknown | Needs_Sync | Failed_Needs_Sync | Untracked =>
            --  Native access may continue. Destroy nothing.
            Result.Result := (R.Invalid_Argument, No_Status);
         when Completed | Failed | Queue_Finished | Cleanup_Debt =>
            --  Host synchronization established, or only release debt remains.
            Free (Owner.Staging);
            Release_References (Owner, Result);
      end case;
   end Close;

   overriding procedure Finalize (Owner : in out Transfer) is
      Completion : Completion_Result;
      Cleanup : Cleanup_Result;
   begin
      if Owner.Current = Cleanup_Debt and then Owner.Submission.Rollback_Deferred then
         --  Finalization order does not prove that any user event was signaled:
         --  abandon the deferred queue reference rather than release it here.
         return;
      end if;
      if Owner.Current in Pending | Unknown | Needs_Sync | Failed_Needs_Sync then
         Wait (Owner, Completion);
      end if;
      if Owner.Current in Pending | Unknown | Failed_Needs_Sync | Untracked then
         Synchronize (Owner, Completion);
      end if;
      if Owner.Current in Completed | Failed | Queue_Finished | Cleanup_Debt then
         --  Staging is reclaimed here; release failures leave references.
         Close (Owner, Cleanup);
      end if;
      --  Otherwise leave staging and the queue reference untouched. The
      --  controlled Event component alone finalizes after this procedure.
   exception
      when others => null;  --  Same fail-closed policy on exceptional exit.
   end Finalize;
end OpenCL.Events.Transfers;
