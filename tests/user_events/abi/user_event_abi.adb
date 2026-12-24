--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with OpenCL.Raw;

procedure User_Event_ABI is
   package CL renames OpenCL.Raw;
   use type CL.Event, CL.Int, CL.Long, CL.Size_T;
   function Context return CL.Context with Import, Convention => C, External_Name => "abi_context";
   function Event return CL.Event with Import, Convention => C, External_Name => "abi_event";
   function Layout (I : CL.UInt) return CL.Size_T with Import, Convention => C, External_Name => "abi_layout";
   function Expected (I : CL.UInt) return CL.Long with Import, Convention => C, External_Name => "abi_constant";
   procedure Done with Import, Convention => C, External_Name => "abi_done";

   Constants : constant array (CL.UInt range 0 .. 7) of CL.Long :=
     [CL.Long (CL.Command_User), CL.Long (CL.Submitted), CL.Long (CL.Complete), CL.Long (CL.Invalid_Operation),
      CL.Long (CL.Invalid_Event), CL.Long (CL.Invalid_Value), CL.Long (CL.Invalid_Context),
      CL.Long (CL.Exec_Status_Error_For_Events_In_Wait_List)];
   Status : aliased CL.Int := 0;
begin
   for I in Constants'Range loop
      pragma Assert (Constants (I) = Expected (I), "pinned user event constant" & I'Image);
   end loop;
   pragma Assert (CL.Event'Size = 8 * Layout (0) and then CL.Event'Alignment = Layout (1), "event handle layout");
   pragma Assert (CL.Context'Size = 8 * Layout (2), "context handle layout");
   pragma Assert (CL.Int'Size = 8 * Layout (3) and then CL.Int'Alignment = Layout (4) and then CL.Int'First < 0
                    and then Layout (6) = 1, "signed execution status representation");
   pragma Assert (CL.Command_Type'Size = 8 * Layout (5) and then Layout (7) = 1
                    and then CL.Command_Type'Pos (CL.Command_Type'First) = 0, "command type representation");
   pragma Assert (CL.Create_User_Event (Context, Status'Access) = CL.Null_Event and then Status = -1_879_048_177,
                  "creation result and signed status output");
   pragma Assert (CL.Create_User_Event (Context, null) = Event, "created handle and nullable status");
   pragma Assert (CL.Set_User_Event_Status (Event, CL.Complete) = -601, "completion status forwarding");
   pragma Assert (CL.Set_User_Event_Status (Event, CL.Int'First) = -602, "minimum status forwarding");
   pragma Assert (CL.Set_User_Event_Status (Event, -123_456_789) = -603, "negative status forwarding");
   pragma Assert (CL.Set_User_Event_Status (Event, CL.Int'Last) = -604, "maximum status forwarding");
   Done;
   Ada.Text_IO.Put_Line ("PASS: user event ABI: 2 C signatures, 8 constants, 4 layout checks and 6 calls");
end User_Event_ABI;
