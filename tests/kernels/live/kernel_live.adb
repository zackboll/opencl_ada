--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Environment_Variables;
with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Contexts;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;
with System;

procedure Kernel_Live is
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package DD renames D.Devices;
   package P renames OpenCL.Programs;
   package K renames OpenCL.Kernels;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   package IC renames Interfaces.C;
   use Ada.Text_IO;
   Simulator : constant Boolean := Ada.Command_Line.Argument_Count = 1 and then
     Ada.Command_Line.Argument (1) = "--oclgrind-21.10";
   use type CL.Context, CL.Program, CL.Kernel, CL.Int, CL.Size_T, CL.UInt, D.Count, D.Byte_Count,
            K.Work_Group_Dimensions, R.Outcome_Kind;
   Unit : constant := System.Storage_Unit;

   Source : constant String :=
     "__kernel void zero_args(void) {}" & ASCII.LF &
     "__kernel void add(__global const int *a, __global const int *b, __global int *out) {" & ASCII.LF &
     "    size_t i = get_global_id(0); out[i] = a[i] + b[i];" & ASCII.LF & "}" & ASCII.LF &
     "__attribute__((reqd_work_group_size(2, 3, 1))) __kernel void required(void) {}";

   procedure Check (Label : String; Result : R.Outcome) is
   begin
      if Result.Kind /= R.Success then
         raise Program_Error with Label & ": " & Result.Kind'Image &
           (if Result.Status.Present then " OpenCL" & Result.Status.Code'Image else "");
      end if;
   end Check;

   procedure Check_Native (Label : String; Result : R.Outcome; Code : CL.Int) is
   begin
      pragma Assert (Result.Kind = R.Runtime_Failure and then Result.Status.Present and then
                     Result.Status.Code = Code, Label & " returned " & Result.Kind'Image &
                       (if Result.Status.Present then Result.Status.Code'Image else " without native status"));
   end Check_Native;

   function Raw_Text (Native : CL.Kernel; Key : CL.Kernel_Info) return String is
      Length, Written : aliased CL.Size_T := 0;
      use type IC.char;
   begin
      pragma Assert (CL.Get_Kernel_Info (Native, Key, 0, System.Null_Address, Length'Access) = CL.Success);
      pragma Assert (Length in 1 .. 65_536);
      declare
         Value : aliased IC.char_array (0 .. Length - 1);
      begin
         pragma Assert (CL.Get_Kernel_Info (Native, Key, Length, Value (0)'Address, Written'Access) = CL.Success
                        and then Written = Length and then Value (Length - 1) = IC.nul);
         return IC.To_Ada (Value);
      end;
   end Raw_Text;

   procedure Metadata (Owner : K.Kernel; PID : CL.Program; CID : CL.Context; Dev : D.Device;
                       Expected_Name : String; Expected_Args : CL.UInt; Required : K.Work_Group_Dimensions;
                       Report : Boolean := False) is
      Native : constant CL.Kernel := K.Borrow (Owner);
      Device : constant CL.Device_ID := D.Borrowing.Borrow (Dev);
      Context : aliased CL.Context := CL.Null_Context;
      Program : aliased CL.Program := CL.Null_Program;
      Args, Refs : aliased CL.UInt := 0;
      Size, Preferred : aliased CL.Size_T := 0;
      Local, Private_Size : aliased CL.ULong := 0;
      type Native_Triple is array (0 .. 2) of CL.Size_T with Convention => C;
      Dims : aliased Native_Triple := [others => CL.Size_T'Last];
      Written : aliased CL.Size_T := 0;
      Name : constant R.Strings.Result := K.Function_Name (Owner);
      Compare_Attributes : constant Boolean := not Simulator or else Expected_Name /= "required";

      procedure Info (Key : CL.Kernel_Info; Bytes : CL.Size_T; Out_Value : System.Address) is
      begin
         Written := 0;
         pragma Assert (CL.Get_Kernel_Info (Native, Key, Bytes, Out_Value, Written'Access) = CL.Success
                        and then Written = Bytes);
      end Info;

      procedure Group (Key : CL.Kernel_Work_Group_Info; Bytes : CL.Size_T; Out_Value : System.Address) is
      begin
         Written := 0;
         pragma Assert (CL.Get_Kernel_Work_Group_Info (Native, Device, Key, Bytes, Out_Value, Written'Access)
                        = CL.Success and then Written = Bytes);
      end Group;
   begin
      Check ("function name", (Name.Kind, Name.Status));
      pragma Assert (Name.Value = Expected_Name and then Name.Value = Raw_Text (Native, CL.Kernel_Function_Name));
      if Compare_Attributes then
         declare
            Attributes : constant R.Strings.Result := K.Attributes (Owner);
         begin
            Check ("attributes", (Attributes.Kind, Attributes.Status));
            pragma Assert (Attributes.Value = Raw_Text (Native, CL.Kernel_Attributes));
            if Report then
               Put_Line ("  attribute bytes:" & Attributes.Length'Image);
            end if;
         end;
      end if;
      Info (CL.Kernel_Context, Context'Size / Unit, Context'Address);
      Info (CL.Kernel_Program, Program'Size / Unit, Program'Address);
      Info (CL.Kernel_Num_Args, Args'Size / Unit, Args'Address);
      Info (CL.Kernel_Reference_Count, Refs'Size / Unit, Refs'Address);
      pragma Assert (Context = CID and then K.Associated_Context (Owner).Value = Context);
      pragma Assert (Program = PID and then K.Associated_Program (Owner).Value = Program);
      pragma Assert (Args = Expected_Args and then K.Number_Of_Arguments (Owner).Value = D.Count (Args));
      pragma Assert (K.Reference_Count (Owner).Value = D.Count (Refs));
      Group (CL.Kernel_Work_Group_Size, Size'Size / Unit, Size'Address);
      Group (CL.Kernel_Preferred_Work_Group_Size_Multiple, Preferred'Size / Unit, Preferred'Address);
      Group (CL.Kernel_Local_Mem_Size, Local'Size / Unit, Local'Address);
      Group (CL.Kernel_Private_Mem_Size, Private_Size'Size / Unit, Private_Size'Address);
      Group (CL.Kernel_Compile_Work_Group_Size, Dims'Size / Unit, Dims'Address);
      pragma Assert (K.Work_Group_Size (Owner, Dev).Value = Size);
      pragma Assert (K.Preferred_Work_Group_Size_Multiple (Owner, Dev).Value = Preferred);
      pragma Assert (K.Local_Memory_Size (Owner, Dev).Value = D.Byte_Count (Local));
      pragma Assert (K.Private_Memory_Size (Owner, Dev).Value = D.Byte_Count (Private_Size));
      pragma Assert (K.Compile_Work_Group_Size (Owner, Dev).Value = Required and then
                     Required = [Dims (0), Dims (1), Dims (2)]);
      if Report then
         Put_Line ("PoCL kernel " & Name.Value & ": args" & Args'Image & "; work-group" & Size'Image &
                   "; preferred" & Preferred'Image & "; local bytes" & Local'Image & "; private bytes" &
                   Private_Size'Image & "; compile dimensions" & Dims (0)'Image & Dims (1)'Image & Dims (2)'Image);
      end if;
   end Metadata;

   procedure Cycle (Platform : D.Platform; Device : D.Device; Explicit, Report : Boolean) is
      Zero, Add, Required : K.Kernel;
      CID : CL.Context;
      PID : CL.Program;
      Result : R.Outcome;
   begin
      declare
         Context : C.Context;
      begin
         C.Create (Context, Platform, [Device], Result);
         Check ("create context", Result);
         CID := C.Borrow (Context);
         declare
            Program : P.Program;
         begin
            P.Create_From_Source (Program, Context, Source, Result);
            Check ("create source", Result);
            PID := P.Borrow (Program);
            K.Create (Zero, Program, "zero_args", Result);
            if Simulator then
               declare
                  Code : aliased CL.Int := CL.Success;
                  Name : aliased IC.char_array := IC.To_C ("zero_args");
               begin
                  pragma Assert (CL.Create_Kernel (PID, Name (Name'First)'Access, Code'Access) = CL.Null_Kernel);
                  Check_Native ("unbuilt source: exact native error", Result, Code);
                  pragma Assert (Code = CL.Invalid_Kernel_Name, "review simulator unbuilt-program disposition");
                  if Report then
                     Put_Line ("FAIL: Oclgrind unbuilt program returns native -46, not specified -45");
                  end if;
               end;
            else
               Check_Native ("unbuilt source", Result, CL.Invalid_Program_Executable);
            end if;
            pragma Assert (not K.Is_Open (Zero));
            Check ("build program", P.Build (Program, [Device], "-cl-std=CL1.2"));
            K.Create (Zero, Program, "not_in_program", Result);
            Check_Native ("invalid kernel name", Result, CL.Invalid_Kernel_Name);
            pragma Assert (not K.Is_Open (Zero));
            K.Create (Zero, Program, "zero_args", Result);
            Check ("create zero_args", Result);
            K.Create (Add, Program, "add", Result);
            Check ("create add", Result);
            K.Create (Required, Program, "required", Result);
            Check ("create required", Result);
            if not Simulator then
               Check_Native ("rebuild with attached kernels", P.Build (Program, [Device]), CL.Invalid_Operation);
            end if;
            if Explicit then
               P.Close (Program, Result);
               Check ("close originating program", Result);
               pragma Assert (not P.Is_Open (Program));
            end if;
         end;
         Metadata (Zero, PID, CID, Device, "zero_args", 0, [0, 0, 0], Report);
         if Explicit then
            C.Close (Context, Result);
            Check ("close originating context", Result);
            pragma Assert (not C.Is_Open (Context));
         end if;
      end;
      Metadata (Zero, PID, CID, Device, "zero_args", 0, [0, 0, 0]);
      K.Close (Zero, Result);
      Check ("close zero_args", Result);
      Metadata (Add, PID, CID, Device, "add", 3, [0, 0, 0], Report);
      Metadata (Required, PID, CID, Device, "required", 0, [2, 3, 1], Report);
      if Explicit then
         declare
            Native : constant CL.Kernel := K.Borrow (Add);
         begin
            pragma Assert (Native /= CL.Null_Kernel and then CL.Retain_Kernel (Native) = CL.Success);
            K.Close (Add, Result);
            Check ("close add with external native reference", Result);
            pragma Assert (not K.Is_Open (Add) and then Raw_Text (Native, CL.Kernel_Function_Name) = "add");
            pragma Assert (CL.Release_Kernel (Native) = CL.Success);
         end;
         K.Close (Required, Result);
         Check ("close required", Result);
      end if;
   end Cycle;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   pragma Assert (Ada.Command_Line.Argument_Count = 0 or else Simulator, "unexpected kernel test argument");
   Check ("platform discovery", (Platforms.Kind, Platforms.Status));
   for Platform of Platforms.Value loop
      declare
         Name : constant R.Strings.Result := D.Platforms.Name (Platform);
      begin
         if Name.Kind = R.Success and then Name.Value = Ada.Environment_Variables.Value
           ("OPENCL_QUALIFICATION_PLATFORM", "Portable Computing Language")
         then
            declare
               Devices : constant DD.Lists.Result := DD.Enumerate (Platform, DD.CPU);
            begin
               Check ("PoCL CPU discovery", (Devices.Kind, Devices.Status));
               declare
                  Device : constant D.Device := Devices.Value (1);
                  Max_Group : constant DD.Sizes.Result := DD.Max_Work_Group_Size (Device);
                  Max_Items : constant DD.Work_Items.Result := DD.Max_Work_Item_Sizes (Device);
               begin
                  pragma Assert (Max_Group.Value >= 6 and then Max_Items.Length >= 3 and then
                                 Max_Items.Value (1) >= 2 and then Max_Items.Value (2) >= 3);
                  Put_Line ("Kernel PoCL platform: " & Name.Value & " / " & D.Platforms.Version (Platform).Value);
                  Put_Line ("Kernel PoCL CPU: " & DD.Name (Device).Value & " / driver " & DD.Driver_Version (Device).Value);
                  Put_Line ("PoCL device-wide maximum work-group size:" & Max_Group.Value'Image);
                  for Iteration in 1 .. 4 loop
                     Cycle (Platform, Device, Iteration mod 2 = 1, Iteration = 1);
                  end loop;
                  Put_Line ("PoCL preserved creation statuses: missing executable" & CL.Invalid_Program_Executable'Image &
                            ", missing name" & CL.Invalid_Kernel_Name'Image & "; rebuild while attached" &
                            CL.Invalid_Operation'Image);
                  Put_Line ("PASS: four native PoCL kernel cycles; explicit close and finalization; no execution");
                  return;
               end;
            end;
         end if;
      end;
   end loop;
   raise Program_Error with "PoCL CPU device not found";
end Kernel_Live;