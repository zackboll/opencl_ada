--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with OpenCL.Buffers.Mapping;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery.Borrowing;
with OpenCL.Execution;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;

package body Map_Live is
   package B renames OpenCL.Buffers;
   package M renames OpenCL.Buffers.Mapping;
   package C renames OpenCL.Contexts;
   package CL renames OpenCL.Raw;
   package E renames OpenCL.Execution;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package Q renames OpenCL.Command_Queues;
   package R renames OpenCL.Results;
   use type B.Byte, B.Byte_Array, CL.Int, CL.Size_T, CL.UInt, E.Execution_State, M.Map_State, M.Region_State,
            M.Unmap_State, R.Outcome_Kind;

   N : constant := 96;
   Sentinel : constant B.Byte := 16#5A#;
   Source : constant String :=
     "__kernel void twice(__global const uchar *in, __global uchar *out, uint first, uint count) {" &
     " size_t i = get_global_id(0); if (i >= first && i < first + count) out[i] = (uchar)(2 * in[i] + 1); }";

   procedure Check (Label : String; Result : R.Outcome) is
   begin
      if Result.Kind /= R.Success then
         raise Program_Error with Label & ": " & Result.Kind'Image &
           (if Result.Status.Present then Result.Status.Code'Image else "");
      end if;
   end Check;

   procedure Require (Condition : Boolean; Label : String) is
   begin
      if not Condition then
         raise Program_Error with Label;
      end if;
   end Require;

   --  CL_MEM_MAP_COUNT is a debugging observation only (immediately stale).
   function Map_Count (Owner : CL.Mem) return CL.UInt is
      Count : aliased CL.UInt := CL.UInt'Last;
      Written : aliased CL.Size_T := 0;
   begin
      Require (CL.Get_Mem_Object_Info (Owner, CL.Mem_Map_Count, Count'Size / 8, Count'Address, Written'Access)
               = CL.Success and then Written = Count'Size / 8, "map count query");
      return Count;
   end Map_Count;

   procedure Mapped (Label : String; Result : M.Map_Result) is
   begin
      Require (Result.State = M.Mapped and then Result.Region = M.Mapped and then
               Result.Map_Status.Present and then Result.Map_Status.Code = CL.Success,
               Label & ": " & Result.State'Image & " at " & Result.Rejected_At'Image &
               (if Result.Map_Status.Present then Result.Map_Status.Code'Image else " no status"));
   end Mapped;

   procedure Finish_Unmap (Label : String; Region : in out M.Mapped_Region) is
      Unmapped : M.Unmap_Result;
      Done : M.Synchronization_Result;
      Cleanup : M.Cleanup_Result;
   begin
      M.Unmap (Region, Unmapped);
      Require (Unmapped.State = M.Accepted, Label & ": unmap " & Unmapped.State'Image);
      M.Synchronize (Region, Done);
      Require (Done.Region = M.Unmapped and then Done.Result.Kind = R.Success and then Done.Command.Present
               and then Done.Command.Code = CL.Complete, Label & ": synchronize " & Done.Region'Image);
      M.Close (Region, Cleanup);
      Check (Label & ": close region", Cleanup.Result);
      Require (not Cleanup.Memory_Abandoned and then M.State (Region) = M.Empty, Label & ": region released");
   end Finish_Unmap;

   --  A kernel consumes the mapped updates; results are read through a map.
   procedure Consume (Parent : C.Context; Queue : Q.Command_Queue; Device : OpenCL.Discovery.Device;
                      Input, Output : B.Buffer; Expected : B.Byte_Array) is
      Program : P.Program;
      Kernel : K.Kernel;
      Assigned : K.Assignment_Result;
      Outcome : R.Outcome;
      Region : M.Mapped_Region;
      Result : M.Map_Result;
      Results_View : B.Byte_Array (0 .. N - 1) := [others => 0];
   begin
      P.Create_From_Source (Program, Parent, Source, Outcome); Check ("program", Outcome);
      Check ("build", P.Build (Program, [Device]));
      K.Create (Kernel, Program, "twice", Outcome); Check ("kernel", Outcome);
      K.Set_Argument (Kernel, 0, Input, Assigned); Check ("bind input", Assigned.Assignment);
      K.Set_Argument (Kernel, 1, Output, Assigned); Check ("bind output", Assigned.Assignment);
      K.Set_Argument (Kernel, 2, CL.UInt'(8), Assigned); Check ("bind first", Assigned.Assignment);
      K.Set_Argument (Kernel, 3, CL.UInt'(80), Assigned); Check ("bind count", Assigned.Assignment);
      declare
         Launch : constant E.Execution_Result := E.Run (Queue, Kernel, [N]);
      begin
         Require (Launch.State = E.Completed, "kernel launch " & Launch.State'Image);
      end;
      M.Map (Region, Queue, Output, 0, N, M.Read_Only, Result); Mapped ("result map", Result);
      M.Read (Region, 0, Results_View, Outcome); Check ("read kernel results", Outcome);
      for I in Results_View'Range loop
         Require (Results_View (I) = (if I in 8 .. 87 then 2 * Expected (I) + 1 else Sentinel),
                  "kernel result through a mapped region at" & I'Image);
      end loop;
      Finish_Unmap ("result", Region);
      K.Close (Kernel, Outcome); Check ("close kernel", Outcome);
      P.Close (Program, Outcome); Check ("close program", Outcome);
      Ada.Text_IO.Put_Line ("PASS: kernel consumed mapped writes; 80 results and 16 sentinels read through a map");
   end Consume;

   --  Scope finalization of the original owners, then of the region itself.
   procedure Scope_Exit (Platform : OpenCL.Discovery.Platform; Device : OpenCL.Discovery.Device) is
      Outcome : R.Outcome;
      Retained : CL.Mem;
      Bytes : constant B.Byte_Array (1 .. 8) := [1, 3, 5, 7, 11, 13, 17, 19];
   begin
      declare
         Region : M.Mapped_Region;
         Result : M.Map_Result;
      begin
         declare
            Parent : C.Context;
            Queue : Q.Command_Queue;
            Owner : B.Buffer;
            Zero : aliased constant B.Byte_Array := [0 .. 15 => 0];
         begin
            C.Create (Parent, Platform, [Device], Outcome); Check ("scope context", Outcome);
            Q.Create (Queue, Parent, Device, (others => <>), Q.Legacy, Outcome); Check ("scope queue", Outcome);
            B.Create (Owner, Parent, 16, B.Read_Write, Outcome); Check ("scope buffer", Outcome);
            B.Write (Queue, Owner, 0, Zero, Outcome); Check ("scope zero", Outcome);
            M.Map (Region, Queue, Owner, 4, 8, M.Write_Only, Result); Mapped ("scope map", Result);
            Retained := B.Borrow (Owner);
            --  An extra Raw reference, solely to verify bytes after the region is gone.
            Require (CL.Retain_Mem_Object (Retained) = CL.Success, "retain for verification");
         end;  --  Buffer, queue and context owners finalize while the region is mapped.
         M.Write (Region, 0, Bytes, Outcome); Check ("write after owner finalization", Outcome);
      end;  --  The region finalizes: single unmap, Finish, then release.
      declare
         Readback : aliased B.Byte_Array := [0 .. 15 => 16#FF#];
         Written : aliased CL.Size_T := 0;
         Context_ID : aliased CL.Context;
      begin
         Require (CL.Get_Mem_Object_Info (Retained, CL.Mem_Context, Context_ID'Size / 8, Context_ID'Address,
                                          Written'Access) = CL.Success, "verification buffer context");
         --  Read back through a Raw queue on the buffer's own context.
         declare
            Code : aliased CL.Int := CL.Int'First;
            Raw_Queue : constant CL.Command_Queue :=
              CL.Create_Command_Queue (Context_ID, OpenCL.Discovery.Borrowing.Borrow (Device), 0, Code'Access);
         begin
            Require (Code = CL.Success, "verification queue");
            Require (CL.Enqueue_Read_Buffer (Raw_Queue, Retained, CL.True_Value, 0, 16, Readback (0)'Address,
                                             0, null, null) = CL.Success, "verification read");
            Require (CL.Release_Command_Queue (Raw_Queue) = CL.Success, "verification queue release");
         end;
         Require (Readback (4 .. 11) = Bytes and then Readback (0 .. 3) = [0, 0, 0, 0] and then
                  Readback (12 .. 15) = [0, 0, 0, 0], "finalized region unmapped its writes; sentinels intact");
         Require (Map_Count (Retained) = 0, "no mapping remains after region finalization");
      end;
      Require (CL.Release_Mem_Object (Retained) = CL.Success, "verification buffer release");
      Ada.Text_IO.Put_Line ("PASS: region outlives finalized owners; its own finalization unmapped and released");
   end Scope_Exit;

   procedure Mapped_Regions (Platform : OpenCL.Discovery.Platform; Device : OpenCL.Discovery.Device) is
      Parent : C.Context;
      Queue : Q.Command_Queue;
      Input, Output : B.Buffer;
      Region : M.Mapped_Region;
      Result : M.Map_Result;
      Outcome : R.Outcome;
      Initial : aliased constant B.Byte_Array := [for I in 0 .. N - 1 => B.Byte ((13 * I + 5) mod 256)];
      Blank : aliased constant B.Byte_Array := [0 .. N - 1 => Sentinel];
      Readback : aliased B.Byte_Array := [0 .. N - 1 => 0];
      Expected : B.Byte_Array := Initial;
      Window : B.Byte_Array (1 .. 24) := [others => 0];
      Update : constant B.Byte_Array (1 .. 20) := [for I in 1 .. 20 => B.Byte (200 + I)];
      Fresh : constant B.Byte_Array (1 .. 16) := [for I in 1 .. 16 => B.Byte (60 + 3 * I)];
      Mapped_Count, Unmapped_Count, Survivor_Count : CL.UInt;
      Retained : CL.Mem;
   begin
      C.Create (Parent, Platform, [Device], Outcome); Check ("context", Outcome);
      Q.Create (Queue, Parent, Device, (others => <>), Q.Legacy, Outcome); Check ("queue", Outcome);
      B.Create (Input, Parent, N, B.Read_Write, Outcome); Check ("input buffer", Outcome);
      B.Create (Output, Parent, N, B.Read_Write, Outcome); Check ("output buffer", Outcome);
      B.Write (Queue, Input, 0, Initial, Outcome); Check ("initial input", Outcome);
      B.Write (Queue, Output, 0, Blank, Outcome); Check ("initial output", Outcome);

      --  Read-only map: exact bytes; writes refused; native map count.
      M.Map (Region, Queue, Input, 17, 24, M.Read_Only, Result); Mapped ("read-only map", Result);
      Mapped_Count := Map_Count (B.Borrow (Input));
      M.Read (Region, 0, Window, Outcome); Check ("read mapped bytes", Outcome);
      Require (Window = Initial (17 .. 40), "read-only mapped bytes match the CPU model");
      M.Write (Region, 0, Update (1 .. 4), Outcome);
      Require (Outcome.Kind = R.Invalid_Argument, "write refused on a read-only map");
      Finish_Unmap ("read-only", Region);
      Unmapped_Count := Map_Count (B.Borrow (Input));
      Ada.Text_IO.Put_Line ("PASS: read-only mapping exact bytes (24 at offset 17); write refused locally");

      --  Writable map: unmap, then blocking readback with sentinels.
      M.Map (Region, Queue, Input, 30, 20, M.Write_Only, Result); Mapped ("write-only map", Result);
      M.Write (Region, 0, Update, Outcome); Check ("mapped write", Outcome);
      Finish_Unmap ("write-only", Region);
      Expected (30 .. 49) := Update;
      B.Read (Queue, Input, 0, Readback, Outcome); Check ("readback", Outcome);
      Require (Readback = Expected, "writable map: written bytes and untouched sentinels");
      M.Map (Region, Queue, Input, 0, N, M.Read_Write, Result); Mapped ("read/write map", Result);
      M.Read (Region, 26, Window, Outcome); Check ("read/write read", Outcome);
      Require (Window = Expected (26 .. 49), "read/write map sees the unmapped write");
      M.Write (Region, 90, Update (1 .. 6), Outcome); Check ("read/write write", Outcome);
      Finish_Unmap ("read/write", Region);
      Expected (90 .. 95) := Update (1 .. 6);
      B.Read (Queue, Input, 0, Readback, Outcome); Check ("readback", Outcome);
      Require (Readback = Expected, "read/write map result and sentinels");
      Ada.Text_IO.Put_Line ("PASS: writable mappings followed by unmap and blocking readback; sentinels preserved");

      --  Write-invalidate (core 1.2): full overwrite of the mapped region.
      M.Map (Region, Queue, Input, 64, 16, M.Write_Invalidate, Result); Mapped ("write-invalidate map", Result);
      M.Read (Region, 0, Window (1 .. 4), Outcome);
      Require (Outcome.Kind = R.Invalid_Argument, "read refused on a write-invalidate map");
      M.Write (Region, 0, Fresh, Outcome); Check ("write-invalidate write", Outcome);
      Finish_Unmap ("write-invalidate", Region);
      Expected (64 .. 79) := Fresh;
      B.Read (Queue, Input, 0, Readback, Outcome); Check ("readback", Outcome);
      Require (Readback = Expected, "write-invalidate result and sentinels");
      Ada.Text_IO.Put_Line ("PASS: write-invalidate mapping fully overwritten; sentinels preserved");

      Consume (Parent, Queue, Device, Input, Output, Expected);

      --  Operation after every original owner closes.
      M.Map (Region, Queue, Input, 4, 12, M.Read_Write, Result); Mapped ("survivor map", Result);
      Retained := B.Borrow (Input);  --  Kept alive by the region's own reference.
      B.Close (Output, Outcome); Check ("close output", Outcome);
      B.Close (Input, Outcome); Check ("close input owner", Outcome);
      Q.Close (Queue, Outcome); Check ("close queue owner", Outcome);
      C.Close (Parent, Outcome); Check ("close context owner", Outcome);
      Survivor_Count := Map_Count (Retained);
      M.Read (Region, 0, Window (1 .. 12), Outcome); Check ("read after owners closed", Outcome);
      Require (Window (1 .. 12) = Expected (4 .. 15), "bytes after owners closed");
      M.Write (Region, 0, Update (1 .. 12), Outcome); Check ("write after owners closed", Outcome);
      Finish_Unmap ("survivor", Region);
      Ada.Text_IO.Put_Line ("PASS: region read, written, unmapped and closed after every original owner closed");
      Ada.Text_IO.Put_Line ("Native CL_MEM_MAP_COUNT (debug observation only): mapped" & Mapped_Count'Image &
                            ", after unmap" & Unmapped_Count'Image & ", mapped after owners closed" &
                            Survivor_Count'Image);
      Scope_Exit (Platform, Device);
   end Mapped_Regions;
end Map_Live;
