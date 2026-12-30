--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;
with Interfaces.C;
with OpenCL.Discovery.Borrowing;
with OpenCL.Programs.Binaries;
with OpenCL.Queries;
with System;

package body OpenCL.Programs.Compilation is
   package CL renames Raw;
   package C renames Interfaces.C;
   package DD renames Discovery.Devices;
   package Views renames Discovery.Borrowing;
   package R renames Results;
   use type CL.Program, CL.Context, CL.Device_ID, CL.Int, CL.Size_T, R.Outcome_Kind;

   Invalid : constant R.Outcome := (R.Invalid_Argument, Status => <>);
   Too_Large : constant R.Outcome := (R.Resource_Limit, Status => <>);
   OK : constant R.Outcome := (R.Success, Status => <>);
   Flag : constant String := "-create-library";

   type Native_Devices is array (Positive range <>) of aliased CL.Device_ID with Convention => C;
   type Native_Programs is array (Positive range <>) of aliased CL.Program with Convention => C;
   type Name_Array is array (Positive range <>) of aliased CL.Source_Char_Pointer with Convention => C;
   Device_Width : constant CL.Size_T := Native_Devices'Component_Size / System.Storage_Unit;
   Program_Width : constant CL.Size_T := Native_Programs'Component_Size / System.Storage_Unit;
   Name_Width : constant CL.Size_T := Name_Array'Component_Size / System.Storage_Unit;
   package Device_Buffers is new Queries.Scratch (Native_Devices);
   package Program_Buffers is new Queries.Scratch (Native_Programs);
   package Names is new Queries.Scratch (Name_Array);
   package Characters is new Queries.Scratch (C.char_array);

   --  All native counts fit cl_uint on the qualified targets. Cap the sum
   --  at Natural'Last as well, and divide before multiplying any stride.
   pragma Compile_Time_Error (Natural'Last > CL.UInt'Pos (CL.UInt'Last), "native count too small");
   subtype Size is CL.Size_T;
   function Room (Budget : Limits) return Size is
     (Size'Min (Budget.Max_Total_Bytes, Size (Natural'Last)));

   function Reserve (Left : in out Size; Count : Size; Width : Size := 1) return Boolean is
   begin
      if Count > Left / Width then
         return False;
      end if;
      Left := Left - Count * Width;
      return True;
   end Reserve;

   function Has_NUL (Text : String) return Boolean is (for some Ch of Text => Ch = ASCII.NUL);

   function Member (Item : Discovery.Device; List : DD.Device_List) return Boolean is
     (for some Other of List => Views.Borrow (Other) = Views.Borrow (Item));

   function Selection (Devices : DD.Device_List; Available : DD.Lists.Result) return R.Outcome is
   begin
      if Available.Kind /= R.Success then
         return (Available.Kind, Available.Status);
      elsif (for some Item of Devices => not Member (Item, Available.Value)) then
         return Invalid;
      end if;
      return OK;
   end Selection;

   function Validate (Devices : DD.Device_List; Options : String; Output : Output_Kind;
                      Budget : Build_Limits; Left : in out Size; Length : out Size) return R.Outcome is
      Count : constant Size := Devices'Length;
   begin
      Length := Options'Length;
      if Count = 0 then
         return Invalid;
      end if;
      if Output = Library then
         Length := Length + Flag'Length + (if Length = 0 then 0 else 1);
      end if;
      if Devices'Length > Budget.Max_Devices or else Count > Budget.Max_Device_Bytes / Device_Width
        or else Length > Budget.Max_Option_Bytes or else not Reserve (Left, Count, Device_Width)
        or else (Length /= 0 and then not Reserve (Left, Length + 1))
      then
         return Too_Large;
      elsif Has_NUL (Options) then
         return Invalid;
      end if;
      for I in Devices'Range loop
         if Views.Borrow (Devices (I)) = CL.Null_Device or else Member (Devices (I), Devices (Devices'First .. I - 1)) then
            return Invalid;
         end if;
      end loop;
      return OK;
   end Validate;

   procedure Put (Into : in out C.char_array; Next : in out Size; Text : String) is
   begin
      for Ch of Text loop
         Into (Next) := C.To_C (Ch);
         Next := Next + 1;
      end loop;
   end Put;

   procedure Prepare (Devices : DD.Device_List; Options : String; Output : Output_Kind; Length : Size;
                      IDs : in out Device_Buffers.Owner; Bytes : in out Characters.Owner) is
      Next : Size := 0;
   begin
      IDs.Data := new Native_Devices'[for Item of Devices => Views.Borrow (Item)];
      if Length > 0 then
         Bytes.Data := new C.char_array (0 .. Length);
         if Output = Library then
            Put (Bytes.Data.all, Next, Flag);
            if Options'Length > 0 then
               Put (Bytes.Data.all, Next, " ");
            end if;
         end if;
         Put (Bytes.Data.all, Next, Options);
         Bytes.Data (Length) := C.nul;
      end if;
   end Prepare;

   function Same_Context (Item : Program; ID : CL.Context; Budget : Discovery.Limits) return R.Outcome is
      Actual : constant Context_Identities.Result := Associated_Context (Item, Budget);
   begin
      if Actual.Kind /= R.Success then
         return (Actual.Kind, Actual.Status);
      elsif Actual.Value /= ID then
         return Invalid;
      end if;
      return OK;
   end Same_Context;

   function Compile
     (Owner : Program; Devices : DD.Device_List; Headers : Header_List := [];
      Options : String := ""; Budget : Limits := Default_Limits) return R.Outcome
   is
      Left : Size := Room (Budget);
      Length, Total, Next : Size := 0;
      Result : R.Outcome;
      IDs : Device_Buffers.Owner;
      Programs : Program_Buffers.Owner;
      Slots : Names.Owner;
      Bytes, Text : Characters.Owner;
      Code : CL.Int;
   begin
      if not Is_Open (Owner) or else not Owner.From_Source then
         return Invalid;
      end if;
      Result := Validate (Devices, Options, Executable, Budget.Build, Left, Length);
      if Result.Kind /= R.Success then
         return Result;
      elsif Headers'Length > Budget.Max_Headers
        or else not Reserve (Left, Headers'Length, Program_Width + Name_Width)
      then
         return Too_Large;
      end if;
      for I in Headers'Range loop
         declare
            H : Header renames Headers (I);
         begin
            if H.Source = null or else not Is_Open (H.Source.all) or else not H.Source.From_Source
              or else H.Name = null or else H.Name'Length = 0
            then
               return Invalid;
            elsif H.Name'Length > Budget.Max_Name_Bytes or else not Reserve (Left, Size (H.Name'Length) + 1) then
               return Too_Large;
            elsif Has_NUL (H.Name.all) or else
              (for some J in Headers'First .. I - 1 => Headers (J).Name.all = H.Name.all)
            then
               return Invalid;
            end if;
            Total := Total + Size (H.Name'Length) + 1;
         end;
      end loop;
      Result := Selection (Devices, Associated_Devices (Owner, Budget.Build.Information));
      if Result.Kind /= R.Success then
         return Result;
      end if;
      if Headers'Length /= 0 then
         declare
            Parent : constant Context_Identities.Result := Associated_Context (Owner, Budget.Build.Information);
         begin
            if Parent.Kind /= R.Success then
               return (Parent.Kind, Parent.Status);
            end if;
            for H of Headers loop
               Result := Same_Context (H.Source.all, Parent.Value, Budget.Build.Information);
               if Result.Kind /= R.Success then
                  return Result;
               end if;
            end loop;
         end;
         Programs.Data := new Native_Programs (1 .. Headers'Length);
         Slots.Data := new Name_Array (1 .. Headers'Length);
         Text.Data := new C.char_array (0 .. Total - 1);
         for I in Headers'Range loop
            declare
               J : constant Positive := I - Headers'First + 1;
            begin
               Programs.Data (J) := Headers (I).Source.ID;
               --  Only the synchronous call sees these pointers into Text.
               Slots.Data (J) := Text.Data (Next)'Unchecked_Access;
               Put (Text.Data.all, Next, Headers (I).Name.all);
               Text.Data (Next) := C.nul;
               Next := Next + 1;
            end;
         end loop;
      end if;
      Prepare (Devices, Options, Executable, Length, IDs, Bytes);
      Code := CL.Compile_Program
        (Owner.ID, Devices'Length, IDs.Data (1)'Access,
         (if Length = 0 then null else Bytes.Data (0)'Access), Headers'Length,
         (if Headers'Length = 0 then null else Programs.Data (1)'Access),
         (if Headers'Length = 0 then null else Slots.Data (1)'Access), null, System.Null_Address);
      return ((if Code = CL.Success then R.Success else R.Runtime_Failure), (True, Code));
   exception
      when Storage_Error => return Too_Large;
   end Compile;

   function Check_Inputs (Devices : DD.Device_List; Inputs : Program_List; Parent : CL.Context;
                          Budget : Discovery.Limits) return R.Outcome is
      Result : R.Outcome;
   begin
      for Item of Inputs loop
         if Item.Source = null or else not Is_Open (Item.Source.all) or else Item.Source.Failed_Link then
            return Invalid;
         end if;
         Result := Same_Context (Item.Source.all, Parent, Budget);
         if Result.Kind /= R.Success then
            return Result;
         end if;
      end loop;
      for Device of Devices loop
         declare
            Present : Natural := 0;
         begin
            for Item of Inputs loop
               declare
                  List : constant DD.Lists.Result := Associated_Devices (Item.Source.all, Budget);
               begin
                  if List.Kind /= R.Success then
                     return (List.Kind, List.Status);
                  elsif Member (Device, List.Value) then
                     declare
                        Kind : constant Binaries.Binary_Types.Result := Binaries.Binary_Type (Item.Source.all, Device, Budget);
                     begin
                        if Kind.Kind /= R.Success then
                           return (Kind.Kind, Kind.Status);
                        end if;
                        case Kind.Value.Class is
                           when Binaries.Compiled_Object | Binaries.Library => Present := Present + 1;
                           when Binaries.No_Binary => null;
                           when Binaries.Executable | Binaries.Unrecognized => return Invalid;
                        end case;
                     end;
                  end if;
               end;
            end loop;
            --  The all-absent case skips this device; do not filter the list.
            if Present /= 0 and then Present /= Inputs'Length then
               return Invalid;
            end if;
         end;
      end loop;
      return OK;
   end Check_Inputs;

   procedure Link
     (Owner : in out Program; On_Context : Contexts.Context; Devices : DD.Device_List;
      Inputs : Program_List; Output : Output_Kind; Result : out R.Outcome;
      Options : String := ""; Budget : Limits := Default_Limits)
   is
      Left : Size := Room (Budget);
      Length : Size;
      IDs : Device_Buffers.Owner;
      Handles : Program_Buffers.Owner;
      Bytes : Characters.Owner;
      Unwritten : constant CL.Int := CL.Int'First;
      Code : aliased CL.Int := Unwritten;
      ID : CL.Program;
   begin
      if Is_Open (Owner) or else not Contexts.Is_Open (On_Context) or else Inputs'Length = 0 then
         Result := Invalid;
         return;
      elsif Inputs'Length > Budget.Max_Inputs or else not Reserve (Left, Inputs'Length, Program_Width) then
         Result := Too_Large;
         return;
      end if;
      Result := Validate (Devices, Options, Output, Budget.Build, Left, Length);
      if Result.Kind /= R.Success then
         return;
      elsif Ada.Strings.Fixed.Index (Options, Flag) /= 0 then
         Result := Invalid;
         return;
      end if;
      Result := Selection (Devices, Contexts.Associated_Devices (On_Context, Budget.Build.Information));
      if Result.Kind /= R.Success then
         return;
      end if;
      Result := Check_Inputs (Devices, Inputs, Contexts.Borrow (On_Context), Budget.Build.Information);
      if Result.Kind /= R.Success then
         return;
      end if;
      Prepare (Devices, Options, Output, Length, IDs, Bytes);
      Handles.Data := new Native_Programs'[for Item of Inputs => Item.Source.ID];
      ID := CL.Link_Program
        (Contexts.Borrow (On_Context), Devices'Length, IDs.Data (1)'Access,
         (if Length = 0 then null else Bytes.Data (0)'Access), Inputs'Length,
         Handles.Data (1)'Access, null, System.Null_Address, Code'Access);
      if Code = Unwritten then
         Result := (R.Inconsistent_Response, Status => <>);
      elsif (if ID = CL.Null_Program then Code = CL.Success
             else Code not in CL.Success | CL.Link_Program_Failure)
        or else (for some Item of Inputs => ID = Item.Source.ID)
      then
         --  An ambiguous handle is neither published nor released.
         Result := (R.Inconsistent_Response, (True, Code));
      elsif Code /= CL.Success then
         Result := (R.Runtime_Failure, (True, Code));
         if ID /= CL.Null_Program then
            --  The link began and failed: this new reference is ours.
            Owner.ID := ID;
            Owner.Failed_Link := True;
         end if;
      else
         Owner.ID := ID;
         Result := (R.Success, (True, Code));
      end if;
   exception
      when Storage_Error => Result := Too_Large;
   end Link;
end OpenCL.Programs.Compilation;
