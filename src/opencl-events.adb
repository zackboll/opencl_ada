--  SPDX-License-Identifier: Apache-2.0

with Ada.Unchecked_Deallocation;
with OpenCL.Queries;
with System;

package body OpenCL.Events is
   package CL renames Raw;
   package Q renames Command_Queues;
   package D renames Discovery;
   package R renames Results;
   use type CL.Context, CL.Event, CL.Int, CL.ULong, R.Outcome_Kind;

   No_Status : constant R.Runtime_Status := (Present => False);

   function Is_Open (Owner : Event) return Boolean is (Owner.ID /= CL.Null_Event);
   function Borrow (Owner : Event) return Identity is ((ID => Owner.ID));

   function Report (Code : CL.Int) return R.Outcome is
     (if Code = CL.Success then (R.Success, No_Status) else (R.Runtime_Failure, (True, Code)));

   function Holds_Samplers (Owner : Event) return Boolean is (Owner.Held /= null);

   procedure Free is new Ada.Unchecked_Deallocation (Sampler_Holds, Sampler_Holds_Access);

   procedure Abandon_Holds (Held : in out Sampler_Holds_Access) is
   begin
      Free (Held);
   end Abandon_Holds;

   procedure Release_Holds (Held : in out Sampler_Holds_Access; Result : out R.Outcome) is
      use type CL.Sampler;
      Code : CL.Int;
   begin
      Result := Report (CL.Success);
      if Held = null then
         return;
      end if;
      for Item of Held.all loop
         if Item /= CL.Null_Sampler then
            Code := CL.Release_Sampler (Item);
            if Code = CL.Success then
               Item := CL.Null_Sampler;
            elsif Result.Kind = R.Success then
               Result := Report (Code);
            end if;
         end if;
      end loop;
      if (for all Item of Held.all => Item = CL.Null_Sampler) then
         Free (Held);
      end if;
   end Release_Holds;

   --  A command that completed or terminated abnormally no longer uses its
   --  arguments. Without an event, no command was accepted for these holds.
   procedure Release_Finished (Owner : in out Event; Result : out R.Outcome) is
   begin
      if Is_Open (Owner) then
         declare
            Status : constant Execution_Statuses.Result := Execution_Status (Borrow (Owner));
         begin
            if Status.Kind /= R.Success then
               Result := (Status.Kind, Status.Status);
               return;
            elsif Status.Value.State not in Complete | Failed then
               Result := (R.Invalid_Argument, No_Status);
               return;
            end if;
         end;
      end if;
      Release_Holds (Owner.Held, Result);
   end Release_Finished;

   procedure Close (Owner : in out Event; Result : out R.Outcome) is
   begin
      if Owner.Held /= null then
         Release_Finished (Owner, Result);
         if Result.Kind /= R.Success then
            return;
         end if;
      end if;
      if Is_Open (Owner) then
         Result := Report (CL.Release_Event (Owner.ID));
         if Result.Kind = R.Success then
            Owner.ID := CL.Null_Event;
         end if;
      else
         Result := Report (CL.Success);
      end if;
   end Close;

   overriding procedure Finalize (Owner : in out Event) is
      Ignored : R.Outcome;
   begin
      Close (Owner, Ignored);
      if Owner.Held /= null then
         --  Never wait here. Leaving the native references is safe; releasing
         --  them under an unfinished command is not.
         Abandon_Holds (Owner.Held);
         Close (Owner, Ignored);
      end if;
   exception
      when others => null;
   end Finalize;

   procedure Acquire
     (Owner : in out Event; Enqueue : not null access function (Output : access CL.Event) return CL.Int;
      Result : out R.Outcome)
   is
      ID : aliased CL.Event := CL.Null_Event;
      Code : CL.Int;
   begin
      if Is_Open (Owner) or else Owner.Held /= null then
         Result := (R.Invalid_Argument, No_Status);
         return;
      end if;
      Code := Enqueue (ID'Access);
      if (ID = CL.Null_Event) = (Code = CL.Success) then
         --  A failed enqueue does not transfer a reference, even if it
         --  happens to write a non-null value. Do not release that value.
         Result := (R.Inconsistent_Response, (True, Code));
      elsif Code = CL.Success then
         Owner.ID := ID;
         Result := (R.Success, (True, Code));
      else
         Result := Report (Code);
      end if;
   end Acquire;

   function Live_Context (Value : CL.Context) return Boolean is (Value /= CL.Null_Context);
   function Any_Queue (Value : CL.Command_Queue) return Boolean is
      pragma Unreferenced (Value);
   begin
      return True;
   end Any_Queue;

   function Read_Context is new Queries.Read_Fixed (CL.Context, CL.Null_Context, Live_Context, Context_Identities);
   function Read_Queue is new Queries.Read_Fixed (CL.Command_Queue, CL.Null_Command_Queue, Any_Queue, Queue_Identities);
   package Native_Statuses is new R.Scalars (CL.Int);

   generic
      type Value is (<>);
      with package Output is new R.Scalars (Value);
      Selector : CL.Event_Info;
      Initial : Value := Value'First;
   function Read_Info (Item : Identity; Budget : D.Limits) return Output.Result;

   function Read_Info (Item : Identity; Budget : D.Limits) return Output.Result is
      function Valid (Data : Value) return Boolean is (Data'Valid);
      function Read is new Queries.Read_Fixed (Value, Initial, Valid, Output);
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T) return CL.Int is
        (CL.Get_Event_Info (Item.ID, Selector, Capacity, Data, Written));
   begin
      if Item.ID = CL.Null_Event then
         return Output.Failed (R.Invalid_Argument);
      end if;
      return Read (Query'Access, Budget.Max_Information_Bytes);
   end Read_Info;

   function Associated_Context (Item : Identity; Budget : D.Limits := D.Default_Limits)
                                return Context_Identities.Result is
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T) return CL.Int is
        (CL.Get_Event_Info (Item.ID, CL.Event_Context, Capacity, Data, Written));
   begin
      if Item.ID = CL.Null_Event then
         return Context_Identities.Failed (R.Invalid_Argument);
      end if;
      return Read_Context (Query'Access, Budget.Max_Information_Bytes);
   end Associated_Context;

   function Associated_Queue (Item : Identity; Budget : D.Limits := D.Default_Limits)
                              return Queue_Identities.Result is
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T) return CL.Int is
        (CL.Get_Event_Info (Item.ID, CL.Event_Command_Queue, Capacity, Data, Written));
   begin
      if Item.ID = CL.Null_Event then
         return Queue_Identities.Failed (R.Invalid_Argument);
      end if;
      return Read_Queue (Query'Access, Budget.Max_Information_Bytes);
   end Associated_Queue;

   function Read_Type is new Read_Info (CL.Command_Type, Command_Types, CL.Event_Command_Type);
   function Read_Count is new Read_Info (CL.UInt, Counts, CL.Event_Reference_Count);
   --  An unwritten value must not masquerade as a terminal negative status.
   function Read_Status is new Read_Info
     (CL.Int, Native_Statuses, CL.Event_Command_Execution_Status, Initial => CL.Int'Last);

   function Command_Type (Item : Identity; Budget : D.Limits := D.Default_Limits)
                           return Command_Types.Result renames Read_Type;
   function Reference_Count (Item : Identity; Budget : D.Limits := D.Default_Limits)
                              return Counts.Result renames Read_Count;

   function Execution_Status (Item : Identity; Budget : D.Limits := D.Default_Limits)
                               return Execution_Statuses.Result is
      Status : constant Native_Statuses.Result := Read_Status (Item, Budget);
   begin
      if Status.Kind /= R.Success then
         return Execution_Statuses.Failed (Status.Kind, Status.Status);
      end if;
      return (R.Success, No_Status,
              ((case Status.Value is
                   when CL.Queued    => Queued,
                   when CL.Submitted => Submitted,
                   when CL.Running   => Running,
                   when CL.Complete  => Complete,
                   when others       => (if Status.Value < 0 then Failed else Unrecognized)), Status.Value));
   end Execution_Status;

   function Profiling (Item : Identity; Stage : Profiling_Stage; Budget : D.Limits := D.Default_Limits)
                       return Timestamps.Result is
      Selectors : constant array (Profiling_Stage) of CL.Profiling_Info :=
        [Queued => CL.Profiling_Command_Queued, Submitted => CL.Profiling_Command_Submit,
         Start => CL.Profiling_Command_Start, Ended => CL.Profiling_Command_End];
      function Valid (Data : Timestamp) return Boolean is (Data'Valid);
      function Read is new Queries.Read_Fixed (Timestamp, 0, Valid, Timestamps);
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T) return CL.Int is
        (CL.Get_Event_Profiling_Info (Item.ID, Selectors (Stage), Capacity, Data, Written));
   begin
      if Item.ID = CL.Null_Event then
         return Timestamps.Failed (R.Invalid_Argument);
      end if;
      return Read (Query'Access, Budget.Max_Information_Bytes);
   end Profiling;

   type Native_List is array (Positive range <>) of aliased CL.Event with Convention => C;
   package Storage is new Queries.Scratch (Native_List);

   function List_Preflight (Items : Dependencies; Budget : Limits) return R.Outcome is
      --  An Integer-indexed array can have more elements than Integer'Last.
      --  Evaluate Length in a type wide enough for the full index span.
      Count : constant CL.ULong := CL.ULong (Items'Length);
   begin
      if Count > CL.ULong (Budget.Max_Events) or else Count > CL.ULong (CL.UInt'Last) then
         return (R.Resource_Limit, No_Status);
      end if;
      for Item of Items loop
         if Item.ID = CL.Null_Event then
            return (R.Invalid_Argument, No_Status);
         end if;
      end loop;
      return (R.Success, No_Status);
   end List_Preflight;

   procedure With_List
     (Items : Dependencies; Parent : CL.Context; Budget : Limits;
      Dispatch : not null access procedure
        (Count : CL.UInt; First : access constant CL.Event; Result : out R.Outcome);
      Result : out R.Outcome)
   is
      --  Preflight has bounded the count before this conversion/allocation.
      Count : constant Natural := Items'Length;
      Native : Storage.Owner;
      Expected : CL.Context := Parent;
      Index : Natural := 0;
   begin
      if Count = 0 then
         Dispatch (0, null, Result);
         return;
      end if;
      for Item of Items loop
         declare
            Context : constant Context_Identities.Result := Associated_Context (Item, Budget.Information);
         begin
            if Context.Kind /= R.Success then
               Result := (Context.Kind, Context.Status);
               return;
            elsif Expected = CL.Null_Context then
               Expected := Context.Value;
            elsif Expected /= Context.Value then
               Result := (R.Invalid_Argument, No_Status);
               return;
            end if;
         end;
      end loop;
      begin
         Native.Data := new Native_List (1 .. Count);
      exception
         when Storage_Error =>
            Result := (R.Resource_Limit, No_Status);
            return;
      end;
      for Item of Items loop
         Index := Index + 1;
         Native.Data (Index) := Item.ID;
      end loop;
      Dispatch (CL.UInt (Count), Native.Data (1)'Access, Result);
   end With_List;

   procedure Wait (Items : Dependencies; Result : out R.Outcome; Budget : Limits := Default_Limits) is
      procedure Dispatch (Count : CL.UInt; First : access constant CL.Event; Result : out R.Outcome) is
         Code : constant CL.Int := CL.Wait_For_Events (Count, First);
      begin
         Result := (if Code = CL.Success then (R.Success, (True, Code)) else Report (Code));
      end Dispatch;
   begin
      if Items'Length = 0 then
         Result := (R.Invalid_Argument, No_Status);
         return;
      end if;
      Result := List_Preflight (Items, Budget);
      if Result.Kind = R.Success then
         With_List (Items, CL.Null_Context, Budget, Dispatch'Access, Result);
      end if;
   end Wait;

   procedure Wait (Item : Identity; Result : out R.Outcome; Budget : Limits := Default_Limits) is
   begin
      Wait (Dependencies'[Item], Result, Budget);
   end Wait;

   procedure Wait (Owner : Event; Result : out R.Outcome; Budget : Limits := Default_Limits) is
   begin
      Wait (Borrow (Owner), Result, Budget);
   end Wait;

   type Enqueue_Kind is (Marker, Barrier);

   procedure Enqueue
     (Kind : Enqueue_Kind; Queue : Q.Command_Queue; After : Dependencies; Owner : in out Event;
      Result : out R.Outcome; Budget : Limits)
   is
      Parent : CL.Context := CL.Null_Context;
      procedure Dispatch (Count : CL.UInt; First : access constant CL.Event; Result : out R.Outcome) is
         function Call (Output : access CL.Event) return CL.Int is
           (case Kind is
               when Marker  => CL.Enqueue_Marker_With_Wait_List (Q.Borrow (Queue), Count, First, Output),
               when Barrier => CL.Enqueue_Barrier_With_Wait_List (Q.Borrow (Queue), Count, First, Output));
      begin
         Acquire (Owner, Call'Access, Result);
      end Dispatch;
   begin
      if not Q.Is_Open (Queue) or else Is_Open (Owner) then
         Result := (R.Invalid_Argument, No_Status);
         return;
      end if;
      Result := List_Preflight (After, Budget);
      if Result.Kind /= R.Success then
         return;
      end if;
      if After'Length /= 0 then
         declare
            Context : constant Q.Context_Identities.Result := Q.Associated_Context (Queue, Budget.Information);
         begin
            if Context.Kind /= R.Success then
               Result := (Context.Kind, Context.Status);
               return;
            end if;
            Parent := Context.Value;
         end;
      end if;
      With_List (After, Parent, Budget, Dispatch'Access, Result);
   end Enqueue;

   procedure Enqueue_Marker (Queue : Q.Command_Queue; After : Dependencies; Owner : in out Event;
                             Result : out R.Outcome; Budget : Limits := Default_Limits) is
   begin
      Enqueue (Marker, Queue, After, Owner, Result, Budget);
   end Enqueue_Marker;

   procedure Enqueue_Barrier (Queue : Q.Command_Queue; After : Dependencies; Owner : in out Event;
                              Result : out R.Outcome; Budget : Limits := Default_Limits) is
   begin
      Enqueue (Barrier, Queue, After, Owner, Result, Budget);
   end Enqueue_Barrier;
end OpenCL.Events;