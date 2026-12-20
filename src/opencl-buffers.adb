--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Buffer_Ranges;
with OpenCL.Queries;
with System;

package body OpenCL.Buffers is
   package CL renames Raw;
   package D renames Discovery;
   package Q renames Command_Queues;
   package R renames Results;
   use type CL.Context, CL.Int, CL.Mem, CL.Size_T, D.Byte_Count, R.Outcome_Kind;

   pragma Compile_Time_Error (System.Storage_Unit /= 8, "buffer transfers require octet storage");
   pragma Compile_Time_Error (CL.Size_T'Size > D.Byte_Count'Size, "size_t exceeds the Ada byte count");
   pragma Compile_Time_Error (Integer'Size >= D.Byte_Count'Size, "array length exceeds the Ada byte count");

   Unwritten : constant CL.Int := CL.Int'First;
   function Fits_Native (Bytes : D.Byte_Count) return Boolean renames Buffer_Ranges.Fits_Native;

   function Is_Open (Owner : Buffer) return Boolean is (Owner.ID /= CL.Null_Mem);
   function Borrow (Owner : Buffer) return CL.Mem is (Owner.ID);

   function Report (Code : CL.Int) return R.Outcome is
     (if Code = CL.Success then (Kind => R.Success, Status => <>)
      else (Kind => R.Runtime_Failure, Status => (True, Code)));

   procedure Create
     (Owner : in out Buffer; On_Context : Contexts.Context;
      Bytes : D.Byte_Count; Mode : Kernel_Access; Result : out R.Outcome)
   is
      Parent : constant CL.Context := Contexts.Borrow (On_Context);
      Flags  : constant Flag_Mask :=
        (case Mode is when Read_Write => CL.Mem_Read_Write,
                      when Read_Only  => CL.Mem_Read_Only,
                      when Write_Only => CL.Mem_Write_Only);
      Code : aliased CL.Int := Unwritten;
      ID   : CL.Mem;
   begin
      if Is_Open (Owner) or else Parent = CL.Null_Context or else Bytes = 0 then
         Result := (Kind => R.Invalid_Argument, Status => <>);
         return;
      elsif not Fits_Native (Bytes) then
         Result := (Kind => R.Resource_Limit, Status => <>);
         return;
      end if;

      ID := CL.Create_Buffer (Parent, Flags, CL.Size_T (Bytes), System.Null_Address, Code'Access);
      if Code = Unwritten then
         Result := (Kind => R.Inconsistent_Response, Status => <>);
      elsif (ID = CL.Null_Mem) = (Code = CL.Success) then
         --  A contradictory result does not transfer ownership.
         Result := (Kind => R.Inconsistent_Response, Status => (True, Code));
      elsif Code = CL.Success then
         Owner.ID := ID;
         Result := Report (Code);
      else
         Result := Report (Code);
      end if;
   end Create;

   procedure Close (Owner : in out Buffer; Result : out R.Outcome) is
   begin
      if Is_Open (Owner) then
         Result := Report (CL.Release_Mem_Object (Owner.ID));
         if Result.Kind = R.Success then
            Owner.ID := CL.Null_Mem;
         end if;
      else
         Result := Report (CL.Success);
      end if;
   end Close;

   overriding procedure Finalize (Owner : in out Buffer) is
      Ignored : R.Outcome;
   begin
      Close (Owner, Ignored);
   exception
      when others => null;
   end Finalize;

   generic
      type Value_Type is private;
      Initial : Value_Type;
      with function Valid (Value : Value_Type) return Boolean;
      with package Output is new R.Scalars (Value_Type);
      Selector : CL.Mem_Info;
   function Get_Info (Owner : Buffer; Budget : D.Limits := D.Default_Limits) return Output.Result;

   function Get_Info (Owner : Buffer; Budget : D.Limits := D.Default_Limits) return Output.Result is
      function Fetch is new Queries.Read_Fixed (Value_Type, Initial, Valid, Output);
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T) return CL.Int is
        (CL.Get_Mem_Object_Info (Owner.ID, Selector, Capacity, Data, Written));
   begin
      if not Is_Open (Owner) then
         return Output.Failed (R.Invalid_Argument);
      end if;
      return Fetch (Query'Access, Budget.Max_Information_Bytes);
   end Get_Info;

   function Nonzero (Value : CL.Size_T) return Boolean is (Value /= 0);
   function Valid_Mask (Value : Flag_Mask) return Boolean is (Value'Valid);
   function Valid_Kind (Value : Memory_Kind) return Boolean is (Value'Valid);
   function Valid_Count (Value : D.Count) return Boolean is (Value'Valid);
   function Live_Context (Value : Context_Identity) return Boolean is (Value /= CL.Null_Context);

   function Fetch_Size is new Get_Info (CL.Size_T, 0, Nonzero, Sizes, CL.Mem_Size);
   function Fetch_Flags is new Get_Info (Flag_Mask, 0, Valid_Mask, Masks, CL.Mem_Flags_Info);
   function Fetch_Type is new Get_Info (Memory_Kind, 0, Valid_Kind, Kinds, CL.Mem_Type);
   function Fetch_Count is new Get_Info (D.Count, 0, Valid_Count, Counts, CL.Mem_Reference_Count);
   function Fetch_Context is new Get_Info
     (Context_Identity, CL.Null_Context, Live_Context, Context_Identities, CL.Mem_Context);

   function Size (Owner : Buffer; Budget : D.Limits := D.Default_Limits) return Sizes.Result renames Fetch_Size;
   function Flags (Owner : Buffer; Budget : D.Limits := D.Default_Limits) return Masks.Result renames Fetch_Flags;
   function Object_Type (Owner : Buffer; Budget : D.Limits := D.Default_Limits) return Kinds.Result renames Fetch_Type;
   function Reference_Count (Owner : Buffer; Budget : D.Limits := D.Default_Limits)
                             return Counts.Result renames Fetch_Count;
   function Associated_Context (Owner : Buffer; Budget : D.Limits := D.Default_Limits)
                                return Context_Identities.Result renames Fetch_Context;

   type Transfer_Direction is (To_Device, From_Device);

   function Transfer
     (Direction : Transfer_Direction; Queue : Q.Command_Queue; Owner : Buffer;
      Offset, Length : D.Byte_Count; Data : System.Address;
      Max_Transfer_Bytes : D.Native_Size; Budget : D.Limits) return R.Outcome
   is
      --  Validation is shared with the nonblocking managed transfer owner.
      Check : constant Buffer_Ranges.Validation_Report :=
        Buffer_Ranges.Validate (Queue, Owner, Offset, Length, Max_Transfer_Bytes, Budget);
   begin
      if Check.Validation.Kind /= R.Success then
         return Check.Validation;
      end if;

      declare
         Start : constant CL.Size_T := Check.Offset;
         Count : constant CL.Size_T := Check.Count;
      begin
         return Report
           (case Direction is
               when To_Device   => CL.Enqueue_Write_Buffer
                 (Q.Borrow (Queue), Owner.ID, CL.True_Value, Start, Count, Data, 0, null, null),
               when From_Device => CL.Enqueue_Read_Buffer
                 (Q.Borrow (Queue), Owner.ID, CL.True_Value, Start, Count, Data, 0, null, null));
      end;
   end Transfer;

   procedure Write
     (Queue : Q.Command_Queue; Owner : Buffer; Offset : D.Byte_Count;
      Host : aliased in Byte_Array; Result : out R.Outcome;
      Max_Transfer_Bytes : D.Native_Size := Default_Max_Transfer_Bytes; Budget : D.Limits := D.Default_Limits)
   is
   begin
      Result := Transfer (To_Device, Queue, Owner, Offset, Host'Length,
                          (if Host'Length = 0 then System.Null_Address else Host (Host'First)'Address),
                          Max_Transfer_Bytes, Budget);
   end Write;

   procedure Read
     (Queue : Q.Command_Queue; Owner : Buffer; Offset : D.Byte_Count;
      Host : aliased in out Byte_Array; Result : out R.Outcome;
      Max_Transfer_Bytes : D.Native_Size := Default_Max_Transfer_Bytes; Budget : D.Limits := D.Default_Limits)
   is
   begin
      Result := Transfer (From_Device, Queue, Owner, Offset, Host'Length,
                          (if Host'Length = 0 then System.Null_Address else Host (Host'First)'Address),
                          Max_Transfer_Bytes, Budget);
   end Read;

   --  Synchronous device commands ------------------------------------------

   Validated : constant Command_Result :=
     (State => Not_Enqueued, Rejected_At => No_Rejection,
      Validation => (Kind => R.Success, Status => <>), others => <>);

   function Reject
     (Step : Command_Step; Kind : R.Failure_Kind := R.Invalid_Argument;
      Status : R.Runtime_Status := (Present => False)) return Command_Result is
     ((State => Not_Enqueued, Rejected_At => Step, Validation => (Kind, Status), others => <>));

   --  Full-width modular byte counts: compare differences, never sums.
   function Overlaps (First, Second, Length : D.Byte_Count) return Boolean is
     (if First <= Second then Second - First < Length else First - Second < Length);

   function Check_Range
     (Owner : Buffer; Offset, Length : CL.Size_T; Step : Command_Step; Budget : D.Limits)
      return Command_Result
   is
      Extent : constant Sizes.Result := Size (Owner, Budget);
   begin
      if Extent.Kind /= R.Success then
         return Reject (Step, Extent.Kind, Extent.Status);
      elsif Offset > Extent.Value or else Length > Extent.Value - Offset then
         return Reject (Step);
      end if;
      return Validated;
   end Check_Range;

   function Check_Context
     (Owner : Buffer; Expected : CL.Context; Step : Command_Step; Budget : D.Limits) return Command_Result
   is
      Actual : constant Context_Identities.Result := Associated_Context (Owner, Budget);
   begin
      if Actual.Kind /= R.Success then
         return Reject (Step, Actual.Kind, Actual.Status);
      elsif Actual.Value /= Expected then
         return Reject (Step);
      end if;
      return Validated;
   end Check_Context;

   --  Query the queue context, then each buffer's context against it.
   function Check_Contexts
     (Queue : Q.Command_Queue; Source : Buffer; Destination : Buffer; Copying : Boolean; Budget : D.Limits)
      return Command_Result
   is
      Parent : constant Q.Context_Identities.Result := Q.Associated_Context (Queue, Budget);
      Result : Command_Result;
   begin
      if Parent.Kind /= R.Success then
         return Reject (Queue_Context, Parent.Kind, Parent.Status);
      end if;
      if Copying then
         Result := Check_Context (Source, Parent.Value, Source_Context, Budget);
         if Result.Validation.Kind /= R.Success then
            return Result;
         end if;
      end if;
      return Check_Context (Destination, Parent.Value, Destination_Context, Budget);
   end Check_Contexts;

   --  Record an enqueue status; synchronize only an accepted command.
   procedure Complete (Queue : Q.Command_Queue; Code : CL.Int; Result : in out Command_Result) is
   begin
      Result.Enqueue_Status := (True, Code);
      if Code /= CL.Success then
         Result.State := Enqueue_Failed;
         return;
      end if;
      declare
         Completion : constant CL.Int := CL.Finish (Q.Borrow (Queue));
      begin
         Result.Finish_Status := (True, Completion);
         Result.State := (if Completion = CL.Success then Completed else Completion_Unknown);
      end;
   end Complete;

   procedure Copy
     (Queue : Q.Command_Queue; Source, Destination : Buffer;
      Source_Offset, Destination_Offset, Length : D.Byte_Count;
      Result : out Command_Result;
      Max_Transfer_Bytes : D.Native_Size := Default_Max_Transfer_Bytes; Budget : D.Limits := D.Default_Limits)
   is
   begin
      if not Q.Is_Open (Queue) or else not Is_Open (Source) or else not Is_Open (Destination) then
         Result := Reject (Owners);
      elsif Length = 0 then
         Result := Reject (Zero_Length);
      elsif not Fits_Native (Source_Offset) or else not Fits_Native (Destination_Offset)
        or else not Fits_Native (Length)
      then
         Result := Reject (Representation, R.Resource_Limit);
      elsif Length > D.Byte_Count (Max_Transfer_Bytes) then
         Result := Reject (Transfer_Limit, R.Resource_Limit);
      elsif Source.ID = Destination.ID and then Overlaps (Source_Offset, Destination_Offset, Length) then
         Result := Reject (Overlap);
      else
         declare
            From  : constant CL.Size_T := CL.Size_T (Source_Offset);
            To    : constant CL.Size_T := CL.Size_T (Destination_Offset);
            Count : constant CL.Size_T := CL.Size_T (Length);
         begin
            Result := Check_Range (Source, From, Count, Source_Range, Budget);
            if Result.Validation.Kind = R.Success then
               Result := Check_Range (Destination, To, Count, Destination_Range, Budget);
            end if;
            if Result.Validation.Kind = R.Success then
               Result := Check_Contexts (Queue, Source, Destination, True, Budget);
            end if;
            if Result.Validation.Kind = R.Success then
               Complete (Queue, CL.Enqueue_Copy_Buffer
                           (Q.Borrow (Queue), Source.ID, Destination.ID, From, To, Count, 0, null, null),
                         Result);
            end if;
         end;
      end if;
   end Copy;

   procedure Fill
     (Queue : Q.Command_Queue; Owner : Buffer; Pattern : aliased in Byte_Array;
      Offset, Length : D.Byte_Count; Result : out Command_Result;
      Max_Transfer_Bytes : D.Native_Size := Default_Max_Transfer_Bytes; Budget : D.Limits := D.Default_Limits)
   is
      Width : constant D.Byte_Count := Pattern'Length;
   begin
      if not Q.Is_Open (Queue) or else not Is_Open (Owner) then
         Result := Reject (Owners);
      elsif Length = 0 then
         Result := Reject (Zero_Length);
      elsif Width not in 1 | 2 | 4 | 8 | 16 | 32 | 64 | 128 then
         Result := Reject (Pattern_Size);
      elsif not Fits_Native (Offset) or else not Fits_Native (Length) then
         Result := Reject (Representation, R.Resource_Limit);
      elsif Offset mod Width /= 0 or else Length mod Width /= 0 then
         Result := Reject (Alignment);
      elsif Length > D.Byte_Count (Max_Transfer_Bytes) then
         Result := Reject (Transfer_Limit, R.Resource_Limit);
      else
         declare
            Start : constant CL.Size_T := CL.Size_T (Offset);
            Count : constant CL.Size_T := CL.Size_T (Length);
         begin
            Result := Check_Range (Owner, Start, Count, Destination_Range, Budget);
            if Result.Validation.Kind = R.Success then
               Result := Check_Contexts (Queue, Owner, Owner, False, Budget);
            end if;
            if Result.Validation.Kind = R.Success then
               Complete (Queue, CL.Enqueue_Fill_Buffer
                           (Q.Borrow (Queue), Owner.ID, Pattern (Pattern'First)'Address, CL.Size_T (Width),
                            Start, Count, 0, null, null),
                         Result);
            end if;
         end;
      end if;
   end Fill;
end OpenCL.Buffers;