--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Text_IO;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Raw;
with OpenCL.Results;
with System;

procedure Queue_Live is
   package Q renames OpenCL.Command_Queues;
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   use type CL.Int, CL.Size_T, CL.Context, CL.Device_ID, CL.UInt, Q.Property_Mask, D.Count, D.Device, R.Outcome_Kind;

   Legacy_Only : constant Boolean := Ada.Command_Line.Argument_Count = 1 and then
     Ada.Command_Line.Argument (1) = "--legacy-only";

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   Platform : D.Platform;
   CPU : D.Device;
   Found : Boolean := False;
   Result : R.Outcome;
   Caps : aliased CL.Command_Queue_Properties := 0;
   Written : aliased CL.Size_T := 0;
   --  Pinned cl.h: the OpenCL 1.0 device query and its OpenCL 2.0 host
   --  spelling share this selector. Only this test performs capability probing.
   Host_Queue_Capabilities : constant CL.Device_Info := 16#102A#;
   Byte : constant := System.Storage_Unit;

   procedure Check (Action : String) is
   begin
      if Result.Kind /= R.Success then
         raise Program_Error with Action & ": " & Result.Kind'Image &
           (if Result.Status.Present then Result.Status.Code'Image else "");
      end if;
   end Check;

   procedure Inspect (Owner : Q.Command_Queue; Parent : CL.Context; Flags : Q.Property_Mask) is
      Handle : constant CL.Command_Queue := Q.Borrow (Owner);
      Parent_Raw : aliased CL.Context := CL.Null_Context;
      Device_Raw : aliased CL.Device_ID := CL.Null_Device;
      Count_Raw : aliased CL.UInt := 0;
      Mask_Raw : aliased CL.Command_Queue_Properties := 0;
      Bytes : aliased CL.Size_T := 0;
      procedure Read (Selector : CL.Command_Queue_Info; Width : CL.Size_T; Data : System.Address) is
      begin
         Bytes := 0;
         pragma Assert (CL.Get_Command_Queue_Info (Handle, Selector, Width, Data, Bytes'Access) = CL.Success
                        and then Bytes = Width);
      end Read;
   begin
      Read (CL.Queue_Context, Parent_Raw'Size / Byte, Parent_Raw'Address);
      Read (CL.Queue_Device, Device_Raw'Size / Byte, Device_Raw'Address);
      Read (CL.Queue_Reference_Count, Count_Raw'Size / Byte, Count_Raw'Address);
      Read (CL.Queue_Properties_Info, Mask_Raw'Size / Byte, Mask_Raw'Address);
      pragma Assert (Parent_Raw = Parent and then Q.Borrow (Q.Associated_Context (Owner).Value) = Parent_Raw);
      pragma Assert (Q.Associated_Device (Owner).Value = CPU and then Device_Raw = D.Borrowing.Borrow (CPU));
      pragma Assert (Count_Raw > 0 and then Q.Reference_Count (Owner).Value = D.Count (Count_Raw));
      pragma Assert (Mask_Raw = Flags and then Q.Properties (Owner).Value = Mask_Raw);
      Q.Flush (Owner, Result);
      Check ("flush");
      Q.Finish (Owner, Result);
      Check ("finish");
   end Inspect;
begin
   pragma Assert (Ada.Command_Line.Argument_Count = 0 or else Legacy_Only, "unexpected queue test argument");
   pragma Assert (Platforms.Kind = R.Success, "PoCL platform required");
   for P of Platforms.Value loop
      declare
         Devices : constant D.Devices.Lists.Result := D.Devices.Enumerate (P, D.Devices.CPU);
      begin
         if Devices.Kind = R.Success and then Devices.Length > 0 then
            Platform := P;
            CPU := Devices.Value (1);
            Found := True;
            exit;
         end if;
      end;
   end loop;
   pragma Assert (Found, "PoCL CPU device required");
   pragma Assert (CL.Get_Device_Info (D.Borrowing.Borrow (CPU), Host_Queue_Capabilities,
                  Caps'Size / Byte, Caps'Address, Written'Access) = CL.Success and then Written = Caps'Size / Byte);

   for Iteration in 1 .. 12 loop
      declare
         Legacy, Modern : Q.Command_Queue;
         Parent : CL.Context;
      begin
         declare
            Source : C.Context;
         begin
            C.Create (Source, Platform, [CPU], Result);
            Check ("create context");
            Parent := C.Borrow (Source);
            Q.Create (Legacy, Source, CPU, (Profiling => Legacy_Only, others => <>), Q.Legacy, Result);
            Check ("create legacy queue");
            if not Legacy_Only then
               Q.Create (Modern, Source, CPU, (Profiling => True, others => <>), Q.With_Properties, Result);
               Check ("create modern profiling-enabled queue");
               Inspect (Modern, Parent, CL.Queue_Profiling_Enable);
            end if;
            Inspect (Legacy, Parent, (if Legacy_Only then CL.Queue_Profiling_Enable else 0));
            if Iteration mod 2 = 0 then
               C.Close (Source, Result);
               Check ("close parent");
            end if;
         end;
         Inspect (Legacy, Parent, (if Legacy_Only then CL.Queue_Profiling_Enable else 0));
         Q.Close (Legacy, Result);
         Check ("close first child");
         if not Legacy_Only then
            Inspect (Modern, Parent, CL.Queue_Profiling_Enable);
         end if;
      end;
   end loop;

   if Legacy_Only then
      Ada.Text_IO.Put_Line ("PASS: legacy profiling queue, raw comparisons, synchronization and cleanup");
      return;
   end if;
   if (Caps and CL.Queue_Out_Of_Order_Exec_Mode_Enable) /= 0 then
      declare
         Source : C.Context;
         Owner : Q.Command_Queue;
      begin
         C.Create (Source, Platform, [CPU], Result);
         Check ("create out-of-order queue context");
         Q.Create (Owner, Source, CPU, (Out_Of_Order => True, others => <>), Q.With_Properties, Result);
         Check ("create advertised out-of-order queue");
         Inspect (Owner, C.Borrow (Source), CL.Queue_Out_Of_Order_Exec_Mode_Enable);
      end;
      Ada.Text_IO.Put_Line ("PASS: PoCL advertised out-of-order host queue");
   else
      declare
         Source : C.Context;
         Owner : Q.Command_Queue;
      begin
         C.Create (Source, Platform, [CPU], Result);
         Check ("create context for unsupported out-of-order queue");
         Q.Create (Owner, Source, CPU, (Out_Of_Order => True, others => <>), Q.With_Properties, Result);
         pragma Assert (Result.Kind = R.Runtime_Failure and then Result.Status.Present and then
                        Result.Status.Code = CL.Invalid_Queue_Properties and then not Q.Is_Open (Owner),
                        "unsupported out-of-order request must preserve CL_INVALID_QUEUE_PROPERTIES");
      end;
      Ada.Text_IO.Put_Line ("PASS: PoCL rejected unsupported out-of-order queue properties");
   end if;
   Ada.Text_IO.Put_Line ("PASS: PoCL both queue APIs, raw comparisons, parent close/finalization and repeated cleanup");
end Queue_Live;