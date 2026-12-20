--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Ordered_Sets;
with Ada.Strings.Unbounded;
with Interfaces.C;

package body OpenCL.Capabilities is
   package US renames Ada.Strings.Unbounded;
   package C renames Interfaces.C;
   use type C.char, V.Version_Source, V.Inventory_Source;

   function Failed (Kind : R.Failure_Kind; Status : R.Runtime_Status := (Present => False))
                    return V.Inventory is
     ((Kind => Kind, Length => 0, Status => Status));

   function Unavailable return V.Inventory is
     ((Kind => R.Success, Length => 0, Status => <>, Source => V.Unavailable, Value => []));

   function Parse_Version (Text : String; Prefix : String) return V.Reports.Result is
      Major, Minor : Natural := 0;
      Index : Natural := Text'First;

      function Consume_Digits (Value : out Natural; Bound : Natural) return Boolean is
         First : constant Natural := Index;
         Digit : Natural;
      begin
         Value := 0;
         while Index <= Text'Last and then Text (Index) in '0' .. '9' loop
            Digit := Character'Pos (Text (Index)) - Character'Pos ('0');
            if Value > (Bound - Digit) / 10 then
               return False;
            end if;
            Value := 10 * Value + Digit;
            Index := Index + 1;
         end loop;
         return Index > First;
      end Consume_Digits;
   begin
      if Text'Length <= Prefix'Length or else Text (Index .. Index + Prefix'Length - 1) /= Prefix then
         return V.Reports.Failed (R.Inconsistent_Response);
      end if;
      Index := Index + Prefix'Length;
      if not Consume_Digits (Major, V.Major_Number'Last) or else Major = 0
        or else Index > Text'Last or else Text (Index) /= '.'
      then
         return V.Reports.Failed (R.Inconsistent_Response);
      end if;
      Index := Index + 1;
      if not Consume_Digits (Minor, V.Minor_Number'Last) or else Index > Text'Last
        or else Text (Index) /= ' '
      then
         return V.Reports.Failed (R.Inconsistent_Response);
      end if;
      return (Kind => R.Success, Status => <>, Value => (Source => V.Legacy_Text, Major => Major, Minor => Minor));
   end Parse_Version;

   function At_Least (Text : V.Report; Major, Minor : Natural) return Boolean is
     (Text.Major > Major or else (Text.Major = Major and then Text.Minor >= Minor));

   function Same_Revision (Text : V.Report; Number : V.Version_Triple) return Boolean is
     (Text.Major = Number.Major and then Text.Minor = Number.Minor);

   function Reconcile (Text : V.Report; Numeric : Packed.Output.Result; Source : V.Version_Source)
                       return V.Reports.Result is
   begin
      if Numeric.Kind /= R.Success then
         return V.Reports.Failed (Numeric.Kind, Numeric.Status);
      end if;
      declare
         Value : constant V.Version_Triple := V.Decode (Numeric.Value);
      begin
         if (Text.Source = V.Legacy_Text and then not Same_Revision (Text, Value)) or else Value.Major = 0 then
            return V.Reports.Failed (R.Inconsistent_Response);
         end if;
         return (case Source is
                    when V.Core_Query => (Kind => R.Success, Status => <>, Value => (Source => V.Core_Query, Version => Value)),
                    when V.KHR_Query  => (Kind => R.Success, Status => <>, Value => (Source => V.KHR_Query, Version => Value)),
                    when others       => V.Reports.Failed (R.Invalid_Argument));
      end;
   end Reconcile;

   package Name_Sets is new Ada.Containers.Ordered_Sets (US.Unbounded_String, US."<", US."=");
   package Revisions is new Ada.Containers.Ordered_Sets (Natural);

   function Token_Character (Ch : Character) return Boolean is (Ch in '!' .. '~');

   function Parse_Extensions (Text : String) return V.Inventory is
      Count : Natural := 0;
      Index : Natural := Text'First;
      First, Last : Natural;
      Seen : Name_Sets.Set;
      Cursor : Name_Sets.Cursor;
      Inserted : Boolean;

      procedure Next is
      begin
         while Index <= Text'Last and then Text (Index) = ' ' loop
            Index := Index + 1;
         end loop;
         First := Index;
         while Index <= Text'Last and then Text (Index) /= ' ' loop
            Index := Index + 1;
         end loop;
         Last := Index - 1;
      end Next;
   begin
      loop
         Next;
         exit when First > Last;
         if (for some Ch of Text (First .. Last) => not Token_Character (Ch)) then
            return Failed (R.Inconsistent_Response);
         end if;
         Seen.Insert (US.To_Unbounded_String (Text (First .. Last)), Cursor, Inserted);
         if not Inserted then
            return Failed (R.Inconsistent_Response);
         end if;
         Count := Count + 1;
      end loop;
      Index := Text'First;
      return Result : V.Inventory (R.Success, Count) do
         Result.Source := V.Legacy_List;
         for Item of Result.Value loop
            Next;
            Item.Name := US.To_Unbounded_String (Text (First .. Last));
         end loop;
      end return;
   exception
      when Storage_Error => return Failed (R.Resource_Limit);
   end Parse_Extensions;

   function Names_Match (Legacy, Modern : V.Entry_List) return Boolean is
      Names : Name_Sets.Set;
   begin
      if Legacy'Length /= Modern'Length then
         return False;
      end if;
      for Item of Legacy loop
         Names.Insert (Item.Name);
      end loop;
      return (for all Item of Modern => Names.Contains (Item.Name));
   end Names_Match;

   function Valid_Name (Name : C.char_array) return Boolean is
     (Name (Name'First) /= C.nul and then (for some Ch of Name => Ch = C.nul));

   function Valid (Value : CL.Name_Version) return Boolean is (Valid_Name (Value.Name));
   function Valid (Value : CL.Name_Version_KHR) return Boolean is (Valid_Name (Value.Name));
   function To_Name (Value : CL.Name_Version) return String is (C.To_Ada (Value.Name));
   function To_Name (Value : CL.Name_Version_KHR) return String is (C.To_Ada (Value.Name));
   function To_Version (Value : CL.Name_Version) return V.Version_Triple is (V.Decode (Value.Version));
   function To_Version (Value : CL.Name_Version_KHR) return V.Version_Triple is
     (V.Decode (CL.Version_Number (Value.Version)));

   generic
      type Native is private;
      Initial : Native;
      with function Valid (Value : Native) return Boolean;
      with function To_Name (Value : Native) return String;
      with function To_Version (Value : Native) return V.Version_Triple;
   function Read_Versioned
     (Call : not null access function
        (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T) return CL.Int;
      Budget : D.Limits; Kind : Array_Kind; Source : V.Inventory_Source) return V.Inventory;

   function Read_Versioned
     (Call : not null access function
        (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T) return CL.Int;
      Budget : D.Limits; Kind : Array_Kind; Source : V.Inventory_Source) return V.Inventory
   is
      Bad_Entry : exception;
      type Sequence is array (Positive range <>) of Native;
      package Output is new R.Sequences (Native, Sequence);
      function Read is new Queries.Read_Array (Native, Initial, Sequence, Output, Valid);
      Reply : constant Output.Result :=
        Read (Call, Budget.Max_Information_Bytes, Budget.Max_Attempts, Exact_Bytes => True);
      Seen_Names : Name_Sets.Set;
      Seen_Revisions : Revisions.Set;
      Name_Cursor : Name_Sets.Cursor;
      Revision_Cursor : Revisions.Cursor;
      Inserted : Boolean;
   begin
      if Reply.Kind /= R.Success then
         return Failed (Reply.Kind, Reply.Status);
      end if;
      return Result : V.Inventory (R.Success, Reply.Length) do
         Result.Source := Source;
         for I in Reply.Value'Range loop
            declare
               Name : constant String := To_Name (Reply.Value (I));
               Number : constant V.Version_Triple := To_Version (Reply.Value (I));
               Item : V.Entry_Info renames Result.Value (I);
            begin
               Item.Name := US.To_Unbounded_String (Name);
               if Kind = Language_Versions then
                  if Name /= "OpenCL C" or else Number.Major = 0 then
                     raise Bad_Entry;
                  end if;
                  Seen_Revisions.Insert (Number.Major * (V.Minor_Number'Last + 1) + Number.Minor,
                                         Revision_Cursor, Inserted);
               else
                  if (for some Ch of Name => not Token_Character (Ch))
                    or else (Kind = Features and then Number.Major = 0)
                  then
                     raise Bad_Entry;
                  end if;
                  Seen_Names.Insert (Item.Name, Name_Cursor, Inserted);
               end if;
               if not Inserted then
                  raise Bad_Entry;
               end if;
               Item.Version := (if Source = V.KHR_List then (Source => V.KHR_Query, Version => Number)
                                else (Source => V.Core_Query, Version => Number));
            end;
         end loop;
      end return;
   exception
      when Bad_Entry => return Failed (R.Inconsistent_Response);
      when Storage_Error => return Failed (R.Resource_Limit);
   end Read_Versioned;

   --  An untouched record starts with NUL; a partial nonempty name cannot
   --  use an unwritten trailing byte as its terminator.
   function Core_Array is new Read_Versioned
     (CL.Name_Version, (Version => 0, Name => [0 => C.nul, others => C.To_C ('?')]),
      Valid, To_Name, To_Version);
   function KHR_Array is new Read_Versioned
     (CL.Name_Version_KHR, (Version => 0, Name => [0 => C.nul, others => C.To_C ('?')]),
      Valid, To_Name, To_Version);

   package body Discovery_Info is
      Extended_Name : constant String := "cl_khr_extended_versioning";

      function Text (Item : Handle; Name : Selector; Budget : D.Limits) return R.Strings.Result is
         function Call (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                        return CL.Int is (Info (Item, Name, Capacity, Data, Written));
      begin
         if Item = Null_Handle then
            return R.Strings.Failed (R.Invalid_Argument);
         end if;
         return Queries.Read_String (Call'Access, Budget.Max_Information_Bytes, Budget.Max_Attempts);
      end Text;

      function Numeric (Item : Handle; Name : Selector; Budget : D.Limits) return Packed.Output.Result is
         function Call (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                        return CL.Int is (Info (Item, Name, Capacity, Data, Written));
      begin
         if Item = Null_Handle then
            return Packed.Output.Failed (R.Invalid_Argument);
         end if;
         return Packed.Read (Call'Access, Budget.Max_Information_Bytes);
      end Numeric;

      function Version_Text_Report (Item : Handle; Budget : D.Limits) return V.Reports.Result is
         Reply : constant R.Strings.Result := Text (Item, Version_Text, Budget);
      begin
         return (if Reply.Kind = R.Success then Parse_Version (Reply.Value, "OpenCL ")
                 else V.Reports.Failed (Reply.Kind, Reply.Status));
      end Version_Text_Report;

      function Legacy_Extensions (Item : Handle; Budget : D.Limits) return V.Inventory is
         Reply : constant R.Strings.Result := Text (Item, Extension_Text, Budget);
      begin
         return (if Reply.Kind = R.Success then Parse_Extensions (Reply.Value)
                 else Failed (Reply.Kind, Reply.Status));
      end Legacy_Extensions;

      function Advertises_Extended_Versioning (Item : Handle; Budget : D.Limits)
                                               return Boolean_Result.Result is
         Reply : constant V.Inventory := Legacy_Extensions (Item, Budget);
         use type V.Match_Kind;
      begin
         return (if Reply.Kind = R.Success then
                   (Kind => R.Success, Status => <>, Value => V.Find (Reply, Extended_Name) = V.Found)
                 else Boolean_Result.Failed (Reply.Kind, Reply.Status));
      end Advertises_Extended_Versioning;

      function Runtime (Item : Handle; Budget : D.Limits) return V.Reports.Result is
         Legacy : constant V.Reports.Result := Version_Text_Report (Item, Budget);
      begin
         if Legacy.Kind = R.Success then
            if At_Least (Legacy.Value, 3, 0) then
               return Reconcile (Legacy.Value, Numeric (Item, Numeric_Core, Budget), V.Core_Query);
            end if;
            declare
               Advertised : constant Boolean_Result.Result := Advertises_Extended_Versioning (Item, Budget);
            begin
               if Advertised.Kind /= R.Success then
                  return V.Reports.Failed (Advertised.Kind, Advertised.Status);
               elsif Advertised.Value then
                  return Reconcile (Legacy.Value, Numeric (Item, Numeric_KHR, Budget), V.KHR_Query);
               end if;
            end;
         end if;
         return Legacy;
      end Runtime;

      function Read_Inventory
        (Item : Handle; Name : Selector; Budget : D.Limits;
         Kind : Array_Kind; Source : V.Inventory_Source) return V.Inventory is
         function Call (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                        return CL.Int is (Info (Item, Name, Capacity, Data, Written));
      begin
         if Item = Null_Handle then
            return Failed (R.Invalid_Argument);
         end if;
         return (if Source = V.KHR_List then KHR_Array (Call'Access, Budget, Kind, Source)
                 else Core_Array (Call'Access, Budget, Kind, Source));
      end Read_Inventory;

      function Extension_Inventory (Item : Handle; Budget : D.Limits) return V.Inventory is
         Runtime_Text : constant V.Reports.Result := Version_Text_Report (Item, Budget);
         use type V.Match_Kind;
      begin
         if Runtime_Text.Kind /= R.Success then
            return Failed (Runtime_Text.Kind, Runtime_Text.Status);
         end if;
         declare
            Legacy : constant V.Inventory := Legacy_Extensions (Item, Budget);
            Core : constant Boolean := At_Least (Runtime_Text.Value, 3, 0);
         begin
            if Legacy.Kind /= R.Success or else
              (not Core and then V.Find (Legacy, Extended_Name) /= V.Found)
            then
               return Legacy;
            end if;
            declare
               Modern : constant V.Inventory :=
                 (if Core then Read_Inventory (Item, Extensions_Core, Budget, Extensions, V.Core_List)
                  else Read_Inventory (Item, Extensions_KHR, Budget, Extensions, V.KHR_List));
            begin
               return (if Modern.Kind = R.Success and then not Names_Match (Legacy.Value, Modern.Value)
                       then Failed (R.Inconsistent_Response) else Modern);
            end;
         end;
      exception
         when Storage_Error => return Failed (R.Resource_Limit);
      end Extension_Inventory;
   end Discovery_Info;
end OpenCL.Capabilities;