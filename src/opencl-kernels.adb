--  SPDX-License-Identifier: Apache-2.0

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
   use type CL.Kernel, CL.Program, CL.Context, CL.Device_ID, CL.Int, CL.Size_T,
            Interfaces.Unsigned_64, R.Outcome_Kind;

   package Characters is new Queries.Scratch (C.char_array);

   function Is_Open (Owner : Kernel) return Boolean is (Owner.ID /= CL.Null_Kernel);
   function Borrow (Owner : Kernel) return CL.Kernel is (Owner.ID);

   procedure Create
     (Owner : in out Kernel; On_Program : Programs.Program; Name : String;
      Result : out R.Outcome; Max_Name_Bytes : D.Native_Size := Default_Max_Name_Bytes)
   is
      Unwritten : constant CL.Int := CL.Int'First;
      Length : constant Interfaces.Unsigned_64 := Name'Length;
   begin
      if Is_Open (Owner) or else not Programs.Is_Open (On_Program) or else Length = 0 then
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
      Result := (Kind => R.Success, Status => <>);
   end Close;

   overriding procedure Finalize (Owner : in out Kernel) is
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