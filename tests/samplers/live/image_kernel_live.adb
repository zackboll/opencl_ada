--  SPDX-License-Identifier: Apache-2.0
--  Live image and sampler kernel computation, compared with an independent CPU
--  model of the OpenCL addressing and filtering rules and with a direct C
--  computation. A capability the device does not report is printed as
--  NOT_EXECUTED, never as PASS.
--
--  Precision: for unnormalized nearest sampling with none, clamp or
--  clamp-to-edge the texel location is exact, and UNORM_INT8 conversion is
--  within 1.5 ulp, so those results are compared exactly. The specification
--  gives no precision bound for linear filtering or for normalized repeat
--  modes: nearest samples are placed at texel centres, and linear results are
--  allowed one 8-bit step, which is this test's choice and not a guarantee.
with Ada.Text_IO; use Ada.Text_IO;
with Interfaces.C.Strings;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Events.Borrowing;
with OpenCL.Events.Execution;
with OpenCL.Execution;
with OpenCL.Images;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;
with OpenCL.Samplers;
with System;

procedure Image_Kernel_Live is
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package CL renames OpenCL.Raw;
   package D renames OpenCL.Discovery;
   package E renames OpenCL.Events;
   package A renames E.Execution;
   package I renames OpenCL.Images;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package Q renames OpenCL.Command_Queues;
   package R renames OpenCL.Results;
   package S renames OpenCL.Samplers;
   package X renames OpenCL.Execution;
   use type B.Byte, CL.Context, CL.Int, CL.Sampler, D.Count, Interfaces.C.int, R.Outcome_Kind, X.Execution_State,
            E.Execution_State, A.Submission_State, I.Transfer_State, I.Image_Format, S.Addressing;

   Source : constant String :=
     "__constant float U[8]={-1.75f,-0.25f,0.0f,1.0f,2.5f,3.5f,4.0f,6.25f};" &
     "__constant float N[8]={-1.375f,-0.625f,-0.125f,0.125f,0.875f,1.125f,1.625f,2.375f};" &
     "__constant float L[8]={-1.25f,-0.5f,0.0f,0.25f,0.5f,1.0f,1.5f,2.25f};" &
     "__kernel void integer_read(read_only image2d_t img, sampler_t s, __global uchar *out) {" &
     " int x=get_global_id(0), y=get_global_id(1);" &
     " vstore4(convert_uchar4(read_imageui(img,s,(int2)(x,y))), y*get_image_width(img)+x, out); }" &
     "__kernel void image_write(write_only image2d_t img) {" &
     " int x=get_global_id(0), y=get_global_id(1);" &
     " write_imageui(img,(int2)(x+2,y+1),(uint4)(10*x+y+1,100+x,200+y,7*x+3*y+5)); }" &
     "__kernel void sample_u(read_only image2d_t img, sampler_t s, __global uchar *out, int norm) {" &
     " int i=get_global_id(0), j=get_global_id(1);" &
     " float2 c = norm==2 ? (float2)(L[i],L[j]) : norm ? (float2)(N[i],N[j]) : (float2)(U[i],U[j]);" &
     " vstore4(convert_uchar4(read_imageui(img,s,c)), j*8+i, out); }" &
     "__kernel void sample_f(read_only image2d_t img, sampler_t s, __global uchar *out, int norm) {" &
     " int i=get_global_id(0), j=get_global_id(1);" &
     " float2 c = norm==2 ? (float2)(L[i],L[j]) : norm ? (float2)(N[i],N[j]) : (float2)(U[i],U[j]);" &
     " vstore4(convert_uchar4_sat_rte(read_imagef(img,s,c)*255.0f), j*8+i, out); }";

   function Native_Supported (Device : CL.Device_ID) return Interfaces.C.int
     with Import, Convention => C, External_Name => "live_native_supported";
   function Gate_Event (Queue : CL.Command_Queue; Status : access CL.Int) return CL.Event
     with Import, Convention => C, External_Name => "live_gate";
   procedure Open_Gate with Import, Convention => C, External_Name => "live_open";
   function Direct
     (Device : CL.Device_ID; Text, Name : Interfaces.C.Strings.chars_ptr; Kind : CL.Channel_Type;
      Host : System.Address; Normalized : CL.Bool; Addressing : CL.Addressing_Mode;
      Filter : CL.Filter_Mode; Table : CL.Int; Result : System.Address) return CL.Int
     with Import, Convention => C, External_Name => "live_direct";

   U : constant array (0 .. 7) of Float := [-1.75, -0.25, 0.0, 1.0, 2.5, 3.5, 4.0, 6.25];
   N : constant array (0 .. 7) of Float := [-1.375, -0.625, -0.125, 0.125, 0.875, 1.125, 1.625, 2.375];
   --  Texel boundaries, where linear filtering averages two texels.
   L : constant array (0 .. 7) of Float := [-1.25, -0.5, 0.0, 0.25, 0.5, 1.0, 1.5, 2.25];
   Sentinel : constant B.Byte := 16#A5#;

   subtype Pixels is B.Byte_Array (0 .. 63);
   subtype Output is B.Byte_Array (0 .. 255);
   --  Output with untouched guard bytes after it.
   subtype Guarded is B.Byte_Array (0 .. 271);

   --  Asymmetric multiples of 16, so every quarter-weight average is exact.
   function Make_Pixels (Seed : Natural) return Pixels is
     ([for Position in Pixels'Range =>
        B.Byte (16 * ((Position / 4 mod 4 + 3 * (Position / 16) + 5 * (Position mod 4) + Seed) mod 16))]);

   function Floor (Value : Float) return Integer is (Integer (Float'Floor (Value)));

   --  One texel index, or -1 for the border color.
   function Address (Mode : S.Addressing; Index, Size : Integer) return Integer is
     (case Mode is
         when S.Clamp => (if Index < 0 or else Index >= Size then -1 else Index),
         when S.Clamp_To_Edge => Integer'Max (0, Integer'Min (Index, Size - 1)),
         when others => Index);

   procedure Texels
     (Mode : S.Addressing; Normalized : Boolean; Linear : Boolean; Coordinate : Float;
      First, Second : out Integer; Weight : out Float)
   is
      Size : constant := 4;
      T : Float := Coordinate;
      Scaled : Float;
   begin
      if Mode = S.Repeat then
         Scaled := (T - Float'Floor (T)) * 4.0;
      elsif Mode = S.Mirrored_Repeat then
         T := abs (T - 2.0 * Float'Unbiased_Rounding (0.5 * T));
         Scaled := T * 4.0;
      else
         Scaled := (if Normalized then T * 4.0 else T);
      end if;
      Weight := 0.0;
      if Linear then
         First := Floor (Scaled - 0.5);
         Second := First + 1;
         Weight := (Scaled - 0.5) - Float'Floor (Scaled - 0.5);
      else
         First := Floor (Scaled);
         Second := First;
      end if;
      case Mode is
         when S.Repeat =>
            First := First mod Size;
            Second := Second mod Size;
         when S.Mirrored_Repeat =>
            First := Integer'Max (0, Integer'Min (First, Size - 1));
            Second := Integer'Max (0, Integer'Min (Second, Size - 1));
         when others =>
            First := Address (Mode, First, Size);
            Second := Address (Mode, Second, Size);
      end case;
   end Texels;

   function Model (Image : B.Byte_Array; Mode : S.Addressing; Normalized, Linear : Boolean) return Output is
      Result : Output;
      function Texel (X, Y, Channel : Integer) return Float is
        (if X < 0 or else Y < 0 then 0.0 else Float (Image (Y * 16 + X * 4 + Channel)));
   begin
      for J in 0 .. 7 loop
         for Col in 0 .. 7 loop
            declare
               X0, X1, Y0, Y1 : Integer;
               WX, WY : Float;
            begin
               Texels (Mode, Normalized, Linear,
                       (if not Normalized then U (Col) elsif Linear then L (Col) else N (Col)), X0, X1, WX);
               Texels (Mode, Normalized, Linear,
                       (if not Normalized then U (J) elsif Linear then L (J) else N (J)), Y0, Y1, WY);
               for Channel in 0 .. 3 loop
                  Result ((J * 8 + Col) * 4 + Channel) := B.Byte
                    (Float'Rounding
                       ((1.0 - WX) * (1.0 - WY) * Texel (X0, Y0, Channel) + WX * (1.0 - WY) * Texel (X1, Y0, Channel)
                        + (1.0 - WX) * WY * Texel (X0, Y1, Channel) + WX * WY * Texel (X1, Y1, Channel)));
               end loop;
            end;
         end loop;
      end loop;
      return Result;
   end Model;

   function Limit (Device : CL.Device_ID; Selector : Interfaces.C.unsigned) return Interfaces.C.unsigned
     with Import, Convention => C, External_Name => "live_limit";

   procedure OK (Step : String; Reply : R.Outcome) is
   begin
      if Reply.Kind /= R.Success then
         raise Program_Error with Step & ": " & Reply.Kind'Image &
           (if Reply.Status.Present then Reply.Status.Code'Image else "");
      end if;
   end OK;

   procedure Verify (Valid : Boolean; Label : String) is
   begin
      if not Valid then
         raise Program_Error with Label;
      end if;
   end Verify;

   procedure Exercise (Platform : D.Platform; Device : D.Device) is
      Context : C.Context;
      Queue : Q.Command_Queue;
      Program : P.Program;
      Result : R.Outcome;
      Deferred : constant Boolean := (for some Position in 1 .. D.Platforms.Version (Platform).Value'Length - 7 =>
        D.Platforms.Version (Platform).Value (Position .. Position + 7) = "Oclgrind");

      procedure Make_Image
        (Image : in out I.Image; Kind : I.Managed_Format; Host : aliased B.Byte_Array) is
         Transfer : I.Transfer_Result;
      begin
         I.Create_2D (Image, Context, I.To_Format (Kind), 4, 4, I.Read_Only, Result);
         OK ("image", Result);
         I.Write (Queue, Image, 0, 0, 4, 4, Host, Transfer);
         Verify (Transfer.State = I.Completed, "image initialization");
      end Make_Image;

      procedure Make_Output (Buffer : in out B.Buffer) is
         Initial : aliased constant B.Byte_Array := Guarded'[others => Sentinel];
      begin
         B.Create (Buffer, Context, Guarded'Length, B.Read_Write, Result);
         OK ("output", Result);
         B.Write (Queue, Buffer, 0, Initial, Result);
         OK ("sentinels", Result);
      end Make_Output;

      procedure Set (Reply : K.Assignment_Result) is
      begin
         OK ("argument", Reply.Assignment);
         OK ("argument cleanup", Reply.Cleanup);
      end Set;

      --  Every written byte against Expected, and the untouched guard.
      function Compare (Buffer : B.Buffer; Expected : Output; Tolerance : Natural) return Natural is
         Actual : aliased B.Byte_Array := Guarded'[others => 0];
         Wrong : Natural := 0;
      begin
         B.Read (Queue, Buffer, 0, Actual, Result);
         OK ("readback", Result);
         Verify ((for all Position in 256 .. 271 => Actual (Position) = Sentinel), "output guard overwritten");
         for Position in Expected'Range loop
            if abs (Integer (Actual (Position)) - Integer (Expected (Position))) > Tolerance then
               Wrong := Wrong + 1;
            end if;
         end loop;
         return Wrong;
      end Compare;

      procedure Run (Kernel : K.Kernel; Columns, Rows : X.Work_Size) is
         Report : constant X.Execution_Result := X.Run (Queue, Kernel, [Columns, Rows]);
      begin
         Verify (Report.State = X.Completed, "execution: " & Report.State'Image & " " & Report.Rejected_At'Image
                 & (if Report.Enqueue_Status.Present then Report.Enqueue_Status.Code'Image else ""));
      end Run;

      First_Pixels : aliased constant B.Byte_Array := Make_Pixels (0);
      Second_Pixels : aliased constant B.Byte_Array := Make_Pixels (7);

      --  A: integer read with an unnormalized nearest sampler, all inside.
      procedure Integer_Read is
         Image : I.Image;
         Sampler : S.Sampler;
         Buffer : B.Buffer;
         Kernel : K.Kernel;
         Reply : K.Assignment_Result;
         Actual : aliased B.Byte_Array := Guarded'[others => 0];
      begin
         Make_Image (Image, I.RGBA_Unsigned_Int8, First_Pixels);
         S.Create (Sampler, Context, False, S.None, S.Nearest, Result);
         OK ("sampler", Result);
         Make_Output (Buffer);
         K.Create (Kernel, Program, "integer_read", Result);
         OK ("kernel", Result);
         K.Set_Argument (Kernel, 0, Image, Reply);
         Set (Reply);
         K.Set_Argument (Kernel, 1, Sampler, Reply);
         Set (Reply);
         K.Set_Argument (Kernel, 2, Buffer, Reply);
         Set (Reply);
         Run (Kernel, 4, 4);
         B.Read (Queue, Buffer, 0, Actual, Result);
         OK ("readback", Result);
         for Position in 0 .. 63 loop
            Verify (Actual (Position) = First_Pixels (Position), "integer read channel" & Position'Image);
         end loop;
         Verify ((for all Position in 64 .. 271 => Actual (Position) = Sentinel), "integer read sentinels");
         Put_Line ("  A PASS: read_imageui, all 64 channels, 208 sentinel bytes");
      end Integer_Read;

      --  B: write_imageui into a region, read back through the managed API.
      procedure Image_Write is
         Image : I.Image;
         Kernel : K.Kernel;
         Reply : K.Assignment_Result;
         Width : constant := 8;
         Height : constant := 6;
         Initial : aliased constant B.Byte_Array := [0 .. Width * Height * 4 - 1 => Sentinel];
         Actual : aliased B.Byte_Array := [0 .. Width * Height * 4 - 1 => 0];
         Transfer : I.Transfer_Result;
      begin
         I.Create_2D (Image, Context, I.To_Format (I.RGBA_Unsigned_Int8), Width, Height, I.Write_Only, Result);
         OK ("writable image", Result);
         I.Write (Queue, Image, 0, 0, Width, Height, Initial, Transfer);
         Verify (Transfer.State = I.Completed, "writable initialization");
         K.Create (Kernel, Program, "image_write", Result);
         OK ("kernel", Result);
         K.Set_Argument (Kernel, 0, Image, Reply);
         Set (Reply);
         Run (Kernel, 4, 3);
         I.Read (Queue, Image, 0, 0, Width, Height, Actual, Transfer);
         Verify (Transfer.State = I.Completed, "image readback");
         for Row in 0 .. Height - 1 loop
            for Column in 0 .. Width - 1 loop
               declare
                  At_Pixel : constant Natural := (Row * Width + Column) * 4;
                  Px : constant Integer := Column - 2;
                  Py : constant Integer := Row - 1;
                  Inside : constant Boolean := Px in 0 .. 3 and then Py in 0 .. 2;
                  Expected : constant B.Byte_Array (0 .. 3) :=
                    (if Inside then
                       [B.Byte (10 * Px + Py + 1), B.Byte (100 + Px), B.Byte (200 + Py),
                        B.Byte (7 * Px + 3 * Py + 5)]
                     else [others => Sentinel]);
               begin
                  for Channel in 0 .. 3 loop
                     Verify (Actual (At_Pixel + Channel) = Expected (Channel),
                             "image write at" & Column'Image & Row'Image & Channel'Image);
                  end loop;
               end;
            end loop;
         end loop;
         Put_Line ("  B PASS: write_imageui, 12 written and 36 untouched pixels");
      end Image_Write;

      --  C and D: sampled reads in every defined mode, against the CPU model and
      --  the same computation made directly in C.
      procedure Sampled (Format : I.Managed_Format; Linear : Boolean) is
         Text : Interfaces.C.Strings.chars_ptr := Interfaces.C.Strings.New_String (Source);
         Integer_Format : constant Boolean := I."=" (Format, I.RGBA_Unsigned_Int8);
         Name : constant String := (if Integer_Format then "sample_u" else "sample_f");
         Native_Name : Interfaces.C.Strings.chars_ptr := Interfaces.C.Strings.New_String (Name);
         Image : I.Image;
         Tolerance : constant Natural := (if Linear then 1 else 0);
      begin
         Make_Image (Image, Format, First_Pixels);
         for Mode in S.Clamp_To_Edge .. S.Mirrored_Repeat loop
            for Normalized in Boolean loop
               if Normalized or else Mode in S.Clamp_To_Edge | S.Clamp then
                  declare
                     Sampler : S.Sampler;
                     Buffer : B.Buffer;
                     Kernel : K.Kernel;
                     Reply : K.Assignment_Result;
                     Table : constant CL.Int := (if not Normalized then 0 elsif Linear then 2 else 1);
                     Expected : constant Output := Model (First_Pixels, Mode, Normalized, Linear);
                     Raw_Output : aliased B.Byte_Array (0 .. 255) := [others => Sentinel];
                     Modes : constant array (S.Addressing) of CL.Addressing_Mode :=
                       [CL.Address_None, CL.Address_Clamp_To_Edge, CL.Address_Clamp, CL.Address_Repeat,
                        CL.Address_Mirrored_Repeat];
                     Code : CL.Int;
                     Managed : aliased B.Byte_Array := Guarded'[others => 0];
                     Wrong : Natural;
                  begin
                     S.Create (Sampler, Context, Normalized, Mode,
                               (if Linear then S.Linear else S.Nearest), Result);
                     OK ("sampler", Result);
                     Verify (S.Addressing_Mode (Sampler).Value = Mode
                             and then S.Normalized_Coordinates (Sampler).Value = Normalized
                             and then S."=" (S.Filter_Mode (Sampler).Value,
                                             (if Linear then S.Linear else S.Nearest))
                             and then S.Reference_Count (Sampler).Value >= 1, "sampler metadata");
                     Verify (S.Associated_Context (Sampler).Value = C.Borrow (Context)
                             and then S.Borrow (Sampler) /= CL.Null_Sampler, "sampler identity and context");
                     Make_Output (Buffer);
                     K.Create (Kernel, Program, Name, Result);
                     OK ("kernel", Result);
                     K.Set_Argument (Kernel, 0, Image, Reply);
                     Set (Reply);
                     K.Set_Argument (Kernel, 1, Sampler, Reply);
                     Set (Reply);
                     K.Set_Argument (Kernel, 2, Buffer, Reply);
                     Set (Reply);
                     K.Set_Argument (Kernel, 3, Table, Reply);
                     Set (Reply);
                     Run (Kernel, 8, 8);
                     Wrong := Compare (Buffer, Expected, Tolerance);
                     --  The same computation with separate direct C objects.
                        Code := Direct
                          (D.Borrowing.Borrow (Device), Text, Native_Name, I.To_Format (Format).Data_Type,
                           First_Pixels'Address, (if Normalized then CL.True_Value else CL.False_Value),
                           Modes (Mode), (if Linear then CL.Filter_Linear else CL.Filter_Nearest),
                           Table, Raw_Output'Address);
                        Verify (Code = CL.Success, "direct C computation" & Code'Image);
                        B.Read (Queue, Buffer, 0, Managed, Result);
                        OK ("readback", Result);
                        Verify ((for all Position in 0 .. 255 => Managed (Position) = Raw_Output (Position)),
                                "managed result differs from direct C");
                     Put_Line ("  " & (if Integer_Format then "D" else "C/D")
                               & (if Wrong = 0 then " PASS: " else " DEVIATES:" & Wrong'Image & " bytes: ")
                               & Format'Image & (if Linear then " LINEAR " else " NEAREST ") & Mode'Image
                               & (if Normalized then " normalized" else " unnormalized"));
                     Verify (Wrong = 0, "result differs from the CPU model");
                  end;
               end if;
            end loop;
         end loop;
         Interfaces.C.Strings.Free (Text);
         Interfaces.C.Strings.Free (Native_Name);
      end Sampled;

      procedure Bind_Temporaries
        (Kernel : in out K.Kernel; Host : aliased B.Byte_Array; Mode : S.Addressing; Explicit_Close : Boolean)
      is
         Image : I.Image;
         Sampler : S.Sampler;
         Reply : K.Assignment_Result;
      begin
         Make_Image (Image, I.RGBA_Unsigned_Int8, Host);
         S.Create (Sampler, Context, False, Mode, S.Nearest, Result);
         OK ("sampler", Result);
         K.Set_Argument (Kernel, 0, Image, Reply);
         Set (Reply);
         K.Set_Argument (Kernel, 1, Sampler, Reply);
         Set (Reply);
         if Explicit_Close then
            I.Close (Image, Result);
            OK ("close original image", Result);
            S.Close (Sampler, Result);
            OK ("close original sampler", Result);
         end if;
         --  Otherwise both original owners finalize here.
      end Bind_Temporaries;

      procedure Prepare (Kernel : in out K.Kernel; Buffer : B.Buffer) is
         Reply : K.Assignment_Result;
      begin
         if not K.Is_Open (Kernel) then
            K.Create (Kernel, Program, "sample_u", Result);
            OK ("kernel", Result);
         end if;
         K.Set_Argument (Kernel, 2, Buffer, Reply);
         Set (Reply);
         K.Set_Argument (Kernel, 3, CL.Int'(0), Reply);
         Set (Reply);
      end Prepare;

      First_Expected : constant Output := Model (First_Pixels, S.Clamp_To_Edge, False, False);
      Second_Expected : constant Output := Model (Second_Pixels, S.Clamp, False, False);

      --  E: assigned objects outlive their owners and can be replaced.
      procedure Ownership is
         Kernel : K.Kernel;
         Buffer : B.Buffer;
      begin
         for Explicit_Close in Boolean loop
            Make_Output (Buffer);
            Prepare (Kernel, Buffer);
            Bind_Temporaries (Kernel, First_Pixels, S.Clamp_To_Edge, Explicit_Close);
            Run (Kernel, 8, 8);
            Verify (Compare (Buffer, First_Expected, 0) = 0, "result after original owners ended");
            Bind_Temporaries (Kernel, Second_Pixels, S.Clamp, not Explicit_Close);
            Run (Kernel, 8, 8);
            Verify (Compare (Buffer, Second_Expected, 0) = 0, "result after replacement");
            B.Close (Buffer, Result);
            OK ("close output owner", Result);
         end loop;
         Put_Line ("  E PASS: execution after close and finalization, and after replacement");
      end Ownership;

      --  The native sampler keeps its context alive after the Ada owner ends.
      procedure Context_Attachment is
      begin
         for Explicit_Close in Boolean loop
            declare
               Sampler : S.Sampler;
               Parent : CL.Context;
            begin
               declare
                  Temporary : C.Context;
               begin
                  C.Create (Temporary, Platform, [Device], Result);
                  OK ("temporary context", Result);
                  Parent := C.Borrow (Temporary);
                  S.Create (Sampler, Temporary, False, S.Clamp, S.Nearest, Result);
                  OK ("temporary sampler", Result);
                  if Explicit_Close then
                     C.Close (Temporary, Result);
                     OK ("close temporary context", Result);
                  end if;
               end;
               Verify (S.Associated_Context (Sampler).Value = Parent
                       and then S.Addressing_Mode (Sampler).Value = S.Clamp, "context attachment");
               S.Close (Sampler, Result);
               OK ("close attached sampler", Result);
            end;
         end loop;
         Put_Line ("  E PASS: sampler context attachment after context close and finalization");
      end Context_Attachment;

      --  F: two pending commands keep their own image and sampler snapshots.
      --  A native-kernel gate is the controlled dependency. Oclgrind instead
      --  runs queued commands on the waiting thread, where such a gate would
      --  deadlock; there the commands stay pending until the host waits.
      procedure Snapshot is
         Gate_Queue, Work : Q.Command_Queue;
         Kernel : K.Kernel;
         First_Output, Second_Output : B.Buffer;
         First_Event, Second_Event : E.Event;
         Launch : A.Submission_Result;
         Status : aliased CL.Int := -1;
         Gate : CL.Event := CL.Null_Event;
         Opened : Boolean := False;

         procedure Enqueue (Event : in out E.Event) is
         begin
            A.Enqueue (Work, Kernel, [8, 8],
                       (if Deferred then E.No_Dependencies else [E.Borrowing.View (Gate)]), Event, Launch);
            Verify (Launch.State = A.Accepted and then E.Holds_Samplers (Event),
                    "pending launch: " & Launch.State'Image);
         end Enqueue;

         procedure Pending (Event : in out E.Event) is
            Now : constant E.Execution_Statuses.Result := E.Execution_Status (E.Borrow (Event));
         begin
            Verify (Now.Kind = R.Success and then Now.Value.State not in E.Complete | E.Failed,
                    "command was not pending");
            E.Close (Event, Result);
            Verify (Result.Kind = R.Invalid_Argument and then E.Holds_Samplers (Event),
                    "pending event released its samplers");
         end Pending;
      begin
         Q.Create (Gate_Queue, Context, Device, (others => <>), Q.Legacy, Result);
         OK ("gate queue", Result);
         Q.Create (Work, Context, Device, (others => <>), Q.Legacy, Result);
         OK ("work queue", Result);
         Make_Output (First_Output);
         Make_Output (Second_Output);
         Prepare (Kernel, First_Output);
         Bind_Temporaries (Kernel, First_Pixels, S.Clamp_To_Edge, True);
         if not Deferred then
            Verify (Native_Supported (D.Borrowing.Borrow (Device)) /= 0, "native gate unsupported");
            Gate := Gate_Event (Q.Borrow (Gate_Queue), Status'Access);
            Verify (Status = CL.Success, "gate" & Status'Image);
         end if;
         Enqueue (First_Event);
         Prepare (Kernel, Second_Output);
         Bind_Temporaries (Kernel, Second_Pixels, S.Clamp, False);
         Enqueue (Second_Event);
         K.Close (Kernel, Result);
         OK ("close kernel with pending commands", Result);
         if not Deferred then
            Q.Flush (Work, Result);
            OK ("flush", Result);
         end if;
         Pending (First_Event);
         Pending (Second_Event);
         --  A new sampler and image now exist, which a runtime that had freed
         --  the pending ones could reuse.
         declare
            Noise : K.Kernel;
         begin
            Prepare (Noise, First_Output);
            Bind_Temporaries (Noise, Second_Pixels, S.Clamp, False);
            Bind_Temporaries (Noise, Second_Pixels, S.Clamp, True);
         end;
         if not Deferred then
            Open_Gate;
            Opened := True;
         end if;
         E.Wait (First_Event, Result);
         OK ("first wait", Result);
         E.Wait (Second_Event, Result);
         OK ("second wait", Result);
         Verify (Compare (First_Output, First_Expected, 0) = 0, "first command used a later argument");
         Verify (Compare (Second_Output, Second_Expected, 0) = 0, "second command arguments");
         E.Close (First_Event, Result);
         OK ("close first event", Result);
         E.Close (Second_Event, Result);
         OK ("close second event", Result);
         if not Deferred then
            Verify (CL.Release_Event (Gate) = CL.Success, "release gate");
         end if;
         Put_Line ("  F PASS: two pending snapshots, "
                   & (if Deferred then "deferred-execution simulator (native gate NOT_EXECUTED)"
                      else "native-kernel gate"));
      exception
         when others =>
            if not Deferred and then not Opened then
               Open_Gate;
            end if;
            raise;
      end Snapshot;

      Listed_Read, Listed_Write : Boolean := True;
   begin
      C.Create (Context, Platform, [Device], Result);
      OK ("context", Result);
      for Format in I.RGBA_Unsigned_Int8 .. I.RGBA_Unorm_Int8 loop
         declare
            Read : constant I.Format_Lists.Result := I.Supported_Formats (Context, I.Image_2D, I.Read_Only);
            Write : constant I.Format_Lists.Result := I.Supported_Formats (Context, I.Image_2D, I.Write_Only);
         begin
            Listed_Read := Listed_Read and
              (for some Item of Read.Value => Item = I.To_Format (Format));
            Listed_Write := Listed_Write and
              (for some Item of Write.Value => Item = I.To_Format (Format));
         end;
      end loop;
      if not Listed_Read or else not Listed_Write then
         Put_Line ("  NOT_EXECUTED: required formats are not listed");
         return;
      end if;
      Q.Create (Queue, Context, Device, (others => <>), Q.Legacy, Result);
      OK ("queue", Result);
      P.Create_From_Source (Program, Context, Source, Result);
      OK ("program", Result);
      Result := P.Build (Program, [Device]);
      if Result.Kind /= R.Success then
         raise Program_Error with P.Build_Log (Program, Device).Value;
      end if;
      Integer_Read;
      Image_Write;
      Sampled (I.RGBA_Unsigned_Int8, False);
      Sampled (I.RGBA_Unorm_Int8, False);
      Sampled (I.RGBA_Unorm_Int8, True);
      Ownership;
      Context_Attachment;
      Snapshot;
      Put_Line ("PASS: live image and sampler kernel computation");
   end Exercise;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
begin
   OK ("platforms", (Platforms.Kind, Platforms.Status));
   for Platform of Platforms.Value loop
      declare
         Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (Platform);
      begin
         OK ("devices", (Devices.Kind, Devices.Status));
         for Device of Devices.Value loop
            declare
               Images : constant I.Flags.Result := I.Supports_Images (Device);
            begin
               OK ("image support", (Images.Kind, Images.Status));
               Put_Line ("Image kernel device: " & D.Devices.Name (Device).Value & "; "
                         & D.Devices.Version (Device).Value & "; driver " & D.Devices.Driver_Version (Device).Value
                         & "; images " & Images.Value'Image
                         & "; max samplers" & Limit (D.Borrowing.Borrow (Device), 0)'Image
                         & "; max read image args" & Limit (D.Borrowing.Borrow (Device), 1)'Image);
               if Images.Value then
                  Exercise (Platform, Device);
                  return;
               end if;
            end;
         end loop;
      end;
   end loop;
   Put_Line ("NOT_EXECUTED: no device reports image support");
end Image_Kernel_Live;
