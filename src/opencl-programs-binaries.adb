--  SPDX-License-Identifier: Apache-2.0

with Interfaces;
with Interfaces.C;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Devices;
with OpenCL.Queries;
with System;

package body OpenCL.Programs.Binaries is
   package C renames Interfaces.C;
   package CL renames Raw;
   package D renames Discovery;
   package DD renames D.Devices;
   package Views renames D.Borrowing;
   package R renames Results;
   use type CL.Program, CL.Device_ID, CL.Int, CL.Size_T, Interfaces.Unsigned_64, R.Outcome_Kind, System.Address;

   --  No OpenCL status uses this value, and no binary has this many bytes.
   Unwritten : constant CL.Int := CL.Int'First;
   Unreported : constant CL.Size_T := CL.Size_T'Last;

   type Native_Sizes is array (Positive range <>) of aliased CL.Size_T with Convention => C;
   type Native_Slots is array (Positive range <>) of aliased System.Address with Convention => C;
   type Native_Bytes is array (CL.Size_T range <>) of aliased C.unsigned_char with Convention => C;
   package Blocks is new Queries.Scratch (Native_Bytes);
   type Block_List is array (Positive range <>) of Blocks.Owner;

   Size_Width : constant CL.Size_T := CL.Size_T'Size / System.Storage_Unit;
   Slot_Width : constant CL.Size_T := System.Address'Size / System.Storage_Unit;

   --  Representable as an Ada length and, within Maximum, as native size_t.
   function Fits (Length : Interfaces.Unsigned_64; Maximum : CL.Size_T) return Boolean is
     (Length <= Interfaces.Unsigned_64 (Natural'Last) and then Length <= Interfaces.Unsigned_64 (Maximum));

   --  One-based position of ID, or zero.
   function Position (List : DD.Device_List; ID : CL.Device_ID) return Natural is
   begin
      for Index in List'Range loop
         if Views.Borrow (List (Index)) = ID then
            return Index;
         end if;
      end loop;
      return 0;
   end Position;

   function Read_Sizes (Owner : Program; Values : in out Native_Sizes) return R.Outcome is
      Bytes : constant CL.Size_T := CL.Size_T (Values'Length) * Size_Width;
      Written : aliased CL.Size_T := Unreported;
      Code : CL.Int;
   begin
      Values := [others => Unreported];
      Code := CL.Get_Program_Info
        (Owner.ID, CL.Program_Binary_Sizes, Bytes, Values (Values'First)'Address, Written'Access);
      if Code /= CL.Success then
         return (Kind => R.Runtime_Failure, Status => (True, Code));
      elsif Written /= Bytes or else (for some Size of Values => Size = Unreported) then
         return (Kind => R.Inconsistent_Response, Status => <>);
      end if;
      return (Kind => R.Success, Status => <>);
   end Read_Sizes;

   --  The runtime receives a copy of the pointer array and must not alter it.
   function Fill (Owner : Program; Slots : Native_Slots) return R.Outcome is
      Sent : aliased Native_Slots := Slots;
      Bytes : constant CL.Size_T := CL.Size_T (Slots'Length) * Slot_Width;
      Written : aliased CL.Size_T := Unreported;
      Code : constant CL.Int := CL.Get_Program_Info
        (Owner.ID, CL.Program_Binaries, Bytes, Sent (Sent'First)'Address, Written'Access);
   begin
      if Code /= CL.Success then
         return (Kind => R.Runtime_Failure, Status => (True, Code));
      elsif Written /= Bytes or else Sent /= Slots then
         return (Kind => R.Inconsistent_Response, Status => <>);
      end if;
      return (Kind => R.Success, Status => <>);
   end Fill;

   --  Read one size per listed device, then confirm that the list still holds.
   --  Changed means Devices no longer describes the program: discard Values and
   --  State, including a size query that failed because the count had moved.
   procedure Read_Associated_Sizes
     (Owner : Program; Devices : DD.Device_List; Budget : D.Limits; Values : in out Native_Sizes;
      State : out R.Outcome; Changed : out Boolean) is
   begin
      Changed := False;
      State := Read_Sizes (Owner, Values);
      declare
         Current : constant DD.Lists.Result := Associated_Devices (Owner, Budget);
      begin
         if Current.Kind = R.Success then
            Changed := Current.Length /= Devices'Length
              or else (for some Index in Devices'Range =>
                         Views.Borrow (Current.Value (Index)) /= Views.Borrow (Devices (Index)));
         elsif State.Kind = R.Success then
            State := (Kind => Current.Kind, Status => Current.Status);
         end if;
      end;
   end Read_Associated_Sizes;

   function Binary_Sizes (Owner : Program; Budget : D.Limits := D.Default_Limits) return Size_Lists.Result is
   begin
      if not Is_Open (Owner) then
         return Size_Lists.Failed (R.Invalid_Argument);
      end if;
      for Try in 1 .. Budget.Max_Attempts loop
         declare
            Devices : constant DD.Lists.Result := Associated_Devices (Owner, Budget);
         begin
            if Devices.Kind /= R.Success then
               return Size_Lists.Failed (Devices.Kind, Devices.Status);
            end if;
            declare
               Values : Native_Sizes (1 .. Devices.Length);
               State : R.Outcome;
               Changed : Boolean;
            begin
               Read_Associated_Sizes (Owner, Devices.Value, Budget, Values, State, Changed);
               if not Changed then
                  if State.Kind /= R.Success then
                     return Size_Lists.Failed (State.Kind, State.Status);
                  end if;
                  return (Kind => R.Success, Length => Devices.Length, Status => <>,
                          Value => [for Index in 1 .. Devices.Length => (Devices.Value (Index), Values (Index))]);
               end if;
            end;
         end;
      end loop;
      return Size_Lists.Failed (R.Retry_Exhausted);
   exception
      when Storage_Error =>
         return Size_Lists.Failed (R.Resource_Limit);
   end Binary_Sizes;

   function Binary_Size
     (Owner : Program; Device : D.Device; Budget : D.Limits := D.Default_Limits) return Sizes.Result
   is
      ID : constant CL.Device_ID := Views.Borrow (Device);
   begin
      if not Is_Open (Owner) or else ID = CL.Null_Device then
         return Sizes.Failed (R.Invalid_Argument);
      end if;
      declare
         Devices : constant DD.Lists.Result := Associated_Devices (Owner, Budget);
      begin
         if Devices.Kind /= R.Success then
            return Sizes.Failed (Devices.Kind, Devices.Status);
         elsif Position (Devices.Value, ID) = 0 then
            return Sizes.Failed (R.Invalid_Argument);
         end if;
      end;
      declare
         List : constant Size_Lists.Result := Binary_Sizes (Owner, Budget);
      begin
         if List.Kind /= R.Success then
            return Sizes.Failed (List.Kind, List.Status);
         end if;
         --  Match by identity: the confirmed list may have been reordered.
         for Item of List.Value loop
            if Views.Borrow (Item.Device) = ID then
               return (Kind => R.Success, Status => <>, Value => Item.Size);
            end if;
         end loop;
         return Sizes.Failed (R.Invalid_Argument);
      end;
   exception
      when Storage_Error =>
         return Sizes.Failed (R.Resource_Limit);
   end Binary_Size;

   package Type_Query is new Queries.Fixed (CL.Program_Binary_Type);

   function Binary_Type
     (Owner : Program; Device : D.Device; Budget : D.Limits := D.Default_Limits) return Binary_Types.Result
   is
      ID : constant CL.Device_ID := Views.Borrow (Device);
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is
        (CL.Get_Program_Build_Info (Owner.ID, ID, CL.Program_Binary_Type_Info, Capacity, Data, Written));
   begin
      if not Is_Open (Owner) or else ID = CL.Null_Device then
         return Binary_Types.Failed (R.Invalid_Argument);
      end if;
      declare
         Devices : constant DD.Lists.Result := Associated_Devices (Owner, Budget);
      begin
         if Devices.Kind /= R.Success then
            return Binary_Types.Failed (Devices.Kind, Devices.Status);
         elsif Position (Devices.Value, ID) = 0 then
            return Binary_Types.Failed (R.Invalid_Argument);
         end if;
      end;
      declare
         Reply : constant Type_Query.Output.Result := Type_Query.Read (Query'Access, Budget.Max_Information_Bytes);
      begin
         if Reply.Kind /= R.Success then
            return Binary_Types.Failed (Reply.Kind, Reply.Status);
         end if;
         return (Kind => R.Success, Status => <>,
                 Value => (Code => Reply.Value, Class =>
                   (case Reply.Value is
                       when CL.Program_Binary_Type_None            => No_Binary,
                       when CL.Program_Binary_Type_Compiled_Object => Compiled_Object,
                       when CL.Program_Binary_Type_Library         => Library,
                       when CL.Program_Binary_Type_Executable      => Executable,
                       when others                                 => Unrecognized)));
      end;
   end Binary_Type;

   procedure Export_Binary
     (Owner : Program; Device : D.Device; Into : in out Buffers.Byte_Array;
      Result : out Export_Result; Budget : Binary_Limits := Default_Binary_Limits)
   is
      ID : constant CL.Device_ID := Views.Borrow (Device);

      procedure Reject (Kind : R.Failure_Kind) is
      begin
         Result := (State => Export_Rejected, Outcome => (Kind => Kind, Status => <>), Length => 0);
      end Reject;

      procedure Query_Failed (Outcome : R.Outcome) is
      begin
         Result := (State => Export_Query_Failed, Outcome => Outcome, Length => 0);
      end Query_Failed;

      --  One complete retrieval. Changed means the metadata moved underneath it.
      procedure Attempt (Devices : DD.Device_List; Selected : Positive; Changed : out Boolean) is
         Before, After : Native_Sizes (1 .. Devices'Length);
         Held : Block_List (1 .. Devices'Length);
         Again : Blocks.Owner;
         Slots : Native_Slots (1 .. Devices'Length) := [others => System.Null_Address];
         Remaining : CL.Size_T := Budget.Max_Total_Bytes;
         State : R.Outcome;
         Holds : Boolean;

         --  Same devices, order and sizes as the snapshot the buffers were
         --  allocated from. Otherwise the attempt is retried or has failed.
         procedure Revalidate is
            Reply : R.Outcome;
         begin
            Holds := False;
            Read_Associated_Sizes (Owner, Devices, Budget.Information, After, Reply, Changed);
            if not Changed then
               if Reply.Kind /= R.Success then
                  Query_Failed (Reply);
               else
                  Changed := After /= Before;
                  Holds := not Changed;
               end if;
            end if;
         end Revalidate;
      begin
         Read_Associated_Sizes (Owner, Devices, Budget.Information, Before, State, Changed);
         if Changed then
            return;
         elsif State.Kind /= R.Success then
            Query_Failed (State);
            return;
         end if;
         --  A second agreeing read before acting on the snapshot.
         Revalidate;
         if not Holds then
            return;
         elsif Before (Selected) = 0 then
            Result := (State => Binary_Unavailable, Outcome => State, Length => 0);
            return;
         end if;
         for Size of Before loop
            if Size /= 0 then
               if not Fits (Interfaces.Unsigned_64 (Size), Budget.Max_Binary_Bytes) or else Size > Remaining then
                  Reject (R.Resource_Limit);
                  return;
               end if;
               Remaining := Remaining - Size;
            end if;
         end loop;
         if Before (Selected) > Remaining
           or else Interfaces.Unsigned_64 (Before (Selected)) > Interfaces.Unsigned_64 (Into'Length)
         then
            Reject (R.Resource_Limit);
            return;
         end if;

         for Index in Before'Range loop
            if Before (Index) /= 0 then
               Held (Index).Data := new Native_Bytes'(0 .. Before (Index) - 1 => 0);
               Slots (Index) := Held (Index).Data (0)'Address;
            end if;
         end loop;
         --  A byte the runtime leaves unwritten differs between the two prefills.
         Again.Data := new Native_Bytes'(0 .. Before (Selected) - 1 => 16#FF#);
         State := Fill (Owner, Slots);
         if State.Kind = R.Success then
            --  Never repeat a retrieval into buffers that no longer match.
            Revalidate;
            if not Holds then
               return;
            end if;
            Slots (Selected) := Again.Data (0)'Address;
            State := Fill (Owner, Slots);
         end if;
         if State.Kind /= R.Success then
            Query_Failed (State);
            return;
         end if;
         Revalidate;
         if not Holds then
            return;
         elsif Again.Data.all /= Held (Selected).Data.all then
            Query_Failed ((Kind => R.Inconsistent_Response, Status => <>));
            return;
         end if;
         declare
            Target : Integer := Into'First;
         begin
            for Offset in Again.Data'Range loop
               if Offset /= 0 then
                  Target := Target + 1;
               end if;
               Into (Target) := Buffers.Byte (Again.Data (Offset));
            end loop;
         end;
         Result := (State => Exported, Outcome => State, Length => Natural (Before (Selected)));
      end Attempt;
   begin
      Reject (R.Invalid_Argument);
      if not Is_Open (Owner) or else ID = CL.Null_Device then
         return;
      end if;
      for Try in 1 .. Budget.Information.Max_Attempts loop
         declare
            Devices : constant DD.Lists.Result := Associated_Devices (Owner, Budget.Information);
            Selected : Natural;
            Changed : Boolean;
         begin
            if Devices.Kind /= R.Success then
               Query_Failed ((Kind => Devices.Kind, Status => Devices.Status));
               return;
            end if;
            Selected := Position (Devices.Value, ID);
            if Selected = 0 then
               Reject (R.Invalid_Argument);
               return;
            end if;
            Attempt (Devices.Value, Selected, Changed);
            if not Changed then
               return;
            end if;
         end;
      end loop;
      Query_Failed ((Kind => R.Retry_Exhausted, Status => <>));
   exception
      when Storage_Error =>
         Reject (R.Resource_Limit);
   end Export_Binary;

   procedure Create_From_Binary
     (Owner : in out Program; On_Context : Contexts.Context; Device : D.Device;
      Binary : Buffers.Byte_Array; Result : out Creation_Result;
      Budget : Binary_Limits := Default_Binary_Limits)
   is
      ID : constant CL.Device_ID := Views.Borrow (Device);
      Length : constant Interfaces.Unsigned_64 := Binary'Length;
   begin
      Result := (State => Creation_Rejected, Outcome => (Kind => R.Invalid_Argument, Status => <>),
                 Binary_Status => (Present => False), Cleanup => (Kind => R.Success, Status => <>));
      if Is_Open (Owner) or else not Contexts.Is_Open (On_Context) or else ID = CL.Null_Device or else Length = 0 then
         return;
      elsif not Fits (Length, CL.Size_T'Min (Budget.Max_Binary_Bytes, Budget.Max_Total_Bytes)) then
         Result.Outcome := (Kind => R.Resource_Limit, Status => <>);
         return;
      end if;
      declare
         Devices : constant DD.Lists.Result := Contexts.Associated_Devices (On_Context, Budget.Information);
      begin
         if Devices.Kind /= R.Success then
            Result.State := Context_Query_Failed;
            Result.Outcome := (Kind => Devices.Kind, Status => Devices.Status);
            return;
         elsif Position (Devices.Value, ID) = 0 then
            return;
         end if;
      end;
      declare
         Bytes : Blocks.Owner;
         Size : aliased constant CL.Size_T := CL.Size_T (Length);
         Item : aliased constant CL.Device_ID := ID;
         Slot : aliased CL.Binary_Byte_Pointer;
         Status, Code : aliased CL.Int := Unwritten;
         Native : CL.Program;
         Index : CL.Size_T := 0;
      begin
         Bytes.Data := new Native_Bytes (0 .. Size - 1);
         for Byte of Binary loop
            Bytes.Data (Index) := C.unsigned_char (Byte);
            Index := Index + 1;
         end loop;
         --  Slot designates the local copy, which outlives the native call.
         Slot := Bytes.Data (0)'Unchecked_Access;
         Native := CL.Create_Program_With_Binary
           (On_Context => Contexts.Borrow (On_Context), Num_Devices => 1, Device_List => Item'Access,
            Lengths => Size'Access, Binaries => Slot'Access, Binary_Status => Status'Access,
            Errcode_Ret => Code'Access);
         if Status /= Unwritten then
            Result.Binary_Status := (True, Status);
         end if;

         if Code = Unwritten then
            Result.State := Contradictory_Response;
            Result.Outcome := (Kind => R.Inconsistent_Response, Status => <>);
         elsif Code = CL.Success then
            if Native /= CL.Null_Program and then Status = CL.Success then
               Owner.ID := Native;
               Result.State := Created;
               Result.Outcome := (Kind => R.Success, Status => (True, Code));
               return;
            end if;
            Result.State := Contradictory_Response;
            Result.Outcome := (Kind => R.Inconsistent_Response, Status => (True, Code));
         else
            Result.State :=
              (if Code = CL.Invalid_Binary or else Status = CL.Invalid_Binary then Binary_Rejected
               else Creation_Failed);
            Result.Outcome := (Kind => R.Runtime_Failure, Status => (True, Code));
         end if;

         --  Never publish, and never leak, a reference returned with a failure.
         if Native /= CL.Null_Program then
            declare
               Released : constant CL.Int := CL.Release_Program (Native);
            begin
               Result.Cleanup :=
                 (Kind => (if Released = CL.Success then R.Success else R.Runtime_Failure),
                  Status => (True, Released));
            end;
         end if;
      end;
   exception
      when Storage_Error =>
         Result.State := Creation_Rejected;
         Result.Outcome := (Kind => R.Resource_Limit, Status => <>);
   end Create_From_Binary;
end OpenCL.Programs.Binaries;
