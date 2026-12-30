--  SPDX-License-Identifier: Apache-2.0

with Ada.Unchecked_Deallocation;
with Interfaces;
with Interfaces.C;
with OpenCL.Discovery.Borrowing;
with OpenCL.Queries;
with System;

package body OpenCL.Kernels is
   package C renames Interfaces.C;
   package CL renames Raw;
   package D renames Discovery;
   package Views renames D.Borrowing;
   package R renames Results;
   use type CL.Kernel, CL.Program, CL.Context, CL.Device_ID, CL.Int, CL.Size_T, CL.Mem, CL.Sampler, CL.UInt,
            Interfaces.Unsigned_32, Interfaces.Unsigned_64, R.Outcome_Kind;

   package Characters is new Queries.Scratch (C.char_array);

   function Is_Open (Owner : Kernel) return Boolean is (Owner.ID /= CL.Null_Kernel);
   function Borrow (Owner : Kernel) return CL.Kernel is (Owner.ID);
   function Has_Pending_Cleanup (Owner : Kernel) return Boolean is
     (Owner.Pending.Family /= No_Object or else (not Is_Open (Owner) and then Owner.Entries /= null));

   procedure Free is new Ada.Unchecked_Deallocation (Argument_Entry, Entry_Access);

   procedure Create
     (Owner : in out Kernel; On_Program : Programs.Program; Name : String;
      Result : out R.Outcome; Max_Name_Bytes : D.Native_Size := Default_Max_Name_Bytes)
   is
      Unwritten : constant CL.Int := CL.Int'First;
      Length : constant Interfaces.Unsigned_64 := Name'Length;
   begin
      if Is_Open (Owner) or else Has_Pending_Cleanup (Owner)
        or else not Programs.Is_Open (On_Program) or else Programs.Is_Failed_Link (On_Program)
        or else Length = 0
      then
         Result := (Kind => R.Invalid_Argument, Status => <>);
      elsif Length >= Interfaces.Unsigned_64 (Max_Name_Bytes)
        or else Length >= Interfaces.Unsigned_64 (Natural'Last)
      then
         --  Reserve one native byte and one representable allocation slot
         --  for the NUL before converting or adding to Length.
         Result := (Kind => R.Resource_Limit, Status => <>);
      elsif (for some Byte of Name => Byte = ASCII.NUL) then
         Result := (Kind => R.Invalid_Argument, Status => <>);
      else
         declare
            Bytes : Characters.Owner;
            Index : CL.Size_T := 0;
            Code : aliased CL.Int := Unwritten;
            ID : CL.Kernel;
         begin
            Bytes.Data := new C.char_array (0 .. CL.Size_T (Length));
            for Byte of Name loop
               Bytes.Data (Index) := C.To_C (Byte);
               Index := Index + 1;
            end loop;
            Bytes.Data (Index) := C.nul;
            ID := CL.Create_Kernel (Programs.Borrow (On_Program), Bytes.Data (0)'Access, Code'Access);
            if Code = Unwritten then
               Result := (Kind => R.Inconsistent_Response, Status => <>);
            elsif (ID = CL.Null_Kernel) = (Code = CL.Success) then
               --  An ambiguous reply establishes no reference to release.
               Result := (Kind => R.Inconsistent_Response, Status => (True, Code));
            elsif Code = CL.Success then
               Owner.ID := ID;
               Result := (Kind => R.Success, Status => (True, Code));
            else
               Result := (Kind => R.Runtime_Failure, Status => (True, Code));
            end if;
         end;
      end if;
   exception
      when Storage_Error =>
         Result := (Kind => R.Resource_Limit, Status => <>);
   end Create;

   procedure Retry_Cleanup (Owner : in out Kernel; Result : out R.Outcome) is
      --  Each obligation keeps its family until the matching release succeeds.
      procedure Release (Item : in out Reference) is
         Code : CL.Int;
      begin
         case Item.Family is
            when No_Object      => return;
            when Memory_Object  => Code := CL.Release_Mem_Object (Item.Memory);
            when Sampler_Object => Code := CL.Release_Sampler (Item.Sampler);
         end case;
         if Code = CL.Success then
            Item := (Family => No_Object);
         elsif Result.Kind = R.Success then
            Result := (R.Runtime_Failure, (True, Code));
         end if;
      end Release;

      Current : Entry_Access := Owner.Entries;
      Previous : Entry_Access;
   begin
      Result := (Kind => R.Success, Status => <>);
      Release (Owner.Pending);
      if not Is_Open (Owner) then
         while Current /= null loop
            Release (Current.Held);
            if Current.Held.Family = No_Object then
               declare
                  Next : constant Entry_Access := Current.Next;
               begin
                  if Previous = null then
                     Owner.Entries := Next;
                  else
                     Previous.Next := Next;
                  end if;
                  Free (Current);
                  Owner.Tracked := Owner.Tracked - 1;
                  Current := Next;
               end;
            else
               Previous := Current;
               Current := Current.Next;
            end if;
         end loop;
      end if;
   end Retry_Cleanup;

   procedure Close (Owner : in out Kernel; Result : out R.Outcome) is
   begin
      if Is_Open (Owner) then
         declare
            Code : constant CL.Int := CL.Release_Kernel (Owner.ID);
         begin
            if Code /= CL.Success then
               Result := (Kind => R.Runtime_Failure, Status => (True, Code));
               return;
            end if;
            Owner.ID := CL.Null_Kernel;
         end;
      end if;
      Retry_Cleanup (Owner, Result);
   end Close;

   overriding procedure Finalize (Owner : in out Kernel) is
      Ignored : R.Outcome;
      Current : Entry_Access;
   begin
      begin
         Close (Owner, Ignored);
      exception
         when others => null;
      end;
      --  Preserve the original one-attempt kernel finalization contract.
      --  If release failed, Retry_Cleanup attempts only the independent
      --  pending reference. It never releases live argument bindings.
      if Has_Pending_Cleanup (Owner) then
         begin
            Retry_Cleanup (Owner, Ignored);
         exception
            when others => null;
         end;
      end if;
      --  A refusing runtime can leave native references outstanding. If the
      --  kernel was never released, do not drop its potentially live objects.
      --  The Ada owner cannot be retried once gone; reclaim its Ada nodes.
      while Owner.Entries /= null loop
         Current := Owner.Entries;
         Owner.Entries := Current.Next;
         Free (Current);
      end loop;
   exception
      when others => null;
   end Finalize;

   generic
      type Value_Type is private;
      Initial : Value_Type;
      with function Valid (Value : Value_Type) return Boolean;
      with package Output is new R.Scalars (Value_Type);
      Selector : CL.Kernel_Info;
   function Get_Info (Owner : Kernel; Budget : D.Limits := D.Default_Limits) return Output.Result;

   function Get_Info (Owner : Kernel; Budget : D.Limits := D.Default_Limits) return Output.Result is
      function Fetch is new Queries.Read_Fixed (Value_Type, Initial, Valid, Output);
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is (CL.Get_Kernel_Info (Owner.ID, Selector, Capacity, Data, Written));
   begin
      if not Is_Open (Owner) then
         return Output.Failed (R.Invalid_Argument);
      end if;
      return Fetch (Query'Access, Budget.Max_Information_Bytes);
   end Get_Info;

   function Live_Context (ID : CL.Context) return Boolean is (ID /= CL.Null_Context);
   function Live_Program (ID : CL.Program) return Boolean is (ID /= CL.Null_Program);
   function Valid_Count (Value : D.Count) return Boolean is (Value'Valid);
   function Fetch_Context is new Get_Info
     (CL.Context, CL.Null_Context, Live_Context, Context_Identities, CL.Kernel_Context);
   function Fetch_Program is new Get_Info
     (CL.Program, CL.Null_Program, Live_Program, Program_Identities, CL.Kernel_Program);
   function Fetch_Args is new Get_Info (D.Count, 0, Valid_Count, Counts, CL.Kernel_Num_Args);
   function Fetch_Refs is new Get_Info (D.Count, 0, Valid_Count, Counts, CL.Kernel_Reference_Count);

   function Associated_Context (Owner : Kernel; Budget : D.Limits := D.Default_Limits)
                               return Context_Identities.Result renames Fetch_Context;
   function Associated_Program (Owner : Kernel; Budget : D.Limits := D.Default_Limits)
                               return Program_Identities.Result renames Fetch_Program;
   function Number_Of_Arguments (Owner : Kernel; Budget : D.Limits := D.Default_Limits)
                                 return Counts.Result renames Fetch_Args;
   function Reference_Count (Owner : Kernel; Budget : D.Limits := D.Default_Limits)
                             return Counts.Result renames Fetch_Refs;

   function Find (Owner : Kernel; Index : Argument_Index) return Entry_Access is
      Entry_Node : Entry_Access := Owner.Entries;
   begin
      while Entry_Node /= null and then Entry_Node.Index /= Index loop
         Entry_Node := Entry_Node.Next;
      end loop;
      return Entry_Node;
   end Find;

   function Validate_Index (Owner : Kernel; Index : Argument_Index; Budget : D.Limits) return R.Outcome is
      Count : constant Counts.Result := Number_Of_Arguments (Owner, Budget);
   begin
      if Count.Kind /= R.Success then
         return (Count.Kind, Count.Status);
      elsif Index >= Argument_Index (Count.Value) then
         return (Kind => R.Invalid_Argument, Status => <>);
      end if;
      return (Kind => R.Success, Status => <>);
   end Validate_Index;

   function Argument_State (Owner : Kernel; Index : Argument_Index; Budget : D.Limits := D.Default_Limits)
                            return Argument_States.Result
   is
      Check : constant R.Outcome := Validate_Index (Owner, Index, Budget);
      Node : Entry_Access;
   begin
      if Check.Kind /= R.Success then
         return Argument_States.Failed (Check.Kind, Check.Status);
      end if;
      Node := Find (Owner, Index);
      return (Kind => R.Success, Status => <>, Value => (if Node = null then (Kind => Unset) else Node.State));
   end Argument_State;

   function Number_Of_Assigned_Arguments (Owner : Kernel) return Counts.Result is
      Node : Entry_Access := Owner.Entries;
      Count : D.Count := 0;
   begin
      if not Is_Open (Owner) then
         return Counts.Failed (R.Invalid_Argument);
      end if;
      while Node /= null loop
         if Node.State.Kind in Scalar | Buffer | Local_Memory | Image | Sampler then
            Count := Count + 1;
         end if;
         Node := Node.Next;
      end loop;
      return (Kind => R.Success, Status => <>, Value => Count);
   end Number_Of_Assigned_Arguments;

   function Arguments_Ready (Owner : Kernel; Budget : D.Limits := D.Default_Limits) return Readiness.Result is
      Count : constant Counts.Result := Number_Of_Arguments (Owner, Budget);
      Known : D.Count;
   begin
      if Count.Kind /= R.Success then
         return Readiness.Failed (Count.Kind, Count.Status);
      end if;
      Known := Number_Of_Assigned_Arguments (Owner).Value;
      return (Kind => R.Success, Status => <>, Value => Known = Count.Value and then Known = D.Count (Owner.Tracked));
   end Arguments_Ready;

   function Bound_Local_Memory_Bytes (Owner : Kernel) return Memory_Sizes.Result is
      Node : Entry_Access := Owner.Entries;
      Total : D.Byte_Count := 0;
   begin
      if not Is_Open (Owner) then
         return Memory_Sizes.Failed (R.Invalid_Argument);
      end if;
      while Node /= null loop
         if Node.State.Kind = Uncertain then
            return Memory_Sizes.Failed (R.Inconsistent_Response);
         end if;
         Total := Total + Node.Local_Upper_Bound;
         Node := Node.Next;
      end loop;
      return (Kind => R.Success, Status => <>, Value => Total);
   end Bound_Local_Memory_Bytes;

   function Bound_Samplers (Owner : Kernel) return Sampler_Identities is
      Node : Entry_Access := Owner.Entries;
      Found : Sampler_Identities (1 .. Owner.Tracked);
      Last : Natural := 0;
   begin
      while Node /= null loop
         if Node.Held.Family = Sampler_Object then
            Last := Last + 1;
            Found (Last) := Node.Held.Sampler;
         end if;
         Node := Node.Next;
      end loop;
      return Found (1 .. Last);
   end Bound_Samplers;

   function Check_Context (Owner : Kernel; Value : Buffers.Buffer; Budget : D.Limits) return R.Outcome is
      K_Context : constant Context_Identities.Result := Associated_Context (Owner, Budget);
   begin
      if K_Context.Kind /= R.Success then
         return (K_Context.Kind, K_Context.Status);
      end if;
      declare
         B_Context : constant Buffers.Context_Identities.Result := Buffers.Associated_Context (Value, Budget);
      begin
         if B_Context.Kind /= R.Success then
            return (B_Context.Kind, B_Context.Status);
         elsif K_Context.Value /= B_Context.Value then
            return (Kind => R.Invalid_Argument, Status => <>);
         end if;
      end;
      return (Kind => R.Success, Status => <>);
   end Check_Context;

   function Check_Context (Owner : Kernel; Value : Images.Image; Budget : D.Limits) return R.Outcome is
      K_Context : constant Context_Identities.Result := Associated_Context (Owner, Budget);
   begin
      if K_Context.Kind /= R.Success then
         return (K_Context.Kind, K_Context.Status);
      end if;
      declare
         I_Context : constant Images.Context_Identities.Result := Images.Associated_Context (Value, Budget);
      begin
         if I_Context.Kind /= R.Success then
            return (I_Context.Kind, I_Context.Status);
         elsif K_Context.Value /= I_Context.Value then
            return (Kind => R.Invalid_Argument, Status => <>);
         end if;
      end;
      return (Kind => R.Success, Status => <>);
   end Check_Context;

   function Check_Context (Owner : Kernel; Value : Samplers.Sampler; Budget : D.Limits) return R.Outcome is
      K_Context : constant Context_Identities.Result := Associated_Context (Owner, Budget);
   begin
      if K_Context.Kind /= R.Success then
         return (K_Context.Kind, K_Context.Status);
      end if;
      declare
         S_Context : constant Samplers.Context_Identities.Result := Samplers.Associated_Context (Value, Budget);
      begin
         if S_Context.Kind /= R.Success then
            return (S_Context.Kind, S_Context.Status);
         elsif K_Context.Value /= S_Context.Value then
            return (Kind => R.Invalid_Argument, Status => <>);
         end if;
      end;
      return (Kind => R.Success, Status => <>);
   end Check_Context;

   function Check_Local_Budget
     (Owner : Kernel; Index : Argument_Index; Bytes : D.Byte_Count; Limits : Argument_Limits) return Boolean
   is
      Remaining : D.Byte_Count := Limits.Max_Local_Total_Bytes;
      Node : Entry_Access := Owner.Entries;
   begin
      if Bytes > Limits.Max_Local_Argument_Bytes or else Bytes > Remaining then
         return False;
      end if;
      Remaining := Remaining - Bytes;
      while Node /= null loop
         if Node.Index /= Index then
            --  For uncertain slots, budget for the old value still being set.
            if Node.Local_Upper_Bound > Remaining then
               return False;
            end if;
            Remaining := Remaining - Node.Local_Upper_Bound;
         end if;
         Node := Node.Next;
      end loop;
      return True;
   end Check_Local_Budget;

   pragma Compile_Time_Error (CL.Size_T'Size > D.Byte_Count'Size, "size_t wider than managed byte count");

   function Validate_Assignment (Owner : Kernel; Index : Argument_Index; Limits : Argument_Limits)
                                return R.Outcome is
   begin
      if not Is_Open (Owner) then
         return (Kind => R.Invalid_Argument, Status => <>);
      elsif Has_Pending_Cleanup (Owner) then
         return (Kind => R.Resource_Limit, Status => <>);
      end if;
      return Validate_Index (Owner, Index, Limits.Metadata);
   end Validate_Assignment;

   --  Only typed setters call this private transaction. Data belongs to the
   --  caller's stack and is never retained. No allocation after native retain.
   procedure Assign
     (Owner : in out Kernel; Index : Argument_Index; State : Binding_State;
      Size : CL.Size_T; Data : System.Address; Candidate : Reference;
      Result : in out Assignment_Result; Limits : Argument_Limits)
   is
      Node : Entry_Access;
      Created : Boolean := False;
      Code : CL.Int;

      procedure Discard_Reservation is
      begin
         if Created then
            Owner.Entries := Node.Next;
            Free (Node);
            Owner.Tracked := Owner.Tracked - 1;
         end if;
      end Discard_Reservation;
   begin
      Node := Find (Owner, Index);
      if Owner.Tracked > Limits.Max_Entries or else (Node = null and then Owner.Tracked = Limits.Max_Entries)
        or else (State.Kind = Local_Memory and then not Check_Local_Budget (Owner, Index, State.Bytes, Limits))
      then
         Result.Assignment := (Kind => R.Resource_Limit, Status => <>);
         return;
      end if;
      if Node = null then
         begin
            Node := new Argument_Entry'(Index, (Kind => Unset), (Family => No_Object), 0, Owner.Entries);
         exception
            when Storage_Error =>
               Result.Assignment := (Kind => R.Resource_Limit, Status => <>);
               return;
         end;
         Owner.Entries := Node;
         Owner.Tracked := Owner.Tracked + 1;
         Created := True;
      end if;

      if Candidate.Family /= No_Object then
         Code := (case Candidate.Family is
                     when Memory_Object  => CL.Retain_Mem_Object (Candidate.Memory),
                     when Sampler_Object => CL.Retain_Sampler (Candidate.Sampler),
                     when No_Object      => CL.Success);
         if Code /= CL.Success then
            Discard_Reservation;
            Result.Assignment := (R.Runtime_Failure, (True, Code));
            return;
         end if;
         Owner.Pending := Candidate;
      end if;

      Code := CL.Set_Kernel_Arg (Owner.ID, Index, Size, Data);
      if Code = CL.Success then
         --  Transfer the candidate to the slot and the superseded reference
         --  to the single cleanup slot, even for equal native identities.
         Owner.Pending := Node.Held;
         Node.Held := Candidate;
         Node.State := State;
         Node.Local_Upper_Bound := (if State.Kind = Local_Memory then State.Bytes else 0);
         Result.Assignment := (R.Success, (True, Code));
      else
         Result.Assignment := (R.Runtime_Failure, (True, Code));
         if Code in CL.Out_Of_Resources | CL.Out_Of_Host_Memory then
            --  The pinned contract permits the old value or no value, never
            --  the candidate. Keep the old reference and local upper bound.
            Node.State := (Kind => Uncertain);
         else
            Discard_Reservation;
         end if;
      end if;
      Retry_Cleanup (Owner, Result.Cleanup);
   end Assign;

   generic
      type Value_Type is private;
      Representation : Scalar_Representation;
   procedure Assign_Scalar
     (Owner : in out Kernel; Index : Argument_Index; Value : Value_Type;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits);

   procedure Assign_Scalar
     (Owner : in out Kernel; Index : Argument_Index; Value : Value_Type;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits)
   is
      Data : aliased constant Value_Type := Value;
   begin
      Result := (Assignment => Validate_Assignment (Owner, Index, Limits), others => <>);
      if Result.Assignment.Kind = R.Success then
         Assign (Owner, Index, (Scalar, Representation), Data'Size / System.Storage_Unit,
                 Data'Address, (Family => No_Object), Result, Limits);
      end if;
   end Assign_Scalar;

   procedure Set_Char is new Assign_Scalar (CL.Char, Signed_8);
   procedure Set_UChar is new Assign_Scalar (CL.UChar, Unsigned_8);
   procedure Set_Short is new Assign_Scalar (CL.Short, Signed_16);
   procedure Set_UShort is new Assign_Scalar (CL.UShort, Unsigned_16);
   procedure Set_Int is new Assign_Scalar (CL.Int, Signed_32);
   procedure Set_UInt is new Assign_Scalar (CL.UInt, Unsigned_32);
   procedure Set_Long is new Assign_Scalar (CL.Long, Signed_64);
   procedure Set_ULong is new Assign_Scalar (CL.ULong, Unsigned_64);
   procedure Set_Float is new Assign_Scalar (CL.Float, Binary_32);
   procedure Set_Double is new Assign_Scalar (CL.Double, Binary_64);

   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : CL.Char;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits) renames Set_Char;
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : CL.UChar;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits) renames Set_UChar;
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : CL.Short;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits) renames Set_Short;
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : CL.UShort;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits) renames Set_UShort;
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : CL.Int;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits) renames Set_Int;
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : CL.UInt;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits) renames Set_UInt;
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : CL.Long;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits) renames Set_Long;
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : CL.ULong;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits) renames Set_ULong;
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : CL.Float;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits) renames Set_Float;
   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : CL.Double;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits) renames Set_Double;

   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : Buffers.Buffer;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits)
   is
      Data : aliased constant CL.Mem := Buffers.Borrow (Value);
   begin
      Result := (others => <>);
      if not Buffers.Is_Open (Value) or else Data = CL.Null_Mem then
         return;
      end if;
      Result.Assignment := Validate_Assignment (Owner, Index, Limits);
      if Result.Assignment.Kind = R.Success then
         Result.Assignment := Check_Context (Owner, Value, Limits.Metadata);
      end if;
      if Result.Assignment.Kind = R.Success then
         Assign (Owner, Index, (Kind => Buffer), Data'Size / System.Storage_Unit, Data'Address,
                 (Memory_Object, Data), Result, Limits);
      end if;
   end Set_Argument;

   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : Images.Image;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits)
   is
      Handle : aliased constant CL.Mem := Images.Borrow (Value);
   begin
      Result := (others => <>);
      if not Images.Is_Open (Value) or else Handle = CL.Null_Mem then
         return;
      end if;
      Result.Assignment := Validate_Assignment (Owner, Index, Limits);
      if Result.Assignment.Kind = R.Success then
         Result.Assignment := Check_Context (Owner, Value, Limits.Metadata);
      end if;
      if Result.Assignment.Kind = R.Success then
         Assign (Owner, Index, (Kind => Image), Handle'Size / System.Storage_Unit, Handle'Address,
                 (Memory_Object, Handle), Result, Limits);
      end if;
   end Set_Argument;

   procedure Set_Argument
     (Owner : in out Kernel; Index : Argument_Index; Value : Samplers.Sampler;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits)
   is
      --  A cl_sampler is its own type: it is never passed or released as cl_mem.
      Object : aliased constant CL.Sampler := Samplers.Borrow (Value);
   begin
      Result := (others => <>);
      if not Samplers.Is_Open (Value) or else Object = CL.Null_Sampler then
         return;
      end if;
      Result.Assignment := Validate_Assignment (Owner, Index, Limits);
      if Result.Assignment.Kind = R.Success then
         Result.Assignment := Check_Context (Owner, Value, Limits.Metadata);
      end if;
      if Result.Assignment.Kind = R.Success then
         Assign (Owner, Index, (Kind => Sampler), Object'Size / System.Storage_Unit, Object'Address,
                 (Sampler_Object, Object), Result, Limits);
      end if;
   end Set_Argument;

   procedure Set_Local_Argument
     (Owner : in out Kernel; Index : Argument_Index; Bytes : D.Byte_Count;
      Result : out Assignment_Result; Limits : Argument_Limits := Default_Argument_Limits) is
      Native_Bytes : constant CL.Size_T := CL.Size_T'Mod (Bytes);
   begin
      Result := (Assignment => Validate_Assignment (Owner, Index, Limits), others => <>);
      if Result.Assignment.Kind /= R.Success then
         return;
      elsif Bytes = 0 then
         Result.Assignment := (Kind => R.Invalid_Argument, Status => <>);
      elsif D.Byte_Count (Native_Bytes) /= Bytes then
         Result.Assignment := (Kind => R.Resource_Limit, Status => <>);
      else
         Assign (Owner, Index, (Local_Memory, Bytes), Native_Bytes, System.Null_Address,
                 (Family => No_Object), Result, Limits);
      end if;
   end Set_Local_Argument;

   function Get_String (Owner : Kernel; Selector : CL.Kernel_Info; Budget : D.Limits)
                        return R.Strings.Result
   is
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is (CL.Get_Kernel_Info (Owner.ID, Selector, Capacity, Data, Written));
   begin
      if not Is_Open (Owner) then
         return R.Strings.Failed (R.Invalid_Argument);
      end if;
      return Queries.Read_String (Query'Access, Budget.Max_Information_Bytes, Budget.Max_Attempts);
   end Get_String;

   function Function_Name (Owner : Kernel; Budget : D.Limits := D.Default_Limits) return R.Strings.Result is
      Reply : constant R.Strings.Result := Get_String (Owner, CL.Kernel_Function_Name, Budget);
   begin
      if Reply.Kind = R.Success and then Reply.Length = 0 then
         return R.Strings.Failed (R.Inconsistent_Response);
      end if;
      return Reply;
   end Function_Name;

   function Attributes (Owner : Kernel; Budget : D.Limits := D.Default_Limits) return R.Strings.Result is
     (Get_String (Owner, CL.Kernel_Attributes, Budget));

   generic
      type Value_Type is private;
      Initial : Value_Type;
      with function Valid (Value : Value_Type) return Boolean;
      with package Output is new R.Scalars (Value_Type);
      Selector : CL.Kernel_Work_Group_Info;
   function Get_Work_Group_Info
     (Owner : Kernel; Device : D.Device; Budget : D.Limits := D.Default_Limits) return Output.Result;

   function Get_Work_Group_Info
     (Owner : Kernel; Device : D.Device; Budget : D.Limits := D.Default_Limits) return Output.Result
   is
      ID : constant CL.Device_ID := Views.Borrow (Device);
      function Fetch is new Queries.Read_Fixed (Value_Type, Initial, Valid, Output);
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is (CL.Get_Kernel_Work_Group_Info (Owner.ID, ID, Selector, Capacity, Data, Written));
   begin
      if not Is_Open (Owner) or else ID = CL.Null_Device then
         return Output.Failed (R.Invalid_Argument);
      end if;
      return Fetch (Query'Access, Budget.Max_Information_Bytes);
   end Get_Work_Group_Info;

   pragma Compile_Time_Error
     (Work_Group_Dimensions'Component_Size /= CL.Size_T'Object_Size
        or else Work_Group_Dimensions'Object_Size /= 3 * CL.Size_T'Object_Size
        or else Work_Group_Dimensions'Alignment < CL.Size_T'Alignment,
      "Work_Group_Dimensions must match size_t[3]");

   function Valid_Size (Value : D.Native_Size) return Boolean is (Value'Valid);
   function Valid_Memory (Value : D.Byte_Count) return Boolean is (Value'Valid);
   function Valid_Dimensions (Value : Work_Group_Dimensions) return Boolean is
     (for all Extent of Value => Extent'Valid);

   function Fetch_Size is new Get_Work_Group_Info
     (D.Native_Size, 0, Valid_Size, Sizes, CL.Kernel_Work_Group_Size);
   function Fetch_Dimensions is new Get_Work_Group_Info
     (Work_Group_Dimensions, [others => 0], Valid_Dimensions, Dimension_Results, CL.Kernel_Compile_Work_Group_Size);
   function Fetch_Local is new Get_Work_Group_Info
     (D.Byte_Count, 0, Valid_Memory, Memory_Sizes, CL.Kernel_Local_Mem_Size);
   function Fetch_Preferred is new Get_Work_Group_Info
     (D.Native_Size, 0, Valid_Size, Sizes, CL.Kernel_Preferred_Work_Group_Size_Multiple);
   function Fetch_Private is new Get_Work_Group_Info
     (D.Byte_Count, 0, Valid_Memory, Memory_Sizes, CL.Kernel_Private_Mem_Size);

   function Work_Group_Size
     (Owner : Kernel; Device : D.Device; Budget : D.Limits := D.Default_Limits) return Sizes.Result renames Fetch_Size;
   function Compile_Work_Group_Size
     (Owner : Kernel; Device : D.Device; Budget : D.Limits := D.Default_Limits)
      return Dimension_Results.Result renames Fetch_Dimensions;
   function Local_Memory_Size
     (Owner : Kernel; Device : D.Device; Budget : D.Limits := D.Default_Limits)
      return Memory_Sizes.Result renames Fetch_Local;
   function Preferred_Work_Group_Size_Multiple
     (Owner : Kernel; Device : D.Device; Budget : D.Limits := D.Default_Limits)
      return Sizes.Result renames Fetch_Preferred;
   function Private_Memory_Size
     (Owner : Kernel; Device : D.Device; Budget : D.Limits := D.Default_Limits)
      return Memory_Sizes.Result renames Fetch_Private;
end OpenCL.Kernels;