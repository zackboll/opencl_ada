--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Environment_Variables;
with Ada.Text_IO;
with Ada.Unchecked_Deallocation;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Execution;
with OpenCL.Kernels;
with OpenCL.Programs.Binaries;
with OpenCL.Raw;
with OpenCL.Results;
with System;

procedure Program_Binary_Live is
   package B renames OpenCL.Buffers;
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package DD renames D.Devices;
   package E renames OpenCL.Execution;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package PB renames OpenCL.Programs.Binaries;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   use Ada.Text_IO;
   use type B.Byte, B.Byte_Array, CL.Context, CL.Int, CL.Size_T, D.Count, D.Device, E.Execution_State,
            PB.Binary_Class, PB.Creation_State, PB.Export_State, R.Outcome_Kind;

   N : constant := 64;
   Source : constant String :=
     "__kernel void triple(__global const uchar *a, __global uchar *out) {" & ASCII.LF &
     "    size_t i = get_global_id(0); out[i] = (uchar)(3 * a[i] + 1);" & ASCII.LF & "}";

   type Binary_Access is access B.Byte_Array;
   procedure Free is new Ada.Unchecked_Deallocation (B.Byte_Array, Binary_Access);

   procedure Check (Condition : Boolean; Label : String) is
   begin
      if not Condition then
         raise Program_Error with Label;
      end if;
   end Check;

   procedure Check (Label : String; Result : R.Outcome) is
   begin
      Check (Result.Kind = R.Success, Label & ": " & Result.Kind'Image &
               (if Result.Status.Present then " OpenCL" & Result.Status.Code'Image else ""));
   end Check;

   function References (Context : C.Context) return D.Count is
      Reply : constant C.Counts.Result := C.Reference_Count (Context);
   begin
      Check ("context references", (Reply.Kind, Reply.Status));
      return Reply.Value;
   end References;

   function Size_Of (Program : P.Program; Device : D.Device) return Natural is
      Reply : constant PB.Sizes.Result := PB.Binary_Size (Program, Device);
   begin
      Check ("binary size", (Reply.Kind, Reply.Status));
      return Natural (Reply.Value);
   end Size_Of;

   function Export (Program : P.Program; Device : D.Device) return Binary_Access is
      --  A nonstandard lower bound for every live export.
      Binary : constant Binary_Access := new B.Byte_Array (-9 .. Size_Of (Program, Device) - 10);
      Result : PB.Export_Result;
   begin
      PB.Export_Binary (Program, Device, Binary.all, Result);
      Check (Result.State = PB.Exported and then Result.Length = Binary'Length,
             "export: " & Result.State'Image & " " & Result.Outcome.Kind'Image);
      return Binary;
   end Export;

   --  Independent of the managed child: raw selectors on a single-device program.
   procedure Native_Compare (Program : P.Program; Binary : B.Byte_Array) is
      Size : aliased CL.Size_T := 0;
      Written : aliased CL.Size_T := 0;
   begin
      Check (CL.Get_Program_Info (P.Borrow (Program), CL.Program_Binary_Sizes, Size'Size / 8, Size'Address,
                                  Written'Access) = CL.Success, "native size query");
      Check (Size = CL.Size_T (Binary'Length), "native size differs");
      declare
         Native : constant Binary_Access := new B.Byte_Array (1 .. Binary'Length);
         Slot : aliased System.Address := Native (1)'Address;
      begin
         Check (CL.Get_Program_Info (P.Borrow (Program), CL.Program_Binaries, Slot'Size / 8, Slot'Address,
                                     Written'Access) = CL.Success, "native binary query");
         Check (Native.all = Binary, "managed and native binaries differ");
      end;
   end Native_Compare;

   procedure Execute (Context : C.Context; Device : D.Device; Program : P.Program) is
      Queue : Q.Command_Queue;
      Kernel : K.Kernel;
      Input, Output : B.Buffer;
      Host_In : aliased constant B.Byte_Array := [for I in 0 .. N - 1 => B.Byte ((5 * I + 3) mod 256)];
      Host_Out : aliased B.Byte_Array := [0 .. N - 1 => 0];
      Result : R.Outcome;
      Assigned : K.Assignment_Result;
   begin
      Q.Create (Queue, Context, Device, (others => <>), Q.Legacy, Result); Check ("queue", Result);
      K.Create (Kernel, Program, "triple", Result); Check ("kernel from imported program", Result);
      B.Create (Input, Context, N, B.Read_Only, Result); Check ("input", Result);
      B.Create (Output, Context, N, B.Write_Only, Result); Check ("output", Result);
      B.Write (Queue, Input, 0, Host_In, Result); Check ("write", Result);
      K.Set_Argument (Kernel, 0, Input, Assigned); Check ("argument 0", Assigned.Assignment);
      K.Set_Argument (Kernel, 1, Output, Assigned); Check ("argument 1", Assigned.Assignment);
      Check (E.Run (Queue, Kernel, [N]).State = E.Completed, "execution");
      B.Read (Queue, Output, 0, Host_Out, Result); Check ("read", Result);
      for I in Host_Out'Range loop
         Check (Host_Out (I) = B.Byte ((3 * Integer (Host_In (I)) + 1) mod 256), "result mismatch" & I'Image);
      end loop;
      K.Close (Kernel, Result); Check ("close kernel", Result);
      B.Close (Output, Result); Check ("close output", Result);
      B.Close (Input, Result); Check ("close input", Result);
      Q.Close (Queue, Result); Check ("close queue", Result);
   end Execute;

   procedure Round_Trip (Platform : D.Platform; Device : D.Device) is
      Context : C.Context;
      Binary : Binary_Access;
      Result : R.Outcome;
      Baseline : D.Count;
      Zeros : Natural := 0;
   begin
      C.Create (Context, Platform, [Device], Result); Check ("context", Result);
      Baseline := References (Context);
      declare
         Program : P.Program;
      begin
         P.Create_From_Source (Program, Context, Source, Result); Check ("source", Result);
         declare
            Early : constant PB.Size_Lists.Result := PB.Binary_Sizes (Program);
         begin
            --  Runtimes differ before a build; neither answer is a binary.
            if Early.Kind = R.Success then
               Check (Early.Length = 1 and then Early.Value (1).Size = 0, "unbuilt program has a binary");
               Put_Line ("OBSERVATION: unbuilt size query succeeds with size 0");
            else
               Check (Early.Kind = R.Runtime_Failure and then Early.Status.Present, "unbuilt size query");
               Put_Line ("OBSERVATION: unbuilt size query fails, OpenCL" & Early.Status.Code'Image);
            end if;
         end;
         Result := P.Build (Program, [Device]); Check ("build source", Result);
         declare
            Sizes : constant PB.Size_Lists.Result := PB.Binary_Sizes (Program);
            Kind : constant PB.Binary_Types.Result := PB.Binary_Type (Program, Device);
         begin
            Check ("sizes", (Sizes.Kind, Sizes.Status));
            Check (Sizes.Length = 1 and then Sizes.Value (1).Device = Device
                   and then Sizes.Value (1).Size > 0, "size list");
            Check ("type", (Kind.Kind, Kind.Status));
            Check (Kind.Value.Class = PB.Executable, "binary type " & Kind.Value.Code'Image);
         end;
         Binary := Export (Program, Device);
         Native_Compare (Program, Binary.all);
         P.Close (Program, Result); Check ("close source program", Result);
      end;
      for Byte of Binary.all loop
         Zeros := Zeros + (if Byte = 0 then 1 else 0);
      end loop;

      for Repeat in 1 .. 4 loop
         declare
            Program : P.Program;
            Creation : PB.Creation_Result;
         begin
            PB.Create_From_Binary (Program, Context, Device, Binary.all, Creation);
            Check (Creation.State = PB.Created, "import: " & Creation.State'Image);
            Check (Creation.Binary_Status.Present and then Creation.Binary_Status.Code = CL.Success
                   and then Creation.Outcome.Status.Present
                   and then Creation.Outcome.Status.Code = CL.Success, "import statuses");
            declare
               Parent : constant P.Context_Identities.Result := P.Associated_Context (Program);
            begin
               Check (Parent.Kind = R.Success and then Parent.Value = C.Borrow (Context), "imported program context");
            end;
            declare
               Kind : constant PB.Binary_Types.Result := PB.Binary_Type (Program, Device);
            begin
               Check ("imported type", (Kind.Kind, Kind.Status));
               if Repeat = 1 then
                  Put_Line ("OBSERVATION: imported, unbuilt binary type " & Kind.Value.Class'Image);
               end if;
            end;
            Result := P.Build (Program, [Device]); Check ("build imported", Result);
            Execute (Context, Device, Program);
            declare
               Again : Binary_Access := Export (Program, Device);
            begin
               if Repeat = 1 then
                  Put_Line ("OBSERVATION: re-exported bytes identical: " &
                              Boolean'Image (Again.all = Binary.all));
               end if;
               Free (Again);
            end;
            if Repeat mod 2 = 0 then
               P.Close (Program, Result); Check ("close imported", Result);
               P.Close (Program, Result); Check ("repeated close", Result);
            end if;
         end;
      end loop;
      Check (References (Context) = Baseline, "context references after imports" & References (Context)'Image);

      --  The native program keeps its context alive after the Ada owner closes.
      declare
         Program : P.Program;
         Kernel : K.Kernel;
         Creation : PB.Creation_Result;
      begin
         declare
            Short_Lived : C.Context;
         begin
            C.Create (Short_Lived, Platform, [Device], Result); Check ("short-lived context", Result);
            PB.Create_From_Binary (Program, Short_Lived, Device, Binary.all, Creation);
            Check (Creation.State = PB.Created, "short-lived import");
            C.Close (Short_Lived, Result); Check ("close short-lived context", Result);
         end;
         Result := P.Build (Program, [Device]); Check ("build after context close", Result);
         K.Create (Kernel, Program, "triple", Result); Check ("kernel after context close", Result);
         K.Close (Kernel, Result); Check ("close late kernel", Result);
         P.Close (Program, Result); Check ("close late program", Result);
      end;

      for Repeat in 1 .. 4 loop
         declare
            Program : P.Program;
            Creation : PB.Creation_Result;
            Garbage : constant B.Byte_Array (1 .. 64) := [others => 16#5A#];
         begin
            PB.Create_From_Binary (Program, Context, Device, Garbage, Creation);
            Check (Creation.State = PB.Binary_Rejected and then Creation.Outcome.Kind = R.Runtime_Failure
                   and then Creation.Outcome.Status.Present and then not P.Is_Open (Program),
                   "garbage binary: " & Creation.State'Image);
            Check (Creation.Cleanup.Kind = R.Success, "rejected cleanup");
            if Repeat = 1 then
               Put_Line ("OBSERVATION: rejection status" & Creation.Outcome.Status.Code'Image &
                           ", binary status" &
                           (if Creation.Binary_Status.Present then Creation.Binary_Status.Code'Image
                            else " absent") &
                           ", handle returned with the error: " &
                           Boolean'Image (Creation.Cleanup.Status.Present));
            end if;
         end;
      end loop;
      Check (References (Context) = Baseline, "context references after rejections" & References (Context)'Image);
      Put_Line ("PASS: program binary round trip:" & Binary'Length'Image & " bytes," & Zeros'Image &
                  " zero bytes; 4 imports executed, 4 rejections, context references restored");
      Free (Binary);
   end Round_Trip;

   --  PoCL with two CPU devices: only the second is built.
   procedure Two_Devices (Platform : D.Platform; First, Second : D.Device) is
      Context : C.Context;
      Program, Imported : P.Program;
      Result : R.Outcome;
      Creation : PB.Creation_Result;
      Binary : Binary_Access;
   begin
      C.Create (Context, Platform, [First, Second], Result); Check ("two-device context", Result);
      P.Create_From_Source (Program, Context, Source, Result); Check ("two-device source", Result);
      Result := P.Build (Program, [Second]); Check ("build second device", Result);
      declare
         Sizes : constant PB.Size_Lists.Result := PB.Binary_Sizes (Program);
         Into : B.Byte_Array (1 .. 1) := [16#A5#];
         Missing : PB.Export_Result;
      begin
         Check ("two-device sizes", (Sizes.Kind, Sizes.Status));
         Check (Sizes.Length = 2 and then Sizes.Value (1).Device = First and then Sizes.Value (2).Device = Second
                and then Sizes.Value (1).Size = 0 and then Sizes.Value (2).Size > 0, "two-device size list");
         PB.Export_Binary (Program, First, Into, Missing);
         Check (Missing.State = PB.Binary_Unavailable and then Into (1) = 16#A5#, "unbuilt device export");
      end;
      Binary := Export (Program, Second);
      PB.Create_From_Binary (Imported, Context, Second, Binary.all, Creation);
      Check (Creation.State = PB.Created, "second-device import: " & Creation.State'Image);
      declare
         Count : constant P.Counts.Result := P.Number_Of_Devices (Imported);
      begin
         Check (Count.Kind = R.Success and then Count.Value = 1, "imported program device count");
      end;
      Result := P.Build (Imported, [Second]); Check ("build second-device import", Result);
      Execute (Context, Second, Imported);

      --  Both built: two destinations in one native pointer array.
      Result := P.Build (Program, [First, Second]); Check ("build both devices", Result);
      for Device of DD.Device_List'[First, Second] loop
         declare
            One : Binary_Access := Export (Program, Device);
            Other : P.Program;
         begin
            PB.Create_From_Binary (Other, Context, Device, One.all, Creation);
            Check (Creation.State = PB.Created, "both-device import");
            Result := P.Build (Other, [Device]); Check ("build both-device import", Result);
            Execute (Context, Device, Other);
            Free (One);
         end;
      end loop;
      Free (Binary);
      Put_Line ("PASS: two-device program binaries: native order, unavailable slot, per-device import");
   end Two_Devices;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   Wanted : constant String := Ada.Environment_Variables.Value
     ("OPENCL_QUALIFICATION_PLATFORM", "Portable Computing Language");
   Mode : constant String := (if Ada.Command_Line.Argument_Count = 1 then Ada.Command_Line.Argument (1) else "");
   Pair : constant Boolean := Mode = "--two-devices";
   --  --gpu is an optional local observation; CI selects CPU devices only.
   Kind : constant DD.Device_Type := (if Mode = "--gpu" then DD.GPU else DD.CPU);
begin
   Check ("platform discovery", (Platforms.Kind, Platforms.Status));
   for Platform of Platforms.Value loop
      declare
         Name : constant R.Strings.Result := D.Platforms.Name (Platform);
      begin
         Check ("platform name", (Name.Kind, Name.Status));
         if Name.Value = Wanted then
            declare
               Devices : constant DD.Lists.Result := DD.Enumerate (Platform, Kind);
            begin
               Check ("device discovery", (Devices.Kind, Devices.Status));
               declare
                  Device_Name : constant R.Strings.Result := DD.Name (Devices.Value (1));
                  Driver : constant R.Strings.Result := DD.Driver_Version (Devices.Value (1));
               begin
                  Check ("device name", (Device_Name.Kind, Device_Name.Status));
                  Check ("driver version", (Driver.Kind, Driver.Status));
                  Put_Line ("Program binary platform: " & Name.Value & " / " & Device_Name.Value &
                              " / driver " & Driver.Value);
               end;
               if Pair then
                  Check (Devices.Length >= 2, "two devices required");
                  Two_Devices (Platform, Devices.Value (1), Devices.Value (2));
               else
                  Round_Trip (Platform, Devices.Value (1));
               end if;
               return;
            end;
         end if;
      end;
   end loop;
   raise Program_Error with "required OpenCL platform not found: " & Wanted;
end Program_Binary_Live;
