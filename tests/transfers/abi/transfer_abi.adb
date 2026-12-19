--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with Interfaces.C;
with OpenCL.Raw;
with System;

procedure Transfer_ABI is
   package CL renames OpenCL.Raw;
   use type CL.Event, CL.Int, CL.Size_T, Interfaces.C.unsigned;

   function Queue return CL.Command_Queue with Import, Convention => C, External_Name => "abi_queue";
   function Memory return CL.Mem with Import, Convention => C, External_Name => "abi_memory";
   function Event (I : Interfaces.C.unsigned) return CL.Event
     with Import, Convention => C, External_Name => "abi_event";
   function High return CL.Size_T with Import, Convention => C, External_Name => "abi_high";
   procedure Expect (Host : System.Address; List : access constant CL.Event; Output : access CL.Event)
     with Import, Convention => C, External_Name => "abi_expect";
   function Steps return Interfaces.C.unsigned with Import, Convention => C, External_Name => "abi_steps";
   procedure Constants (Read, Write : CL.Command_Type; No, Yes : CL.Bool)
     with Import, Convention => C, External_Name => "abi_constants";

   Source : aliased constant array (1 .. 2) of Interfaces.Unsigned_8 := [16#5A#, 16#C3#];
   Target : aliased array (1 .. 2) of Interfaces.Unsigned_8 := [0, 0];
   Waits : aliased constant array (1 .. 3) of aliased CL.Event := [Event (2), Event (0), Event (1)];
   Output : aliased CL.Event := CL.Null_Event;
   Wide : constant CL.Size_T := High;
   Count : constant CL.UInt := Waits'Length;
begin
   Constants (CL.Command_Read_Buffer, CL.Command_Write_Buffer, CL.False_Value, CL.True_Value);
   pragma Assert (CL.Retain_Command_Queue (Queue) = -401, "exact retain status");
   pragma Assert (CL.Release_Command_Queue (Queue) = -402, "exact release status");

   Expect (Source (1)'Address, Waits (1)'Access, Output'Access);
   pragma Assert (CL.Enqueue_Write_Buffer (Queue, Memory, CL.False_Value, Wide + 3, Wide + 5, Source (1)'Address,
                                          Count, Waits (1)'Access, Output'Access) = CL.Success, "write status");
   pragma Assert (Output = Event (3), "native event written through the output pointer");

   Output := CL.Null_Event;
   Expect (Target (1)'Address, null, Output'Access);
   pragma Assert (CL.Enqueue_Read_Buffer (Queue, Memory, CL.False_Value, Wide + 3, Wide + 5, Target (1)'Address,
                                         0, null, Output'Access) = CL.Out_Of_Resources, "exact read failure");
   pragma Assert (Target = [16#3E#, 16#81#], "read byte direction");
   pragma Assert (CL.Enqueue_Read_Buffer (Queue, Memory, CL.False_Value, Wide + 3, Wide + 5, Target (1)'Address,
                                         0, null, Output'Access) = -403, "exact unrecognized status");
   pragma Assert (Steps = 5, "all wrapped calls reached");
   Ada.Text_IO.Put_Line
     ("PASS: transfer ABI: 4 C signatures, 2 command types, CL_FALSE, full-width size_t and 5 wrapped calls");
end Transfer_ABI;
