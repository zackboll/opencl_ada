--  SPDX-License-Identifier: Apache-2.0
with Ada.Text_IO;
with OpenCL.Raw;
with System;

procedure Image_Mapping_ABI is
   package CL renames OpenCL.Raw;
   use type CL.Command_Type, CL.Map_Flags, CL.Int, CL.Event, CL.Size_T, System.Address;
   function Token (Index : CL.UInt) return System.Address with Import, Convention => C;
   function Queue_Token (Index : CL.UInt) return CL.Command_Queue with Import, Convention => C, External_Name => "token";
   function Image_Token (Index : CL.UInt) return CL.Mem with Import, Convention => C, External_Name => "token";
   function Event_Token (Index : CL.UInt) return CL.Event with Import, Convention => C, External_Name => "token";
   type Triple is array (1 .. 3) of aliased CL.Size_T with Convention => C;
   Origin : aliased constant Triple := [16#A000000000000011#, 16#A000000000000012#, 16#A000000000000013#];
   Extent : aliased constant Triple := [16#B000000000000022#, 16#B000000000000023#, 16#B000000000000024#];
   Events : constant array (1 .. 2) of aliased CL.Event := [Event_Token (2), Event_Token (3)];
   Queue : constant CL.Command_Queue := Queue_Token (0);
   Image : constant CL.Mem := Image_Token (1);
   Row, Slice : aliased CL.Size_T := 0;
   Event : aliased CL.Event := CL.Null_Event;
   Code : aliased CL.Int := 0;
   Ptr : System.Address;
begin
   pragma Assert (CL.Command_Map_Image = 16#11FC# and CL.Map_Read = 1 and CL.Map_Write = 2
                  and CL.Map_Write_Invalidate_Region = 4);
   Ptr := CL.Enqueue_Map_Image
     (Queue, Image, 16#F0010002#, 16#9000000040000003#, Origin (1)'Access, Extent (1)'Access,
      Row'Access, Slice'Access, 2, Events (1)'Access, Event'Access, Code'Access);
   pragma Assert (Ptr = Token (5) and Code = -123456789 and Event = Event_Token (4)
                  and Row = 16#C000000000000033# and Slice = 16#D000000000000044#);
   Row := 0;
   Ptr := CL.Enqueue_Map_Image
     (Queue, Image, 16#F0010002#, 16#9000000040000003#, Origin (1)'Access, Extent (1)'Access,
      Row'Access, null, 0, null, null, null);
   pragma Assert (Ptr = Token (5) and Row = 16#C000000000000033#);
   Ada.Text_IO.Put_Line ("PASS: image mapping ABI");
end Image_Mapping_ABI;
