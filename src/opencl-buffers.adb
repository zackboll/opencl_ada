--  SPDX-License-Identifier: Apache-2.0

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
   --  Both types are modular. Round-tripping detects truncation before use.
   function Fits_Native (Bytes : D.Byte_Count) return Boolean is
     (Bytes = D.Byte_Count (CL.Size_T'Mod (Bytes)));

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
   begin
      if not Q.Is_Open (Queue) or else not Is_Open (Owner) or else Length = 0 then
         return (Kind => R.Invalid_Argument, Status => <>);
      elsif not Fits_Native (Offset) or else not Fits_Native (Length)
        or else Length > D.Byte_Count (Max_Transfer_Bytes)
      then
         return (Kind => R.Resource_Limit, Status => <>);
      end if;

      declare
         Start : constant CL.Size_T := CL.Size_T (Offset);
         Count : constant CL.Size_T := CL.Size_T (Length);
         Extent : constant Sizes.Result := Size (Owner, Budget);
      begin
         if Extent.Kind /= R.Success then
            return (Kind => Extent.Kind, Status => Extent.Status);
         elsif Start > Extent.Value or else Count > Extent.Value - Start then
            return (Kind => R.Invalid_Argument, Status => <>);
         end if;

         declare
            Queue_Context : constant Q.Context_Identities.Result := Q.Associated_Context (Queue, Budget);
         begin
            if Queue_Context.Kind /= R.Success then
               return (Kind => Queue_Context.Kind, Status => Queue_Context.Status);
            end if;
            declare
               Memory_Context : constant Context_Identities.Result := Associated_Context (Owner, Budget);
            begin
               if Memory_Context.Kind /= R.Success then
                  return (Kind => Memory_Context.Kind, Status => Memory_Context.Status);
               elsif Queue_Context.Value /= Memory_Context.Value then
                  return (Kind => R.Invalid_Argument, Status => <>);
               end if;
            end;
         end;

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
end OpenCL.Buffers;