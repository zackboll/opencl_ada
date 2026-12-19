--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with OpenCL.Raw;

procedure Event_ABI is
   package CL renames OpenCL.Raw;
   use type CL.Event, CL.Int, CL.Size_T, CL.UInt, CL.ULong;
   function Event (I : CL.UInt) return CL.Event with Import, Convention => C, External_Name => "abi_event";
   function Queue return CL.Command_Queue with Import, Convention => C, External_Name => "abi_queue";
   function Layout (I : CL.UInt) return CL.Size_T with Import, Convention => C, External_Name => "abi_layout";
   function Expected (I : CL.UInt) return CL.Int with Import, Convention => C, External_Name => "abi_constant";

   Constants : constant array (CL.UInt range 0 .. 18) of CL.Int :=
     [CL.Int (CL.Event_Command_Queue), CL.Int (CL.Event_Command_Type), CL.Int (CL.Event_Reference_Count),
      CL.Int (CL.Event_Command_Execution_Status), CL.Int (CL.Event_Context), CL.Int (CL.Command_Marker),
      CL.Int (CL.Command_Barrier), CL.Queued, CL.Submitted, CL.Running, CL.Complete, CL.Invalid_Event,
      CL.Profiling_Info_Not_Available, CL.Int (CL.Profiling_Command_Queued), CL.Int (CL.Profiling_Command_Submit),
      CL.Int (CL.Profiling_Command_Start), CL.Int (CL.Profiling_Command_End), CL.Invalid_Event_Wait_List,
      CL.Exec_Status_Error_For_Events_In_Wait_List];
   type Handles is array (Positive range <>) of aliased CL.Event with Convention => C;
   Items : constant Handles := [Event (1), Event (0)];
   Output : aliased CL.Event := CL.Null_Event;
   Status : aliased CL.Int := 0;
   Count : aliased CL.UInt := 0;
   Stamp : aliased CL.ULong := 0;
   Written : aliased CL.Size_T := 0;
begin
   for I in Constants'Range loop
      pragma Assert (Constants (I) = Expected (I), "pinned event constant" & I'Image);
   end loop;
   pragma Assert (CL.Event'Size = 8 * Layout (0) and then CL.Event'Alignment = Layout (1), "event handle layout");
   pragma Assert (CL.UInt'Size = 8 * Layout (2), "event count width");
   pragma Assert (CL.Int'Size = 8 * Layout (3) and then CL.Int'First < 0, "signed execution representation");
   pragma Assert (CL.ULong'Size = 8 * Layout (4), "profiling timestamp width");
   pragma Assert (CL.Size_T'Size = 8 * Layout (5) and then CL.Size_T'Alignment = Layout (6), "size_t layout");
   pragma Assert (CL.Retain_Event (Event (0)) = -301, "retain status");
   pragma Assert (CL.Release_Event (Event (1)) = -302, "release status");
   pragma Assert (CL.Wait_For_Events (16#FEDC_0002#, Items (1)'Access) = -303, "wait status");
   pragma Assert (CL.Get_Event_Info (Event (2), CL.Event_Command_Execution_Status, 16#1800_0000_04#,
                                    Status'Address, Written'Access) = CL.Success, "execution query status");
   pragma Assert (Status = -1_879_048_177 and then Written = 16#2000_0000_04#, "signed execution and native size output");
   pragma Assert (CL.Get_Event_Info (Event (2), CL.Event_Reference_Count, 16#1800_0000_04#,
                                    Count'Address, Written'Access) = CL.Success, "reference query status");
   pragma Assert (Count = 16#ECBA_9876# and then Written = 4, "unsigned reference count output");
   pragma Assert (CL.Get_Event_Profiling_Info (Event (3), CL.Profiling_Command_Start, 8,
                                              Stamp'Address, Written'Access) = CL.Success, "profiling query status");
   pragma Assert (Stamp = 16#F123_4567_89AB_CDEF# and then Written = 8, "unsigned profiling output");
   pragma Assert (CL.Enqueue_Marker_With_Wait_List (Queue, 0, null, Output'Access) = CL.Success,
                  "marker status and nullable wait list");
   pragma Assert (Output = Event (2), "writable event output");
   pragma Assert (CL.Enqueue_Barrier_With_Wait_List (Queue, 2, Items (1)'Access, null) = -304,
                  "barrier status, array forwarding and nullable output");
   Ada.Text_IO.Put_Line ("PASS: event ABI: 7 C signatures, 19 constants, 5 layout checks, 8 calls and 4 output checks");
end Event_ABI;