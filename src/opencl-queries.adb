--  SPDX-License-Identifier: Apache-2.0

with Ada.Unchecked_Deallocation;
with Interfaces;
with System.Storage_Elements;

package body OpenCL.Queries is
   use type CL.Int, CL.Size_T, CL.UInt, Interfaces.Unsigned_64;
   use type R.Outcome_Kind;
   use type System.Storage_Elements.Integer_Address;

   No_Status : constant R.Runtime_Status := (Present => False);

   function From_Runtime (Code : CL.Int) return R.Runtime_Status is
     ((Present => True, Code => Code));

   function Failure (Code : CL.Int) return R.Outcome is
     (Kind => R.Runtime_Failure, Status => From_Runtime (Code));

   function Aligned (Data : System.Address; Alignment : Positive) return Boolean is
     (System.Storage_Elements.To_Integer (Data) mod
        System.Storage_Elements.Integer_Address (Alignment) = 0);

   function Fits (Length : CL.Size_T; Width : Positive; Maximum : CL.Size_T)
                  return Boolean is
     (Length <= Maximum / CL.Size_T (Width)
      and then Length <= CL.Size_T (Natural'Last / Width));
   --  Check the product by division before computing it. The latter bound
   --  also protects conversions to the Ada index and addressable byte count.

   package body Scratch is
      procedure Free is new Ada.Unchecked_Deallocation (Buffer, Pointer);
      overriding procedure Finalize (Object : in out Owner) is
      begin
         Free (Object.Data);
      end Finalize;
   end Scratch;

   function Read_Fixed
     (Call : not null access function
        (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
         return CL.Int;
      Maximum : Interfaces.C.size_t) return Output.Result
   is
      Data : aliased Value_Type := Initial;
      Width : constant CL.Size_T := Data'Size / System.Storage_Unit;
      Written : aliased CL.Size_T := 0;
      Status : CL.Int;
   begin
      if Width > Maximum then
         return (Kind => R.Resource_Limit, Status => No_Status);
      elsif Width = 0 or else Data'Size mod System.Storage_Unit /= 0
        or else not Aligned (Data'Address, Value_Type'Alignment)
      then
         return (Kind => R.Inconsistent_Response, Status => No_Status);
      end if;
      Status := Call (Width, Data'Address, Written'Access);
      if Status /= CL.Success then
         return Output.Failed (R.Runtime_Failure, From_Runtime (Status));
      elsif Written /= Width or else not Valid (Data) then
         return (Kind => R.Inconsistent_Response, Status => No_Status);
      end if;
      return (Kind => R.Success, Status => No_Status, Value => Data);
   end Read_Fixed;

   package body Fixed is
      function Valid (Value : Scalar) return Boolean is (Value'Valid);
      function Fetch is new Read_Fixed (Scalar, Scalar'First, Valid, Output);
      function Read
        (Call : not null access function
           (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
            return CL.Int;
         Maximum : Interfaces.C.size_t) return Output.Result renames Fetch;
   end Fixed;

   function Probe
     (Call : not null access function
        (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
         return CL.Int;
      Bytes : out CL.Size_T; Require_Count : Boolean := False) return R.Outcome
   is
      Written : aliased CL.Size_T := (if Require_Count then CL.Size_T'Last else 0);
      Status : constant CL.Int := Call (0, System.Null_Address, Written'Access);
   begin
      Bytes := Written;
      if Status /= CL.Success then
         return Failure (Status);
      elsif Require_Count and then Written = CL.Size_T'Last then
         return (Kind => R.Inconsistent_Response, Status => No_Status);
      end if;
      return (Kind => R.Success, Status => No_Status);
   end Probe;

   function Read_Buffer
     (Call : not null access function
        (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
         return CL.Int;
      Capacity : CL.Size_T; Data : System.Address; Written : out CL.Size_T;
      Grow : out Boolean) return R.Outcome
   is
      Actual : aliased CL.Size_T := CL.Size_T'Last;
      Status : constant CL.Int := Call (Capacity, Data, Actual'Access);
      New_Size : CL.Size_T;
   begin
      Written := Actual;
      Grow := False;
      if Status = CL.Success then
         if Actual > Capacity then
            return (Kind => R.Inconsistent_Response, Status => No_Status);
         end if;
         return (Kind => R.Success, Status => No_Status);
      end if;

      --  CL_INVALID_VALUE can also mean an unrelated failure. Retry only
      --  if a successful size probe confirms the buffer was too small.
      if Status = CL.Invalid_Value then
         declare
            Check : constant R.Outcome := Probe (Call, New_Size);
         begin
            Grow := Check.Kind = R.Success and then New_Size > Capacity;
            if Grow then
               Written := New_Size;
            end if;
         end;
      end if;
      return Failure (Status);
   end Read_Buffer;

   function Read_String
     (Call : not null access function
        (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
         return CL.Int;
      Maximum : Interfaces.C.size_t; Attempts : Positive) return Strings.Result
   is
      package C renames Interfaces.C;
      use type C.char;
      package Heap is new Scratch (C.char_array);
      Bytes, Written : CL.Size_T;
      State : R.Outcome := Probe (Call, Bytes);
      Grow : Boolean;
   begin
      if State.Kind /= R.Success then
         return Strings.Failed (State.Kind, State.Status);
      end if;
      for Attempt in 1 .. Attempts loop
         if Bytes = 0 then
            return (Kind => R.Inconsistent_Response, Length => 0, Status => No_Status);
         elsif not Fits (Bytes, 1, Maximum) then
            return (Kind => R.Resource_Limit, Length => 0, Status => No_Status);
         end if;
         declare
            Buffer : Heap.Owner;
         begin
            --  An unwritten prefix byte remains NUL; an unwritten final
            --  byte remains non-NUL. Only publish an exact-size fill.
            Buffer.Data := new C.char_array'(0 .. Bytes - 1 => C.nul);
            Buffer.Data (Bytes - 1) := C.To_C ('?');
            State := Read_Buffer (Call, Bytes, Buffer.Data (0)'Address, Written, Grow);
            if Grow then
               if not Fits (Written, 1, Maximum) then
                  return (Kind => R.Resource_Limit, Length => 0, Status => State.Status);
               end if;
               Bytes := Written;
            elsif State.Kind /= R.Success then
               return Strings.Failed (State.Kind, State.Status);
            else
               if Written = 0 or else Buffer.Data (Written - 1) /= C.nul then
                  return (Kind => R.Inconsistent_Response, Length => 0, Status => No_Status);
               end if;
               if Written > 1 then
                  for Index in 0 .. Written - 2 loop
                     if Buffer.Data (Index) = C.nul then
                        return (Kind => R.Inconsistent_Response, Length => 0, Status => No_Status);
                     end if;
                  end loop;
               end if;
               if Written = Bytes then
                  return (Kind => R.Success, Length => Natural (Written - 1), Status => No_Status,
                          Value => C.To_Ada (Buffer.Data.all));
               end if;
               --  Shrinkage can put the terminator in a slot initialized
               --  to NUL. Confirm it with a fill at the shorter capacity.
               Bytes := Written;
            end if;
         end;
      end loop;
      return (Kind => R.Retry_Exhausted, Length => 0, Status => State.Status);
   exception
      when Storage_Error =>
         return (Kind => R.Resource_Limit, Length => 0, Status => No_Status);
   end Read_String;

   function Read_Array
     (Call : not null access function
        (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
         return CL.Int;
      Maximum : Interfaces.C.size_t; Attempts : Positive;
      Shape : access function return Dimensions.Result := null;
      Max_Elements : Natural := Natural'Last;
      Exact_Bytes : Boolean := False) return Output.Result
   is
      type C_Array is array (Positive range <>) of aliased Element with Convention => C;
      package Heap is new Scratch (C_Array);
      Width : constant Positive := C_Array'Component_Size / System.Storage_Unit;
      Bytes, Written : CL.Size_T;
      State : R.Outcome;
      Last_Status : R.Runtime_Status := No_Status;
      Count : Dimensions.Result;
      Grow : Boolean;

      function Bounded (Length : CL.Size_T) return Boolean is
         (Length <= Maximum and then Length / CL.Size_T (Width) <= CL.Size_T (Max_Elements)
          and then Fits (Length / CL.Size_T (Width), Width, Maximum));

      function Matches (Length : CL.Size_T; Elements : CL.UInt) return Boolean is
        (Interfaces.Unsigned_64 (Length / CL.Size_T (Width)) = Interfaces.Unsigned_64 (Elements));

      function Check_Shape_Change return R.Outcome is
         Current : constant Dimensions.Result := Shape.all;
      begin
         if Current.Kind /= R.Success then
            return (Kind => Current.Kind, Status => Current.Status);
         elsif Current.Value = Count.Value then
            return (Kind => R.Inconsistent_Response, Status => No_Status);
         end if;
         return (Kind => R.Success, Status => No_Status);
      end Check_Shape_Change;
   begin
      if C_Array'Component_Size /= Element'Object_Size
        or else C_Array'Component_Size mod System.Storage_Unit /= 0
      then
         return (Kind => R.Inconsistent_Response, Length => 0, Status => No_Status);
      end if;
      for Attempt in 1 .. Attempts loop
         Grow := False;
         if Shape /= null then
            Count := Shape.all;
            if Count.Kind /= R.Success then
               return Output.Failed (Count.Kind, Count.Status);
            elsif Interfaces.Unsigned_64 (Count.Value) >
              Interfaces.Unsigned_64 (CL.Size_T'Min (Maximum / CL.Size_T (Width),
                                                   CL.Size_T (Natural'Min (Max_Elements, Natural'Last / Width))))
            then
               return (Kind => R.Resource_Limit, Length => 0, Status => No_Status);
            end if;
         end if;
         State := Probe (Call, Bytes, Require_Count => Exact_Bytes);
         if State.Kind /= R.Success then
            return Output.Failed (State.Kind, State.Status);
         elsif Bytes mod CL.Size_T (Width) /= 0 then
            return (Kind => R.Inconsistent_Response, Length => 0, Status => No_Status);
         elsif not Bounded (Bytes) then
            return (Kind => R.Resource_Limit, Length => 0, Status => No_Status);
         elsif Shape /= null and then not Matches (Bytes, Count.Value) then
            State := Check_Shape_Change;
         elsif Bytes = 0 then
            return (Kind => R.Success, Length => 0, Status => No_Status, Value => []);
         else
            declare
               Buffer : Heap.Owner;
            begin
               Buffer.Data := new C_Array'(1 .. Natural (Bytes / CL.Size_T (Width)) => Initial);
               if not Aligned (Buffer.Data (1)'Address, Element'Alignment) then
                  return (Kind => R.Inconsistent_Response, Length => 0, Status => No_Status);
               end if;
               State := Read_Buffer (Call, Bytes, Buffer.Data (1)'Address, Written, Grow);
               if Grow then
                  if Written mod CL.Size_T (Width) /= 0 then
                     return (Kind => R.Inconsistent_Response, Length => 0, Status => State.Status);
                  elsif not Bounded (Written) then
                     return (Kind => R.Resource_Limit, Length => 0, Status => State.Status);
                  end if;
                  Last_Status := State.Status;
               elsif State.Kind /= R.Success then
                  return Output.Failed (State.Kind, State.Status);
               elsif Written mod CL.Size_T (Width) /= 0 then
                  return (Kind => R.Inconsistent_Response, Length => 0, Status => No_Status);
               elsif Shape /= null and then not Matches (Written, Count.Value) then
                  State := Check_Shape_Change;
               elsif Exact_Bytes and then Written < Bytes then
                  null;  --  Re-probe; only a complete fill or empty probe can succeed.
               else
                  declare
                     Length : constant Natural := Natural (Written / CL.Size_T (Width));
                  begin
                     for Index in 1 .. Length loop
                         if not Is_Valid (Buffer.Data (Index)) then
                           return (Kind => R.Inconsistent_Response, Length => 0, Status => No_Status);
                        end if;
                     end loop;
                     return (Kind => R.Success, Length => Length, Status => No_Status,
                             Value => Sequence (Buffer.Data (1 .. Length)));
                  end;
               end if;
            end;
         end if;
         if not Grow then
            if State.Kind /= R.Success then
               return Output.Failed (State.Kind, State.Status);
            end if;
            Last_Status := No_Status;
         end if;
      end loop;
      return (Kind => R.Retry_Exhausted, Length => 0, Status => Last_Status);
   exception
      when Storage_Error =>
         return (Kind => R.Resource_Limit, Length => 0, Status => No_Status);
   end Read_Array;

   function Enumerate
     (Call : not null access function (Capacity : CL.UInt; Values : access Handle;
                                       Total : access CL.UInt) return CL.Int;
      Maximum : Natural; Attempts : Positive) return Output.Result
   is
      type C_Array is array (Positive range <>) of aliased Handle with Convention => C;
      package Heap is new Scratch (C_Array);
      Width : constant Natural := C_Array'Component_Size / System.Storage_Unit;
      --  An untouched count must not masquerade as a successful empty list.
      --  This sentinel is above the representational bound on our targets.
      Count : aliased CL.UInt := CL.UInt'Last;
      Capacity : CL.UInt;
      Status : CL.Int;

      function State return R.Outcome is
        (if Status = Empty_Code then (Kind => Empty_Kind, Status => From_Runtime (Status))
         elsif Status /= CL.Success then Failure (Status)
         elsif Count = 0 then (Kind => Empty_Kind, Status => No_Status)
         elsif Interfaces.Unsigned_64 (Count) >
           Interfaces.Unsigned_64 (Natural'Min (Maximum, Natural'Last / Width))
         then (Kind => R.Resource_Limit, Status => No_Status)
         else (Kind => R.Success, Status => No_Status));

      Current : R.Outcome;
   begin
      if Width = 0 or else C_Array'Component_Size /= Handle'Object_Size
        or else C_Array'Component_Size mod System.Storage_Unit /= 0
      then
         return Output.Failed (R.Inconsistent_Response);
      end if;
      Status := Call (0, null, Count'Access);
      Current := State;
      for Attempt in 1 .. Attempts loop
         if Current.Kind /= R.Success then
            return Output.Failed (Current.Kind, Current.Status);
         end if;

         declare
            Buffer : Heap.Owner;
         begin
            Capacity := Count;
            Count := CL.UInt'Last;
            Buffer.Data := new C_Array'(1 .. Natural (Capacity) => Null_Handle);
            if not Aligned (Buffer.Data (1)'Address, Handle'Alignment) then
               return (Kind => R.Inconsistent_Response, Length => 0, Status => No_Status);
            end if;
            Status := Call (Capacity, Buffer.Data (1)'Access, Count'Access);
            Current := State;
            if Current.Kind /= R.Success then
               return Output.Failed (Current.Kind, Current.Status);
            elsif Count <= Capacity then
               for Index in 1 .. Natural (Count) loop
                  if Buffer.Data (Index) = Null_Handle then
                     return (Kind => R.Inconsistent_Response, Length => 0, Status => No_Status);
                  end if;
               end loop;
               return (Kind => R.Success, Length => Natural (Count), Status => No_Status,
                       Value => [for Index in 1 .. Natural (Count) => Wrap (Buffer.Data (Index))]);
            end if;
         end;
      end loop;
      return (Kind => R.Retry_Exhausted, Length => 0, Status => No_Status);
   exception
      when Storage_Error =>
         return (Kind => R.Resource_Limit, Length => 0, Status => No_Status);
   end Enumerate;
end OpenCL.Queries;