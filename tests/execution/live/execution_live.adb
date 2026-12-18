--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO; use Ada.Text_IO;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Execution;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;

procedure Execution_Live is
   package D renames OpenCL.Discovery;
   package DD renames D.Devices;
   package DP renames D.Platforms;
   package C renames OpenCL.Contexts;
   package Q renames OpenCL.Command_Queues;
   package B renames OpenCL.Buffers;
   package P renames OpenCL.Programs;
   package K renames OpenCL.Kernels;
   package E renames OpenCL.Execution;
   package R renames OpenCL.Results;
   package CL renames OpenCL.Raw;
   use type R.Outcome_Kind, R.Runtime_Status, E.Execution_State, E.Byte_Observation,
            E.Capacity_Decision, D.Byte_Count, B.Byte, CL.Char, CL.Short, CL.Int, CL.Long, CL.Float;

   Base_Source : constant String :=
     "void put(__global uchar *o, size_t i, ulong v) {" &
     " for (uint b=0;b<8;++b) o[8*i+b]=(uchar)(v>>(8*b)); }" &
     " __kernel void scalar(__global uchar *o, char a, uchar b, short c, ushort d," &
     " int e, uint f, long g, ulong h, float i) {" &
     " put(o,0,(ulong)a); put(o,1,b); put(o,2,(ulong)c); put(o,3,d); put(o,4,(ulong)e);" &
     " put(o,5,f); put(o,6,(ulong)g); put(o,7,h); put(o,8,as_uint(i)); }" &
     " __kernel void reduce(__global const uchar *in, __global uchar *out, __local uint *s) {" &
     " size_t j=get_local_id(0); s[j]=in[get_global_id(0)]; barrier(CLK_LOCAL_MEM_FENCE);" &
     " if (j==0) { uint sum=0; for(uint i=0;i<get_local_size(0);++i) sum+=s[i];" &
     " put(out,get_group_id(0),sum); } }" &
     " __attribute__((reqd_work_group_size(2,3,1)))" &
     " __kernel void plane(__global uint *o) { size_t x=get_global_id(0), y=get_global_id(1);" &
     " if (x<16 && y<16) atomic_add(o+x+16*y, (uint)(1+x+3*y+41*get_local_id(0)+59*get_local_id(1)));" &
     " else atomic_inc(o); }" &
     " __kernel void cube(__global uint *o) { size_t x=get_global_id(0), y=get_global_id(1), z=get_global_id(2);" &
     " if (x<16 && y<16 && z<8) atomic_add(o+x+16*y+256*z,(uint)(1+x+3*y+19*z));" &
     " else atomic_inc(o); }" &
     " __kernel void copy(__global const uchar *in, __global uchar *out) {" &
     " size_t i=get_global_id(0); out[i]=in[i]; }";
   FP64_Source : constant String := ASCII.LF & "#pragma OPENCL EXTENSION cl_khr_fp64 : enable" & ASCII.LF &
     " __kernel void real64(__global uchar *o, double v) { put(o,0,as_ulong(v)); }";

   procedure Okay (Step : String; Reply : R.Outcome) is
   begin
      if Reply.Kind /= R.Success then
         raise Program_Error with Step & ": " & Reply.Kind'Image &
           (if Reply.Status.Present then " OpenCL" & Reply.Status.Code'Image else "");
      end if;
   end Okay;

   procedure Exercise (Platform : D.Platform; Device : D.Device; Out_Of_Order : Boolean) is
      Has_FP64 : constant DD.Availability.Result := DD.Double_Precision (Device);
      Queue : Q.Command_Queue;
      Scalar, Reduction, Plane, Cube, Double_Kernel, Copy : K.Kernel;
      Output : B.Buffer;
      Sentinel : constant := 16#A5#;
      Host : aliased B.Byte_Array := [-11 .. 8_180 => Sentinel];
      Outcome : R.Outcome;
      Arg : K.Assignment_Result;
      use type E.Validation_Step;

      procedure Assignment is
      begin
         Okay ("assignment", Arg.Assignment);
         Okay ("assignment cleanup", Arg.Cleanup);
      end Assignment;

      procedure Reset is
      begin
         Host := [others => Sentinel];
         B.Write (Queue, Output, 0, Host, Outcome);
         Okay ("initialize output", Outcome);
      end Reset;

      procedure Read_Back is
      begin
         B.Read (Queue, Output, 0, Host, Outcome);
         Okay ("read back", Outcome);
      end Read_Back;

      function Word (I : Natural; Width : Positive := 8) return D.Byte_Count is
         Value : D.Byte_Count := 0;
      begin
         for J in reverse 0 .. Width - 1 loop
            Value := Value * 256 + D.Byte_Count (Host (Host'First + Width * I + J));
         end loop;
         return Value;
      end Word;

      procedure Untouched (First : Natural) is
      begin
         for I in Host'First + First .. Host'Last loop
            pragma Assert (Host (I) = Sentinel, "out-of-range write");
         end loop;
      end Untouched;

      procedure Completed (Launch : E.Execution_Result) is
      begin
         if Launch.State /= E.Completed then
            if Launch.State = E.Completion_Unknown then
               Q.Finish (Queue, Outcome);
               Okay ("recovery Finish", Outcome);
            end if;
            raise Program_Error with "launch " & Launch.State'Image & " at " & Launch.Rejected_At'Image &
              (if Launch.Validation.Status.Present then Launch.Validation.Status.Code'Image
               elsif Launch.Enqueue_Status.Present then Launch.Enqueue_Status.Code'Image else "");
         end if;
         pragma Assert (Launch.Enqueue_Status = (True, CL.Success) and then Launch.Finish_Status = (True, CL.Success));
      end Completed;

      procedure Reduce (Size : Positive) is
         Launch : E.Execution_Result;
      begin
         Reset;
         K.Set_Local_Argument (Reduction, 2, D.Byte_Count (Size * 4), Arg);
         Assignment;
         Launch := E.Run (Queue, Reduction, [24], Local_Size => [E.Work_Size (Size)]);
         Completed (Launch);
         pragma Assert (Launch.Local_Memory.Decision = E.Within_Bound and then
                          Launch.Local_Memory.Managed_Dynamic = (True, D.Byte_Count (Size * 4)) and then
                          Launch.Local_Memory.Native_Kernel.Present and then Launch.Local_Memory.Device_Capacity.Present);
         Put_Line ("  Reduction local bytes: managed" & Launch.Local_Memory.Managed_Dynamic.Bytes'Image &
                   ", native" & Launch.Local_Memory.Native_Kernel.Bytes'Image &
                   ", device" & Launch.Local_Memory.Device_Capacity.Bytes'Image);
         Read_Back;
         for Group in 0 .. 24 / Size - 1 loop
            declare
               Expected : Natural := 0;
            begin
               for I in Group * Size .. (Group + 1) * Size - 1 loop
                  Expected := Expected + ((I * I + 5 * I + 9) mod 109);
               end loop;
               pragma Assert (Word (Group) = D.Byte_Count (Expected), "barrier-dependent group sum");
            end;
         end loop;
         Untouched (8 * (24 / Size));
      end Reduce;
   begin
      Okay ("FP64 capability", (Has_FP64.Kind, Has_FP64.Status));
      declare
         Context : C.Context;
         Program : P.Program;
         Input, Intermediate : B.Buffer;
         Data : aliased constant B.Byte_Array := [for I in 0 .. 23 => B.Byte ((I * I + 5 * I + 9) mod 109)];
         Source : constant String := Base_Source & (if Has_FP64.Value then FP64_Source else "");
      begin
         C.Create (Context, Platform, [Device], Outcome);
         Okay ("create context", Outcome);
         Q.Create (Queue, Context, Device, (Out_Of_Order => Out_Of_Order, Profiling => False), Q.Legacy, Outcome);
         Okay ("create queue", Outcome);
         P.Create_From_Source (Program, Context, Source, Outcome);
         Okay ("create program", Outcome);
         Outcome := P.Build (Program, [Device]);
         if Outcome.Kind /= R.Success then
            declare
               Log : constant R.Strings.Result := P.Build_Log (Program, Device);
            begin
               if Log.Kind = R.Success then
                  Put_Line (Standard_Error, Log.Value);
               end if;
            end;
         end if;
         Okay ("build program", Outcome);
         K.Create (Scalar, Program, "scalar", Outcome);
         Okay ("create scalar kernel", Outcome);
         K.Create (Reduction, Program, "reduce", Outcome);
         Okay ("create reduction kernel", Outcome);
         K.Create (Plane, Program, "plane", Outcome);
         Okay ("create plane kernel", Outcome);
         K.Create (Cube, Program, "cube", Outcome);
         Okay ("create cube kernel", Outcome);
         K.Create (Copy, Program, "copy", Outcome);
         Okay ("create copy kernel", Outcome);
         if Has_FP64.Value then
            K.Create (Double_Kernel, Program, "real64", Outcome);
            Okay ("create binary64 kernel", Outcome);
         end if;
         B.Create (Input, Context, Data'Length, B.Read_Only, Outcome);
         Okay ("create reduction input", Outcome);
         B.Create (Output, Context, Host'Length, B.Read_Write, Outcome);
         Okay ("create output", Outcome);
         B.Write (Queue, Input, 0, Data, Outcome);
         Okay ("write reduction input", Outcome);
         K.Set_Argument (Reduction, 0, Input, Arg);
         Assignment;
         B.Create (Intermediate, Context, 72, B.Read_Write, Outcome);
         Okay ("create intermediate", Outcome);
         K.Set_Argument (Scalar, 0, Intermediate, Arg); Assignment;
         K.Set_Argument (Copy, 0, Intermediate, Arg); Assignment;
         K.Set_Argument (Copy, 1, Output, Arg); Assignment;
         B.Close (Intermediate, Outcome);
         Okay ("close intermediate owner", Outcome);
         if not Out_Of_Order then
            B.Close (Input, Outcome);
            Okay ("close bound input", Outcome);
            P.Close (Program, Outcome);
            Okay ("close parent program", Outcome);
            C.Close (Context, Outcome);
            Okay ("close parent context", Outcome);
         end if;
      end;

      K.Set_Argument (Scalar, 1, CL.Char'(-89), Arg); Assignment;
      K.Set_Argument (Scalar, 2, CL.UChar'(211), Arg); Assignment;
      K.Set_Argument (Scalar, 3, CL.Short'(-12_345), Arg); Assignment;
      K.Set_Argument (Scalar, 4, CL.UShort'(65_244), Arg); Assignment;
      K.Set_Argument (Scalar, 5, CL.Int'(-123_456_789), Arg); Assignment;
      K.Set_Argument (Scalar, 6, CL.UInt'(16#F1E2D3C4#), Arg); Assignment;
      K.Set_Argument (Scalar, 7, CL.Long'(-16#123456789ABCDEF#), Arg); Assignment;
      K.Set_Argument (Scalar, 8, CL.ULong'(16#FEDCBA9876543210#), Arg); Assignment;
      K.Set_Argument (Scalar, 9, CL.Float'(-1.25), Arg); Assignment;
      for Pass in 1 .. 2 loop
         Reset;
         if Pass = 2 then
            K.Set_Argument (Scalar, 5, CL.Int'(-17), Arg); Assignment;
            K.Set_Argument (Scalar, 0, Output, Arg); Assignment;
         end if;
         Completed (E.Run (Queue, Scalar, [1]));
         if Pass = 1 then
            Completed (E.Run (Queue, Copy, [72]));
         end if;
         Read_Back;
         declare
            Expected : constant array (0 .. 8) of D.Byte_Count :=
              [D.Byte_Count'Mod (-89), 211, D.Byte_Count'Mod (-12_345), 65_244,
               D.Byte_Count'Mod (if Pass = 1 then -123_456_789 else -17),
               16#F1E2D3C4#, D.Byte_Count'Mod (-16#123456789ABCDEF#), 16#FEDCBA9876543210#, 16#BFA00000#];
         begin
            for I in Expected'Range loop
               pragma Assert (Word (I) = Expected (I), "consumed scalar index" & I'Image);
            end loop;
         end;
         Untouched (72);
      end loop;
      if Has_FP64.Value then
         Reset;
         K.Set_Argument (Double_Kernel, 0, Output, Arg); Assignment;
         K.Set_Argument (Double_Kernel, 1, CL.Double'(6.5), Arg); Assignment;
         Completed (E.Run (Queue, Double_Kernel, [1]));
         Read_Back;
         pragma Assert (Word (0) = 16#401A000000000000#, "consumed binary64");
         Untouched (8);
      end if;
      Put_Line ("  Verified scalar slots: 8 integer, binary32; binary64 " &
                (if Has_FP64.Value then "verified" else "not advertised"));

      K.Set_Argument (Reduction, 1, Output, Arg); Assignment;
      Reduce (4);
      Reduce (8);
      Put_Line ("  Verified 6 + 3 exact local-memory group sums after size replacement");

      Reset;
      K.Set_Argument (Plane, 0, Output, Arg); Assignment;
      pragma Assert (E.Run (Queue, Plane, [4, 6]).Rejected_At = E.Required_Group);
      Completed (E.Run (Queue, Plane, [-4 => 4, -3 => 6], [10 => 3, 11 => 4], [30 => 2, 31 => 3]));
      Read_Back;
      for Y in 0 .. 15 loop
         for X in 0 .. 15 loop
            pragma Assert (Word (X + 16 * Y, 4) = 16#A5A5A5A5# +
              (if X in 3 .. 6 and then Y in 4 .. 9 then
                   D.Byte_Count (1 + X + 3 * Y + 41 * ((X - 3) mod 2) + 59 * ((Y - 4) mod 3)) else 0),
              "2D extent, offset, explicit local IDs and write multiplicity");
         end loop;
      end loop;
      Untouched (1024);

      Reset;
      K.Set_Argument (Cube, 0, Output, Arg); Assignment;
      Completed (E.Run (Queue, Cube, [4, 5, 3], [2, 3, 1]));
      Read_Back;
      for Z in 0 .. 7 loop
         for Y in 0 .. 15 loop
            for X in 0 .. 15 loop
               pragma Assert (Word (X + 16 * Y + 256 * Z, 4) = 16#A5A5A5A5# +
                 (if X in 2 .. 5 and then Y in 3 .. 7 and then Z in 1 .. 3 then D.Byte_Count (1 + X + 3 * Y + 19 * Z)
                  else 0), "3D extent, offset and write multiplicity");
            end loop;
         end loop;
      end loop;
      Put_Line ("  Verified 24 2D and 60 3D work-items, multiplicity and all sentinels");
      if not Out_Of_Order then
         K.Close (Scalar, Outcome); Okay ("close scalar", Outcome);
         K.Close (Reduction, Outcome); Okay ("close reduction", Outcome);
         K.Close (Plane, Outcome); Okay ("close plane", Outcome);
         K.Close (Cube, Outcome); Okay ("close cube", Outcome);
         K.Close (Double_Kernel, Outcome); Okay ("close binary64", Outcome);
         K.Close (Copy, Outcome); Okay ("close copy", Outcome);
         B.Close (Output, Outcome); Okay ("close output", Outcome);
         Q.Close (Queue, Outcome); Okay ("close queue", Outcome);
      end if;
   end Exercise;

   Platforms : constant DP.Lists.Result := DP.Enumerate;
begin
   Okay ("platforms", (Platforms.Kind, Platforms.Status));
   for Platform of Platforms.Value loop
      declare
         Devices : constant DD.Lists.Result := DD.Enumerate (Platform, DD.CPU);
      begin
         if Devices.Kind /= R.No_Matching_Devices then
            Okay ("CPU devices", (Devices.Kind, Devices.Status));
            declare
               Device : constant D.Device := Devices.Value (1);
               Name : constant D.Strings.Result := DD.Name (Device);
               Runtime : constant D.Strings.Result := DP.Version (Platform);
               Driver : constant D.Strings.Result := DD.Driver_Version (Device);
               Queues : constant DD.Availability.Result := DD.Supports_Out_Of_Order (Device);
            begin
               Okay ("device name", (Name.Kind, Name.Status));
               Okay ("runtime version", (Runtime.Kind, Runtime.Status));
               Okay ("driver version", (Driver.Kind, Driver.Status));
               Okay ("out-of-order capability", (Queues.Kind, Queues.Status));
               Put_Line ("Execution CPU: " & Name.Value & "; " & Runtime.Value & "; driver " & Driver.Value);
               Exercise (Platform, Device, False);
               if Queues.Value then
                  --  All producers are completed blocking transfers or completed launches.
                  Exercise (Platform, Device, True);
                  Put_Line ("  Out-of-order with explicit completion and automatic finalization verified");
               else
                  Put_Line ("  Out-of-order not advertised");
                  Exercise (Platform, Device, False);
               end if;
               Put_Line ("PASS: native managed scalar, local-memory and multidimensional computation");
               return;
            end;
         end if;
      end;
   end loop;
   raise Program_Error with "no OpenCL CPU device";
end Execution_Live;