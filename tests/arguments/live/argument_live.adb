--  SPDX-License-Identifier: Apache-2.0
with Ada.Environment_Variables;
with Ada.Strings.Fixed;
with Ada.Text_IO;
with OpenCL.Buffers;
with OpenCL.Contexts;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;
with System;

procedure Argument_Live is
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package CL renames OpenCL.Raw;
   package D renames OpenCL.Discovery;
   package DD renames D.Devices;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package R renames OpenCL.Results;
   use Ada.Text_IO;
   use type CL.Int, CL.Long, CL.Float, CL.UInt, CL.ULong, CL.Size_T, CL.Context, CL.Program,
            D.Count, D.Byte_Count, R.Outcome_Kind;

   Source : constant String :=
     "__kernel void zero(void) {}" & ASCII.LF &
     "__kernel void typed(long a, float b, __global int *out, __local int *scratch) {" & ASCII.LF &
     "  scratch[0] = (int)b; out[0] = (int)a + scratch[0];" & ASCII.LF & "}";
   FP64_Source : constant String := ASCII.LF & "#pragma OPENCL EXTENSION cl_khr_fp64 : enable" & ASCII.LF &
     "__kernel void fp64(double d, __global int *out) { out[0] = (int)d; }";

   procedure Require (Label : String; Outcome : R.Outcome) is
   begin
      if Outcome.Kind /= R.Success then
         raise Program_Error with Label & ": " & Outcome.Kind'Image &
           (if Outcome.Status.Present then " OpenCL" & Outcome.Status.Code'Image else "");
      end if;
   end Require;

   function Refs (Memory : CL.Mem) return CL.UInt is
      Result : aliased CL.UInt := 0;
      Written : aliased CL.Size_T := 0;
   begin
      pragma Assert (CL.Get_Mem_Object_Info (Memory, CL.Mem_Reference_Count, Result'Size / System.Storage_Unit,
                                            Result'Address, Written'Access) = CL.Success);
      pragma Assert (Written = Result'Size / System.Storage_Unit and then Result > 0);
      return Result;
   end Refs;

   procedure Bind_And_Close
     (Platform : D.Platform; Device : D.Device; FP64, Explicit : Boolean;
      Original_ID, Replacement_ID : out CL.Mem; Bound_Refs, Baseline_Refs : out CL.UInt)
   is
      Context : C.Context;
      Program : P.Program;
      Typed, Zero, Double_Kernel : K.Kernel;
      Original, Replacement : B.Buffer;
      Result : R.Outcome;
      Reply : K.Assignment_Result;
      Context_ID : CL.Context;
      Program_ID : CL.Program;
      Before, After_First, After_Second : CL.ULong;

      procedure Assigned (Label : String) is
      begin
         Require (Label, Reply.Assignment);
         Require (Label & " cleanup", Reply.Cleanup);
      end Assigned;

      function Native_Local (Requested : D.Byte_Count) return CL.ULong is
         Raw_Bytes : aliased CL.ULong := CL.ULong'Last;
         Written : aliased CL.Size_T := 0;
         Managed : constant K.Memory_Sizes.Result := K.Local_Memory_Size (Typed, Device);
         Dynamic : constant K.Memory_Sizes.Result := K.Bound_Local_Memory_Bytes (Typed);
      begin
         Require ("managed native query", (Managed.Kind, Managed.Status));
         Require ("managed dynamic total", (Dynamic.Kind, Dynamic.Status));
         pragma Assert (CL.Get_Kernel_Work_Group_Info (K.Borrow (Typed), D.Borrowing.Borrow (Device),
                        CL.Kernel_Local_Mem_Size, Raw_Bytes'Size / System.Storage_Unit,
                        Raw_Bytes'Address, Written'Access) = CL.Success);
         pragma Assert (Written = Raw_Bytes'Size / System.Storage_Unit and then D.Byte_Count (Raw_Bytes) = Managed.Value);
         pragma Assert (Dynamic.Value = Requested);
         Put_Line ("PoCL native local bytes:" & Raw_Bytes'Image & "; managed dynamic bytes:" & Dynamic.Value'Image);
         return Raw_Bytes;
      end Native_Local;
   begin
      C.Create (Context, Platform, [Device], Result);
      Require ("context", Result);
      Context_ID := C.Borrow (Context);
      P.Create_From_Source (Program, Context, Source & (if FP64 then FP64_Source else ""), Result);
      Require ("source", Result);
      Program_ID := P.Borrow (Program);
      Result := P.Build (Program, [Device], "-cl-std=CL1.2");
      if Result.Kind /= R.Success then
         Put_Line (Standard_Error, P.Build_Log (Program, Device).Value);
      end if;
      Require ("build executable", Result);
      K.Create (Typed, Program, "typed", Result);
      Require ("typed kernel", Result);
      K.Create (Zero, Program, "zero", Result);
      Require ("zero kernel", Result);
      pragma Assert (K.Arguments_Ready (Zero).Value and then not K.Arguments_Ready (Typed).Value);
      B.Create (Original, Context, 128, B.Read_Write, Result);
      Require ("original buffer", Result);
      B.Create (Replacement, Context, 256, B.Read_Write, Result);
      Require ("replacement buffer", Result);
      Original_ID := B.Borrow (Original);
      Replacement_ID := B.Borrow (Replacement);
      --  Independently own references for observation across managed closure.
      pragma Assert (CL.Retain_Mem_Object (Original_ID) = CL.Success);
      pragma Assert (CL.Retain_Mem_Object (Replacement_ID) = CL.Success);
      Baseline_Refs := Refs (Replacement_ID);
      Before := Native_Local (0);
      K.Set_Argument (Typed, 0, CL.Long'(-16#12_3456_789A#), Reply);
      Assigned ("long scalar");
      K.Set_Argument (Typed, 1, CL.Float'(-16#1.3C0832#), Reply);
      Assigned ("float scalar");
      K.Set_Argument (Typed, 2, Original, Reply);
      Assigned ("original buffer bind");
      declare
         Bound : constant CL.UInt := Refs (Original_ID);
      begin
         B.Close (Original, Result);
         Require ("close original buffer", Result);
         pragma Assert (Refs (Original_ID) < Bound and then Refs (Original_ID) >= 2);
      end;
      K.Set_Local_Argument (Typed, 3, 64, Reply);
      Assigned ("local first");
      After_First := Native_Local (64);
      pragma Assert (K.Arguments_Ready (Typed).Value and then K.Number_Of_Assigned_Arguments (Typed).Value = 4);
      K.Set_Local_Argument (Typed, 3, 256, Reply);
      Assigned ("local replacement");
      After_Second := Native_Local (256);
      if After_First = Before and then After_Second = Before then
         Put_Line ("PoCL local-memory discrepancy: native query omits both requested dynamic sizes");
      else
         pragma Assert (After_First >= Before and then After_First - Before >= 64 and then
                        After_Second >= Before and then After_Second - Before >= 256,
                        "native local query must account for the dynamic request or exhibit the documented PoCL omission");
      end if;
      declare
         Old_Refs : constant CL.UInt := Refs (Original_ID);
         New_Refs : constant CL.UInt := Refs (Replacement_ID);
      begin
         K.Set_Argument (Typed, 2, Replacement, Reply);
         Assigned ("buffer replacement");
         pragma Assert (Refs (Original_ID) < Old_Refs and then Refs (Replacement_ID) > New_Refs);
      end;
      K.Set_Argument (Typed, 4, CL.Int'(1), Reply);
      pragma Assert (Reply.Assignment.Kind = R.Invalid_Argument and then not Reply.Assignment.Status.Present);
      K.Set_Argument (Typed, 0, CL.Int'(1), Reply);
      pragma Assert (Reply.Assignment.Kind = R.Runtime_Failure and then Reply.Assignment.Status.Present and then
                     Reply.Assignment.Status.Code = CL.Invalid_Arg_Size and then K.Arguments_Ready (Typed).Value);
      if FP64 then
         K.Create (Double_Kernel, Program, "fp64", Result);
         Require ("FP64 kernel executable", Result);
         K.Set_Argument (Double_Kernel, 0, CL.Double'(16#3.243F6A8885A30#), Reply);
         Assigned ("double scalar");
         K.Set_Argument (Double_Kernel, 1, Replacement, Reply);
         Assigned ("FP64 kernel buffer");
         pragma Assert (K.Arguments_Ready (Double_Kernel).Value);
      end if;
      B.Close (Replacement, Result);
      Require ("close replacement buffer owner", Result);
      P.Close (Program, Result);
      Require ("close program owner", Result);
      C.Close (Context, Result);
      Require ("close context owner", Result);
      pragma Assert (K.Associated_Context (Typed).Value = Context_ID and then
                     K.Associated_Program (Typed).Value = Program_ID and then Refs (Replacement_ID) >= 2);
      Bound_Refs := Refs (Replacement_ID);
      if Explicit then
         K.Close (Typed, Result);
         Require ("close typed kernel", Result);
         K.Close (Zero, Result);
         Require ("close zero kernel", Result);
         K.Close (Double_Kernel, Result);
         Require ("close double kernel", Result);
      end if;
   end Bind_And_Close;

   procedure Cycle (Platform : D.Platform; Device : D.Device; FP64, Explicit : Boolean) is
      Original_ID, Replacement_ID : CL.Mem;
      Bound_Refs, Baseline_Refs : CL.UInt;
   begin
      Bind_And_Close (Platform, Device, FP64, Explicit, Original_ID, Replacement_ID, Bound_Refs, Baseline_Refs);
      --  The independent observer reference still permits valid queries after
      --  either explicit release or scope finalization. No kernels are enqueued.
      pragma Assert (Refs (Replacement_ID) < Bound_Refs and then Refs (Replacement_ID) < Baseline_Refs);
      pragma Assert (CL.Release_Mem_Object (Original_ID) = CL.Success);
      pragma Assert (CL.Release_Mem_Object (Replacement_ID) = CL.Success);
   end Cycle;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   Require ("platform discovery", (Platforms.Kind, Platforms.Status));
   for Platform of Platforms.Value loop
      if D.Platforms.Name (Platform).Value = Ada.Environment_Variables.Value
        ("OPENCL_QUALIFICATION_PLATFORM", "Portable Computing Language")
      then
         declare
            Devices : constant DD.Lists.Result := DD.Enumerate (Platform, DD.CPU);
            Device : constant D.Device := Devices.Value (1);
            Extensions : constant R.Strings.Result := DD.Extensions (Device);
            FP64 : constant Boolean := Ada.Strings.Fixed.Index (" " & Extensions.Value & " ", " cl_khr_fp64 ") /= 0;
         begin
            Put_Line ("Argument PoCL platform: " & D.Platforms.Version (Platform).Value);
            Put_Line ("Argument PoCL CPU: " & DD.Name (Device).Value & " / driver " & DD.Driver_Version (Device).Value);
            for Iteration in 1 .. 4 loop
               Cycle (Platform, Device, FP64, Iteration mod 2 = 1);
            end loop;
            Put_Line ((if FP64 then "PoCL accepted FP64 assignments in a qualified executable"
                       else "PoCL device does not advertise cl_khr_fp64; no FP64 native claim"));
            Put_Line ("PASS: four PoCL argument lifecycle cycles; no kernel execution");
            return;
         end;
      end if;
   end loop;
   raise Program_Error with "PoCL CPU device not found";
end Argument_Live;