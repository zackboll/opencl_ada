--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Queries;
with System;

package body OpenCL.Kernels.Argument_Info is
   package CL renames Raw;
   package D renames Discovery;
   package R renames Results;
   use type R.Outcome_Kind, CL.Int, CL.UInt, CL.Kernel_Arg_Type_Qualifier;

   function Is_Unavailable (Kind : R.Outcome_Kind; Status : R.Runtime_Status) return Boolean is
     (Kind = R.Runtime_Failure and then Status.Present and then Status.Code = CL.Kernel_Arg_Info_Not_Available);

   --  Every bit pattern is legal, including zero and all ones. Confirm
   --  immutable metadata using different initial bytes so even a partial
   --  write with a falsely correct size cannot pass as a future value.
   generic
      type Word is mod <>;
      with package Output is new R.Scalars (Word);
   function Confirm
     (Call : not null access function
        (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T) return CL.Int;
      Maximum : CL.Size_T) return Output.Result;

   function Confirm
     (Call : not null access function
        (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T) return CL.Int;
      Maximum : CL.Size_T) return Output.Result
   is
      function Valid (Value : Word) return Boolean is (Value'Valid);
      function First is new Queries.Read_Fixed (Word, 0, Valid, Output);
      function Second is new Queries.Read_Fixed (Word, Word'Last, Valid, Output);
      A : constant Output.Result := First (Call, Maximum);
      B : Output.Result;
   begin
      if A.Kind /= R.Success then
         return A;
      end if;
      B := Second (Call, Maximum);
      if B.Kind = R.Success and then A.Value /= B.Value then
         return Output.Failed (R.Inconsistent_Response);
      end if;
      return B;
   end Confirm;

   function Validate (Owner : Kernel; Index : Argument_Index; Budget : D.Limits) return R.Outcome is
      function Read_Count is new Confirm (D.Count, Counts);
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is (CL.Get_Kernel_Info (Borrow (Owner), CL.Kernel_Num_Args, Capacity, Data, Written));
      Count : Counts.Result;
   begin
      if not Is_Open (Owner) then
         return (Kind => R.Invalid_Argument, Status => <>);
      end if;
      Count := Read_Count (Query'Access, Budget.Max_Information_Bytes);
      if Count.Kind /= R.Success then
         return (Count.Kind, Count.Status);
      elsif Index >= Argument_Index (Count.Value) then
         return (Kind => R.Invalid_Argument, Status => <>);
      end if;
      return (Kind => R.Success, Status => <>);
   end Validate;

   function Text (Owner : Kernel; Index : Argument_Index; Budget : D.Limits; Selector : CL.Kernel_Arg_Info)
                  return R.Strings.Result is
      Check : constant R.Outcome := Validate (Owner, Index, Budget);
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is
        (CL.Get_Kernel_Arg_Info (Borrow (Owner), Index, Selector, Capacity, Data, Written));
   begin
      if Check.Kind /= R.Success then
         return R.Strings.Failed (Check.Kind, Check.Status);
      end if;
      return Queries.Read_String (Query'Access, Budget.Max_Information_Bytes, Budget.Max_Attempts);
   end Text;

   function Argument_Name
     (Owner : Kernel; Index : Argument_Index; Budget : D.Limits := D.Default_Limits)
      return R.Strings.Result is (Text (Owner, Index, Budget, CL.Kernel_Arg_Name));

   function Argument_Type_Name
     (Owner : Kernel; Index : Argument_Index; Budget : D.Limits := D.Default_Limits)
      return R.Strings.Result is (Text (Owner, Index, Budget, CL.Kernel_Arg_Type_Name));

   generic
      type Word is mod <>;
      type Info is private;
      with package Output is new R.Scalars (Info);
      Selector : CL.Kernel_Arg_Info;
      with function Decode (Value : Word) return Info;
   function Read (Owner : Kernel; Index : Argument_Index; Budget : D.Limits := D.Default_Limits) return Output.Result;

   function Read (Owner : Kernel; Index : Argument_Index; Budget : D.Limits := D.Default_Limits) return Output.Result is
      package Words is new R.Scalars (Word);
      function Fetch is new Confirm (Word, Words);
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is
        (CL.Get_Kernel_Arg_Info (Borrow (Owner), Index, Selector, Capacity, Data, Written));
      Check : constant R.Outcome := Validate (Owner, Index, Budget);
      Reply : Words.Result;
   begin
      if Check.Kind /= R.Success then
         return Output.Failed (Check.Kind, Check.Status);
      end if;
      Reply := Fetch (Query'Access, Budget.Max_Information_Bytes);
      if Reply.Kind /= R.Success then
         return Output.Failed (Reply.Kind, Reply.Status);
      end if;
      return (Kind => R.Success, Status => <>, Value => Decode (Reply.Value));
   end Read;

   function Address (Value : CL.Kernel_Arg_Address_Qualifier) return Address_Info is
     (Native => Value,
      Space => (case Value is
                   when CL.Kernel_Arg_Address_Global   => Global,
                   when CL.Kernel_Arg_Address_Local    => Local,
                   when CL.Kernel_Arg_Address_Constant => Constant_Space,
                   when CL.Kernel_Arg_Address_Private  => Private_Space,
                   when others                         => Unknown_Address));

   function Mode (Value : CL.Kernel_Arg_Access_Qualifier) return Access_Info is
     (Native => Value,
      Mode => (case Value is
                  when CL.Kernel_Arg_Access_Read_Only  => Read_Only,
                  when CL.Kernel_Arg_Access_Write_Only => Write_Only,
                  when CL.Kernel_Arg_Access_Read_Write => Read_Write,
                  when CL.Kernel_Arg_Access_None       => No_Access_Qualifier,
                  when others                          => Unknown_Access));

   Known : constant CL.Kernel_Arg_Type_Qualifier :=
     CL.Kernel_Arg_Type_Const or CL.Kernel_Arg_Type_Restrict or CL.Kernel_Arg_Type_Volatile;
   function Flags (Value : CL.Kernel_Arg_Type_Qualifier) return Type_Info is
     (Native       => Value,
      Unknown_Bits => Value and not Known,
      Is_Const     => (Value and CL.Kernel_Arg_Type_Const) /= 0,
      Is_Restrict  => (Value and CL.Kernel_Arg_Type_Restrict) /= 0,
      Is_Volatile  => (Value and CL.Kernel_Arg_Type_Volatile) /= 0);

   function Read_Address is new Read
     (CL.Kernel_Arg_Address_Qualifier, Address_Info, Addresses, CL.Kernel_Arg_Address_Qualifier_Info, Address);
   function Read_Mode is new Read
     (CL.Kernel_Arg_Access_Qualifier, Access_Info, Modes, CL.Kernel_Arg_Access_Qualifier_Info, Mode);
   function Read_Flags is new Read
     (CL.Kernel_Arg_Type_Qualifier, Type_Info, Qualifiers, CL.Kernel_Arg_Type_Qualifier_Info, Flags);

   function Address_Qualifier
     (Owner : Kernel; Index : Argument_Index; Budget : D.Limits := D.Default_Limits)
      return Addresses.Result renames Read_Address;
   function Access_Qualifier
     (Owner : Kernel; Index : Argument_Index; Budget : D.Limits := D.Default_Limits)
      return Modes.Result renames Read_Mode;
   function Type_Qualifiers
     (Owner : Kernel; Index : Argument_Index; Budget : D.Limits := D.Default_Limits)
      return Qualifiers.Result renames Read_Flags;
end OpenCL.Kernels.Argument_Info;
