--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Buffer_Ranges;
with OpenCL.Queries;
with System.Storage_Elements;

package body OpenCL.Buffers.Mapping is
   package CL renames Raw;
   package D renames Discovery;
   package Q renames Command_Queues;
   package R renames Results;
   package SE renames System.Storage_Elements;
   use type CL.Command_Queue, CL.Context, CL.Event, CL.Int, CL.Map_Flags, CL.Mem, CL.Size_T, D.Byte_Count,
            R.Outcome_Kind, System.Address;

   No_Status : constant R.Runtime_Status := (Present => False);
   Unwritten : constant CL.Int := CL.Int'First;
   --  Distinguishes a missing errcode_ret write from every specified status.

   function Native (Code : CL.Int) return R.Outcome is
     (if Code = CL.Success then (R.Success, (True, Code)) else (R.Runtime_Failure, (True, Code)));
   --  Keep the exact native status, including success, for every native call.

   function Rejection (Kind : R.Failure_Kind := R.Invalid_Argument) return R.Outcome is ((Kind, No_Status));

   --  The four specified combinations; any other mask is rejected locally.
   function Mode_Of (Flags : Map_Mask; Mode : out Map_Mode) return Boolean is
   begin
      if Flags = CL.Map_Read then
         Mode := Read_Only;
      elsif Flags = CL.Map_Write then
         Mode := Write_Only;
      elsif Flags = (CL.Map_Read or CL.Map_Write) then
         Mode := Read_Write;
      elsif Flags = CL.Map_Write_Invalidate_Region then
         Mode := Write_Invalidate;
      else
         Mode := Read_Only;
         return False;
      end if;
      return True;
   end Mode_Of;

   function Flags_Of (Mode : Map_Mode) return Map_Mask is
     (case Mode is
         when Read_Only        => CL.Map_Read,
         when Write_Only       => CL.Map_Write,
         when Read_Write       => CL.Map_Read or CL.Map_Write,
         when Write_Invalidate => CL.Map_Write_Invalidate_Region);

   function Is_Mapped (Region : Mapped_Region) return Boolean is (Region.Current = Mapped);
   function Length (Region : Mapped_Region) return D.Byte_Count is
     (if Region.Current = Mapped then Region.Length else 0);
   function Access_Mode (Region : Mapped_Region) return Map_Mode is (Region.Mode);
   function State (Region : Mapped_Region) return Region_State is (Region.Current);

   function Status (Region : Mapped_Region) return Status_Report is
     ((State => Region.Current, Mode => Region.Mode, Offset => Region.Offset, Length => Region.Length,
       Memory_Retained => Region.Memory /= CL.Null_Mem, Queue_Retained => Region.Queue /= CL.Null_Command_Queue,
       Event_Owned => Region.Done /= CL.Null_Event, Mapping_Unknown => Region.Unknown));

   --  Release the references a failed Map acquired, newest first. A failed
   --  release keeps exactly that reference as Cleanup_Debt.
   procedure Roll_Back (Region : in out Mapped_Region; Result : in out Map_Result) is
   begin
      if Region.Queue /= CL.Null_Command_Queue then
         Result.Queue_Rollback := Native (CL.Release_Command_Queue (Region.Queue));
         if Result.Queue_Rollback.Kind = R.Success then
            Region.Queue := CL.Null_Command_Queue;
         end if;
      end if;
      if Region.Memory /= CL.Null_Mem then
         Result.Memory_Rollback := Native (CL.Release_Mem_Object (Region.Memory));
         if Result.Memory_Rollback.Kind = R.Success then
            Region.Memory := CL.Null_Mem;
         end if;
      end if;
      Region.Current := (if Region.Queue = CL.Null_Command_Queue and then Region.Memory = CL.Null_Mem
                         then Empty else Cleanup_Debt);
   end Roll_Back;

   procedure Map_With
     (Region : in out Mapped_Region; Queue : Q.Command_Queue; Owner : Buffer;
      Offset, Length : D.Byte_Count; Mask : Map_Mask; Result : out Map_Result; Budget : Limits)
   is
      Mode : Map_Mode;

      procedure Reject (Step : Map_Step; Outcome : R.Outcome := Rejection) is
      begin
         Result.Rejected_At := Step;
         Result.Validation := Outcome;
         Result.Region := Region.Current;
      end Reject;
   begin
      Result := (others => <>);
      if Region.Current /= Empty then
         Reject (Destination);
         return;
      elsif not Q.Is_Open (Queue) or else not Is_Open (Owner) then
         Reject (Owners);
         return;
      elsif not Mode_Of (Mask, Mode) then
         Reject (Flags);
         return;
      elsif Length = 0 then
         Reject (Zero_Length);
         return;
      elsif not Buffer_Ranges.Fits_Native (Offset) or else not Buffer_Ranges.Fits_Native (Length)
        or else Length > D.Byte_Count (SE.Storage_Offset'Last)
      then
         --  Region offsets are later added to the mapped address.
         Reject (Representation, Rejection (R.Resource_Limit));
         return;
      elsif Length > D.Byte_Count (Budget.Max_Map_Bytes) then
         Reject (Map_Limit, Rejection (R.Resource_Limit));
         return;
      end if;

      declare
         Start  : constant CL.Size_T := CL.Size_T (Offset);
         Count  : constant CL.Size_T := CL.Size_T (Length);
         Extent : constant Sizes.Result := Size (Owner, Budget.Information);
      begin
         if Extent.Kind /= R.Success then
            Reject (Buffer_Range, (Extent.Kind, Extent.Status));
            return;
         elsif Start > Extent.Value or else Count > Extent.Value - Start then
            Reject (Buffer_Range);
            return;
         end if;

         declare
            Parent : constant Q.Context_Identities.Result := Q.Associated_Context (Queue, Budget.Information);
         begin
            if Parent.Kind /= R.Success then
               Reject (Queue_Context, (Parent.Kind, Parent.Status));
               return;
            end if;
            declare
               Actual : constant Context_Identities.Result := Associated_Context (Owner, Budget.Information);
            begin
               if Actual.Kind /= R.Success then
                  Reject (Buffer_Context, (Actual.Kind, Actual.Status));
                  return;
               elsif Actual.Value /= Parent.Value then
                  Reject (Buffer_Context);
                  return;
               end if;
            end;
         end;
         Result.Validation := (R.Success, No_Status);

         --  Independent references: the region must outlive the Ada owners.
         Result.Rejected_At := Memory_Reference;
         Result.Memory_Retain := Native (CL.Retain_Mem_Object (Borrow (Owner)));
         if Result.Memory_Retain.Kind /= R.Success then
            Result.State := Retain_Failed;
            Result.Region := Region.Current;
            return;
         end if;
         Region.Memory := Borrow (Owner);
         Result.Rejected_At := Queue_Reference;
         Result.Queue_Retain := Native (CL.Retain_Command_Queue (Q.Borrow (Queue)));
         if Result.Queue_Retain.Kind /= R.Success then
            Result.State := Retain_Failed;
            Roll_Back (Region, Result);
            Result.Region := Region.Current;
            return;
         end if;
         Region.Queue := Q.Borrow (Queue);

         Result.Rejected_At := Dispatched;
         declare
            Code    : aliased CL.Int := Unwritten;
            Address : constant System.Address := CL.Enqueue_Map_Buffer
              (Region.Queue, Region.Memory, CL.True_Value, Mask, Start, Count, 0, null, null, Code'Access);
         begin
            if Code /= Unwritten then
               Result.Map_Status := (True, Code);
            end if;
            Region.Mode := Mode;
            Region.Offset := Offset;
            Region.Length := Length;
            if Code = CL.Success and then Address /= System.Null_Address then
               Region.Address := Address;
               Region.Access_Limit := D.Byte_Count (Budget.Max_Access_Bytes);
               Region.Current := Mapped;
               Result.State := Mapped;
            elsif Code /= Unwritten and then Code /= CL.Success and then Address = System.Null_Address then
               --  A specified failure: no mapping exists, so nothing awaits.
               Result.State := Map_Failed;
               Roll_Back (Region, Result);
            else
               --  Success with null, failure with an address, or no status.
               --  A mapping may exist that cannot be unmapped: never adopt
               --  the address and never release the buffer reference.
               Result.State := Inconsistent;
               Region.Unknown := True;
               Region.Current := Failed;
            end if;
            Result.Region := Region.Current;
         end;
      end;
   end Map_With;

   procedure Map
     (Region : in out Mapped_Region; Queue : Q.Command_Queue; Owner : Buffer;
      Offset, Length : D.Byte_Count; Mode : Map_Mode; Result : out Map_Result;
      Budget : Limits := Default_Limits) is
   begin
      Map_With (Region, Queue, Owner, Offset, Length, Flags_Of (Mode), Result, Budget);
   end Map;

   procedure Map
     (Region : in out Mapped_Region; Queue : Q.Command_Queue; Owner : Buffer;
      Offset, Length : D.Byte_Count; Flags : Map_Mask; Result : out Map_Result;
      Budget : Limits := Default_Limits) is
   begin
      Map_With (Region, Queue, Owner, Offset, Length, Flags, Result, Budget);
   end Map;

   --  Check a host access of Bytes bytes at Offset within the region.
   --  Comparisons use differences only, so no sum can wrap.
   function Check_Access
     (Region : Mapped_Region; Offset, Bytes : D.Byte_Count; Reading : Boolean) return R.Outcome is
   begin
      if Region.Current /= Mapped or else Region.Address = System.Null_Address then
         return Rejection;
      elsif (if Reading then Region.Mode not in Read_Only | Read_Write else Region.Mode = Read_Only) then
         return Rejection;
      elsif Bytes = 0 or else Offset > Region.Length or else Bytes > Region.Length - Offset then
         return Rejection;
      elsif Bytes > Region.Access_Limit then
         return Rejection (R.Resource_Limit);
      end if;
      return (R.Success, No_Status);
   end Check_Access;

   --  Address of byte Offset of the region; Check_Access has bounded Offset
   --  by the mapped length, which Map bounded by Storage_Offset'Last.
   function At_Offset (Region : Mapped_Region; Offset : D.Byte_Count) return System.Address is
     (SE."+" (Region.Address, SE.Storage_Offset (Offset)));

   procedure Read
     (Region : Mapped_Region; Offset : D.Byte_Count; Into : in out Byte_Array; Result : out R.Outcome) is
   begin
      Result := Check_Access (Region, Offset, Into'Length, Reading => True);
      if Result.Kind = R.Success then
         declare
            View : constant Byte_Array (Into'Range)
              with Import, Convention => Ada, Address => At_Offset (Region, Offset);
         begin
            Into := View;
         end;
      end if;
   end Read;

   procedure Write
     (Region : in out Mapped_Region; Offset : D.Byte_Count; From : Byte_Array; Result : out R.Outcome) is
   begin
      Result := Check_Access (Region, Offset, From'Length, Reading => False);
      if Result.Kind = R.Success then
         declare
            View : Byte_Array (From'Range)
              with Import, Convention => Ada, Address => At_Offset (Region, Offset);
         begin
            View := From;
         end;
      end if;
   end Write;

   procedure Unmap (Region : in out Mapped_Region; Result : out Unmap_Result) is
      Output : aliased CL.Event := CL.Null_Event;
      Code   : CL.Int;
   begin
      Result := (State => Not_Submitted, Region => Region.Current, others => <>);
      if Region.Current /= Mapped then
         return;
      end if;
      Code := CL.Enqueue_Unmap_Mem_Object (Region.Queue, Region.Memory, Region.Address, 0, null, Output'Access);
      Result.Enqueue := Native (Code);
      if Code /= CL.Success and then Output = CL.Null_Event then
         --  No command was created: the mapping and host access remain.
         Result.State := Enqueue_Failed;
      else
         --  The command may exist. End host access now, before any further
         --  call, and never submit this unmap again.
         Region.Address := System.Null_Address;
         Region.Current := Unmap_Pending;
         if Code = CL.Success and then Output /= CL.Null_Event then
            Region.Done := Output;
            Result.State := Accepted;
         else
            --  Success without an event, or a failure that wrote an event
            --  which is never adopted or released.
            Result.State := Inconsistent;
            Result.Enqueue := (R.Inconsistent_Response, (True, Code));
         end if;
      end if;
      Result.Region := Region.Current;
   end Unmap;

   package Statuses is new R.Scalars (CL.Int);
   function Any_Status (Value : CL.Int) return Boolean is (Value'Valid);
   --  An unwritten value must not masquerade as a terminal negative status.
   function Read_Status is new Queries.Read_Fixed (CL.Int, CL.Int'Last, Any_Status, Statuses);

   procedure Synchronize
     (Region : in out Mapped_Region; Result : out Synchronization_Result;
      Budget : D.Limits := D.Default_Limits)
   is
      procedure Fail (Outcome : R.Outcome) is
      begin
         --  Completion of the unmap cannot be established. The mapping
         --  state is unknown; Close abandons the buffer reference.
         Region.Unknown := True;
         Region.Current := Failed;
         Result.Result := Outcome;
      end Fail;
   begin
      Result := (Result => Rejection, Region => Region.Current, others => <>);
      if Region.Current /= Unmap_Pending then
         return;
      end if;
      Result.Finished := True;
      Result.Finish := Native (CL.Finish (Region.Queue));
      if Result.Finish.Kind /= R.Success then
         --  Unrelated or transient: nothing is proven, so keep every resource
         --  and allow an explicit retry. The unmap is never resubmitted.
         Result.Result := Result.Finish;
         Result.Region := Region.Current;
         return;
      end if;
      if Region.Done = CL.Null_Event then
         Fail ((R.Inconsistent_Response, No_Status));
      else
         declare
            function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                            return CL.Int is
              (CL.Get_Event_Info (Region.Done, CL.Event_Command_Execution_Status, Capacity, Data, Written));
            Reply : constant Statuses.Result := Read_Status (Query'Access, Budget.Max_Information_Bytes);
         begin
            Result.Queried := Reply.Kind /= R.Resource_Limit;
            if Reply.Kind /= R.Success then
               Result.Query := (Reply.Kind, Reply.Status);
               Result.Result := Result.Query;
            else
               Result.Query := Native (CL.Success);
               Result.Command := (True, Reply.Value);
               if Reply.Value = CL.Complete then
                  Region.Current := Unmapped;
                  Result.Result := (R.Success, No_Status);
               elsif Reply.Value < 0 then
                  --  A failed unmap is never treated as unmapping.
                  Fail ((R.Runtime_Failure, (True, Reply.Value)));
               else
                  --  Finish succeeded but the command is not terminal.
                  Fail ((R.Inconsistent_Response, (True, Reply.Value)));
               end if;
            end if;
         end;
      end if;
      Result.Region := Region.Current;
   end Synchronize;

   procedure Close (Region : in out Mapped_Region; Result : out Cleanup_Result) is
   begin
      Result := (Result => (R.Success, No_Status), Region => Region.Current, others => <>);
      case Region.Current is
         when Empty =>
            return;
         when Mapped | Unmap_Pending =>
            Result.Result := Rejection;
            return;
         when Unmapped | Failed | Cleanup_Debt =>
            null;
      end case;
      if Region.Done /= CL.Null_Event then
         Result.Event_Release := Native (CL.Release_Event (Region.Done));
         if Result.Event_Release.Kind = R.Success then
            Region.Done := CL.Null_Event;
         end if;
      end if;
      if Region.Memory /= CL.Null_Mem and then Region.Unknown then
         --  Deliberate abandonment: never release a buffer that may still be mapped.
         Region.Memory := CL.Null_Mem;
         Result.Memory_Abandoned := True;
      elsif Region.Memory /= CL.Null_Mem then
         Result.Memory_Release := Native (CL.Release_Mem_Object (Region.Memory));
         if Result.Memory_Release.Kind = R.Success then
            Region.Memory := CL.Null_Mem;
         end if;
      end if;
      if Region.Queue /= CL.Null_Command_Queue then
         Result.Queue_Release := Native (CL.Release_Command_Queue (Region.Queue));
         if Result.Queue_Release.Kind = R.Success then
            Region.Queue := CL.Null_Command_Queue;
         end if;
      end if;
      if Region.Done /= CL.Null_Event then
         Result.Result := Result.Event_Release;
      elsif Region.Memory /= CL.Null_Mem then
         Result.Result := Result.Memory_Release;
      elsif Region.Queue /= CL.Null_Command_Queue then
         Result.Result := Result.Queue_Release;
      end if;
      if Result.Result.Kind = R.Success then
         Region.Current := Empty;
         Region.Unknown := False;
         Region.Length := 0;
         Region.Offset := 0;
      else
         Region.Current := Cleanup_Debt;
      end if;
      Result.Region := Region.Current;
   end Close;

   overriding procedure Finalize (Region : in out Mapped_Region) is
      Unmapping : Unmap_Result;
      Completion : Synchronization_Result;
      Cleanup : Cleanup_Result;
   begin
      if Region.Current = Mapped then
         Unmap (Region, Unmapping);  --  The single submission; never repeated.
      end if;
      if Region.Current = Unmap_Pending then
         Synchronize (Region, Completion);
      end if;
      if Region.Current in Unmapped | Failed | Cleanup_Debt then
         Close (Region, Cleanup);
      end if;
      --  Still Mapped (rejected unmap) or Unmap_Pending (failed Finish or
      --  query): completion is unproven, so every reference is abandoned.
   exception
      when others => null;  --  Contained; the same fail-closed abandonment applies.
   end Finalize;
end OpenCL.Buffers.Mapping;
