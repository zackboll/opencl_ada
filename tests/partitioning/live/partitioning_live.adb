--  SPDX-License-Identifier: Apache-2.0
--  Partition a real device through the managed API, verify the sub-devices
--  with independent native queries and compute on them.
--
--  A scheme the device does not advertise is reported as NOT_SUPPORTED, never
--  as a pass. --require-equally-and-counts fails unless both of those schemes
--  were exercised. --expect-unsupported requires a device that advertises no
--  scheme (the pinned Oclgrind simulator).

with Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;
with OpenCL.Buffers;
with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Devices.Partitioning;
with OpenCL.Discovery.Borrowing;
with OpenCL.Discovery.Devices;
with OpenCL.Discovery.Platforms;
with OpenCL.Execution;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;

procedure Partitioning_Live is
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package Q renames OpenCL.Command_Queues;
   package D renames OpenCL.Discovery;
   package DD renames D.Devices;
   package S renames OpenCL.Devices.Partitioning;
   package E renames OpenCL.Execution;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package CL renames OpenCL.Raw;
   package R renames OpenCL.Results;
   use type B.Byte_Array, CL.Device_ID, CL.Int, CL.UInt, R.Outcome_Kind, S.Partition_Stage, D.Count,
            D.Device, DD.Device_List, DD.Partition_Property, DD.Affinity_Domain, E.Execution_State;

   type Words is array (Positive range 1 .. 16) of aliased CL.Device_Partition_Property with Convention => C;

   function Native_Parent (Item : CL.Device_ID; Parent : access CL.Device_ID) return CL.Int
     with Import, Convention => C, External_Name => "live_parent";
   function Native_Units (Item : CL.Device_ID; Units : access CL.UInt) return CL.Int
     with Import, Convention => C, External_Name => "live_units";
   function Native_References (Item : CL.Device_ID; Count : access CL.UInt) return CL.Int
     with Import, Convention => C, External_Name => "live_references";
   function Native_Type
     (Item : CL.Device_ID; List : access CL.Device_Partition_Property; Capacity : CL.UInt;
      Length : access CL.UInt) return CL.Int
     with Import, Convention => C, External_Name => "live_type";

   function Native_Context_Devices
     (Context : CL.Context; List : access CL.Device_ID; Capacity : CL.UInt; Length : access CL.UInt)
      return CL.Int with Import, Convention => C, External_Name => "live_context_devices";

   type Native_List is array (Positive range 1 .. 128) of aliased CL.Device_ID with Convention => C;

   N : constant := 256;
   Source : constant String :=
     "__kernel void transform(__global const uchar *in, __global uchar *out, uchar add) {" &
     " size_t i = get_global_id(0); out[i] = (uchar)(in[i] * 3 + add); }";
   Input : constant B.Byte_Array := [for I in 0 .. N - 1 => B.Byte ((I * 37 + 11) mod 256)];

   function Argument (Name : String) return Boolean is
     (for some I in 1 .. Ada.Command_Line.Argument_Count => Ada.Command_Line.Argument (I) = Name);

   Platform : D.Platform;
   Root : D.Device;
   Units : D.Count := 0;
   Exercised_Equally, Exercised_Counts : Boolean := False;

   procedure OK (Result : R.Outcome; Label : String) is
   begin
      if Result.Kind /= R.Success then
         raise Program_Error with Label & ": " & Result.Kind'Image &
           (if Result.Status.Present then Result.Status.Code'Image else "");
      end if;
   end OK;

   procedure Require (Condition : Boolean; Label : String) is
   begin
      if not Condition then
         raise Program_Error with Label;
      end if;
   end Require;

   procedure Native_OK (Code : CL.Int; Label : String) is
   begin
      Require (Code = CL.Success, Label & ": native status" & Code'Image);
   end Native_OK;

   function References (Item : D.Device) return CL.UInt is
      Count : aliased CL.UInt := 0;
   begin
      Native_OK (Native_References (D.Borrowing.Borrow (Item), Count'Access), "native reference count");
      return Count;
   end References;

   function Compute_Units (Item : D.Device) return D.Count is
      Reply : constant DD.Counts.Result := DD.Compute_Units (Item);
      Native : aliased CL.UInt := 0;
   begin
      OK ((Reply.Kind, Reply.Status), "compute units");
      Native_OK (Native_Units (D.Borrowing.Borrow (Item), Native'Access), "native compute units");
      Require (D.Count (Native) = Reply.Value, "compute units disagree with the native query");
      return Reply.Value;
   end Compute_Units;

   --  Parent identity, compute units, type and reference count of one
   --  sub-device, each compared with an independent native query.
   procedure Inspect (Item, Parent : D.Device; Expected_Units : D.Count; Scheme : DD.Partition_Property) is
      Origin : constant DD.Lineages.Result := DD.Parent (Item);
      Listed : constant DD.Partition_Lists.Result := DD.Partition_Type (Item);
      Native : aliased CL.Device_ID := CL.Null_Device;
      List : aliased Words := [others => 0];
      Length : aliased CL.UInt := 0;
   begin
      OK ((Origin.Kind, Origin.Status), "parent");
      Require (not Origin.Value.Is_Root and then Origin.Value.Parent = Parent, "parent identity");
      Native_OK (Native_Parent (D.Borrowing.Borrow (Item), Native'Access), "native parent");
      Require (Native = D.Borrowing.Borrow (Parent), "native parent identity");
      Require (Compute_Units (Item) = Expected_Units, "sub-device compute units");
      OK ((Listed.Kind, Listed.Status), "partition type");
      Require (Listed.Length >= 2 and then Listed.Value (1) = Scheme, "partition type scheme");
      Native_OK (Native_Type (D.Borrowing.Borrow (Item), List (1)'Access, Words'Length, Length'Access),
                 "native partition type");
      Require (Natural (Length) = Listed.Length
                 and then (for all I in 1 .. Listed.Length => DD.Partition_Property (List (I)) = Listed.Value (I)),
               "partition type disagrees with the native query");
      Require (References (Item) = 1, "initial sub-device reference count");
      Require (DD.Reference_Count (Item).Value = D.Count (References (Item)),
               "reference count disagrees with the native query");
   end Inspect;

   --  Build for the devices the program reports, then run a different kernel
   --  on each sub-device queue and compare every output byte with the host
   --  calculation. A sub-device missing from the report must be rejected.
   procedure Compute (Context : C.Context; Devices : DD.Device_List; Label : String) is
      Program : P.Program;
      Result : R.Outcome;
   begin
      P.Create_From_Source (Program, Context, Source, Result); OK (Result, Label & ": create program");
      declare
         Targets : constant DD.Lists.Result := P.Associated_Devices (Program);
         Listed : Boolean;
      begin
         OK ((Targets.Kind, Targets.Status), Label & ": program devices");
         Listed := (for all Device of Devices => (for some Item of Targets.Value => Item = Device));
         if not Listed then
            Require (Targets.Length = 1 and then Targets.Value (1) = Root, Label & ": unexpected program devices");
            Require (P.Build (Program, Devices).Kind = R.Invalid_Argument, Label & ": unlisted device accepted");
            Put_Line ("  OBSERVATION: " & Label & ": program lists the root device, not its sub-devices");
         end if;
         OK (P.Build (Program, Targets.Value), Label & ": build");
      end;
      for Index in Devices'Range loop
         declare
            Queue : Q.Command_Queue;
            Kernel : K.Kernel;
            In_Data, Output : B.Buffer;
            Host : aliased B.Byte_Array := [0 .. N - 1 => 16#A5#];
            Source_Bytes : aliased constant B.Byte_Array := Input;
            Assigned : K.Assignment_Result;
            Launch : E.Execution_Result;
            Add : constant Natural := 7 + Index;
            Selected : Q.Device_Identities.Result;
         begin
            Q.Create (Queue, Context, Devices (Index), (others => <>), Q.Legacy, Result);
            OK (Result, Label & ": queue");
            Selected := Q.Associated_Device (Queue);
            Require (Selected.Kind = R.Success and then Selected.Value = Devices (Index),
                     Label & ": queue device identity");
            K.Create (Kernel, Program, "transform", Result); OK (Result, Label & ": kernel");
            B.Create (In_Data, Context, N, B.Read_Only, Result); OK (Result, Label & ": input buffer");
            B.Create (Output, Context, N, B.Write_Only, Result); OK (Result, Label & ": output buffer");
            B.Write (Queue, In_Data, 0, Source_Bytes, Result); OK (Result, Label & ": write");
            K.Set_Argument (Kernel, 0, In_Data, Assigned); OK (Assigned.Assignment, Label & ": input argument");
            K.Set_Argument (Kernel, 1, Output, Assigned); OK (Assigned.Assignment, Label & ": output argument");
            K.Set_Argument (Kernel, 2, CL.UChar (Add), Assigned);
            OK (Assigned.Assignment, Label & ": scalar argument");
            Launch := E.Run (Queue, Kernel, [N]);
            Require (Launch.State = E.Completed, Label & ": launch " & Launch.State'Image);
            B.Read (Queue, Output, 0, Host, Result); OK (Result, Label & ": read");
            Require (Host = [for I in 0 .. N - 1 => B.Byte ((Natural (Input (I)) * 3 + Add) mod 256)],
                     Label & ": results differ from the CPU calculation");
            K.Close (Kernel, Result); OK (Result, Label & ": kernel close");
            B.Close (In_Data, Result); OK (Result, Label & ": input close");
            B.Close (Output, Result); OK (Result, Label & ": output close");
            Q.Close (Queue, Result); OK (Result, Label & ": queue close");
         end;
      end loop;
      P.Close (Program, Result); OK (Result, Label & ": program close");
   end Compute;

   --  The specification lists the sub-devices of a sub-device context. PoCL 6.0
   --  lists the root device instead. Either answer is recorded as what it is,
   --  after the managed and native queries agree; anything else fails.
   procedure Observe_Context (Context : C.Context; Expected : DD.Device_List; Label : String) is
      Reported : constant DD.Lists.Result := C.Associated_Devices (Context);
      List : aliased Native_List := [others => CL.Null_Device];
      Length : aliased CL.UInt := 0;
   begin
      OK ((Reported.Kind, Reported.Status), Label & ": context devices");
      Native_OK (Native_Context_Devices (C.Borrow (Context), List (1)'Access, Native_List'Length, Length'Access),
                 Label & ": native context devices");
      Require (Natural (Length) = Reported.Length
                 and then (for all I in 1 .. Reported.Length =>
                             List (I) = D.Borrowing.Borrow (Reported.Value (I))),
               Label & ": context devices disagree with the native query");
      if Reported.Value = Expected then
         Put_Line ("  " & Label & ": context lists its sub-devices");
      else
         Require (Reported.Length = 1 and then Reported.Value (1) = Root, Label & ": unexpected context devices");
         Put_Line ("  OBSERVATION: " & Label & ": context lists the root device, not its sub-devices");
      end if;
   end Observe_Context;

   --  A sibling outside the context is rejected whether the runtime reports
   --  the context's sub-device or, like PoCL, its root.
   procedure Reject_Sibling (Member, Sibling : D.Device; Label : String) is
      Context : C.Context;
      Program : P.Program;
      Result : R.Outcome;
   begin
      C.Create (Context, Platform, [Member], Result); OK (Result, Label & ": sibling context");
      P.Create_From_Source (Program, Context, Source, Result); OK (Result, Label & ": sibling program");
      Require (P.Build (Program, [Sibling]).Kind = R.Invalid_Argument, Label & ": unlisted sibling accepted");
      P.Close (Program, Result); OK (Result, Label & ": sibling program close");
      C.Close (Context, Result); OK (Result, Label & ": sibling context close");
   end Reject_Sibling;

   --  Everything that applies to one successfully created partition.
   procedure Exercise
     (Owner : in out S.Sub_Devices; Scheme : DD.Partition_Property; Expected : S.Compute_Unit_Counts;
      Label : String)
   is
      Count : constant Natural := S.Length (Owner);
      Context : C.Context;
      Held_Queue : Q.Command_Queue;
      Keeper : S.Sub_Devices;
      Result : R.Outcome;
   begin
      Require (Count = Expected'Length and then Count >= 2, Label & ": sub-device count");
      declare
         Devices : constant DD.Device_List := S.Borrow_All (Owner);
         First : constant D.Device := Devices (1);
         Before_Context : CL.UInt;
      begin
         for Index in 1 .. Count loop
            Inspect (Devices (Index), Root, Expected (Expected'First + (Index - 1)), Scheme);
            Require ((for all J in 1 .. Index - 1 => Devices (J) /= Devices (Index)), Label & ": distinct");
         end loop;
         Before_Context := References (First);
         C.Create (Context, Platform, Devices, Result); OK (Result, Label & ": context");
         Put_Line ("  " & Label & ": sub-device reference count" & Before_Context'Image & " before and"
                   & References (First)'Image & " after context creation (observation)");
         Observe_Context (Context, Devices, Label);
         Compute (Context, Devices, Label);
         Reject_Sibling (First, Devices (2), Label);

         --  A second reference, independent of the creating owner.
         S.Retain (Keeper, Devices (Count), Result); OK (Result, Label & ": retain");
         Require (S.Borrow (Keeper, 1) = Devices (Count), Label & ": retained identity");

         --  The specification keeps a sub-device while objects such as queues
         --  are attached to it: hold one queue across the release.
         Q.Create (Held_Queue, Context, First, (others => <>), Q.Legacy, Result);
         OK (Result, Label & ": held queue");
      end;
      S.Close (Owner, Result); OK (Result, Label & ": release sub-devices");
      Require (not S.Is_Open (Owner), Label & ": owner empty");
      declare
         Queued : constant Q.Device_Identities.Result := Q.Associated_Device (Held_Queue);
      begin
         OK ((Queued.Kind, Queued.Status), Label & ": queue device after release");
         Require (Compute_Units (Queued.Value) = Expected (Expected'First), Label & ": attached device query");
         Compute (Context, [Queued.Value], Label & " after release");
      end;
      Q.Close (Held_Queue, Result); OK (Result, Label & ": held queue close");
      C.Close (Context, Result); OK (Result, Label & ": context close");

      --  Only the retained reference is left, with no context or queue.
      declare
         Item : constant D.Device := S.Borrow (Keeper, 1);
         Own : C.Context;
      begin
         Require (References (Item) >= 1, Label & ": retained reference");
         Require (Compute_Units (Item) = Expected (Expected'Last), Label & ": retained device query");
         C.Create (Own, Platform, [Item], Result); OK (Result, Label & ": context on retained device");
         Compute (Own, [Item], Label & " retained");
         C.Close (Own, Result); OK (Result, Label & ": retained context close");
      end;
      S.Close (Keeper, Result); OK (Result, Label & ": release retained reference");
      Put_Line ("PASS: " & Label & ":" & Count'Image & " sub-devices verified, computed and released");
   end Exercise;

   procedure Nested is
      Parents, Children : S.Sub_Devices;
      Result : S.Partition_Result;
      Outcome : R.Outcome;
      Half : constant D.Count := Units / 2;
   begin
      if Half < 2 then
         Put_Line ("NOT_SUPPORTED: nested partition needs a sub-device with two compute units");
         return;
      end if;
      S.Partition_Equally (Parents, Root, Half, Result); OK (Result.Outcome, "nested: parents");
      S.Partition_Equally (Children, S.Borrow (Parents, 1), Half / 2, Result);
      if Result.Stage /= S.Created then
         Require (Result.Stage = S.Capability, "nested: " & Result.Stage'Image);
         Put_Line ("NOT_SUPPORTED: the sub-device does not advertise further partitioning");
      else
         Inspect (S.Borrow (Children, 1), S.Borrow (Parents, 1), Half / 2, DD.Equally);
         Put_Line ("PASS: nested partition:" & S.Length (Children)'Image & " children of a sub-device");
         S.Close (Children, Outcome); OK (Outcome, "nested: children release");
      end if;
      S.Close (Parents, Outcome); OK (Outcome, "nested: parents release");
   end Nested;

   procedure Run_Schemes (Schemes : DD.Partition_Lists.Result) is
      function Advertised (Scheme : DD.Partition_Property) return Boolean is
        (for some Item of Schemes.Value => Item = Scheme);
      Result : S.Partition_Result;
   begin
      if Advertised (DD.Equally) then
         declare
            Owner : S.Sub_Devices;
            Each : constant D.Count := Units / 2;
         begin
            S.Partition_Equally (Owner, Root, Each, Result); OK (Result.Outcome, "equally");
            Exercise (Owner, DD.Equally, [1 .. S.Length (Owner) => Each], "equally");
            Exercised_Equally := True;
         end;
      else
         Put_Line ("NOT_SUPPORTED: partition equally is not advertised");
      end if;
      if Advertised (DD.By_Counts) then
         declare
            Owner : S.Sub_Devices;
            Small : constant D.Count := D.Count'Max (Units / 4, 1);
            Counts : constant S.Compute_Unit_Counts := [Units - Small, Small];
         begin
            S.Partition_By_Counts (Owner, Root, Counts, Result); OK (Result.Outcome, "by counts");
            Exercise (Owner, DD.By_Counts, Counts, "by counts");
            Exercised_Counts := True;
         end;
      else
         Put_Line ("NOT_SUPPORTED: partition by counts is not advertised");
      end if;
      declare
         Domains : constant DD.Domains.Result := DD.Partition_Affinity_Domains (Root);
         Owner : S.Sub_Devices;
         Outcome : R.Outcome;
      begin
         OK ((Domains.Kind, Domains.Status), "affinity domains");
         if not Advertised (DD.By_Affinity_Domain) or else Domains.Value = 0 then
            Put_Line ("NOT_SUPPORTED: affinity-domain partitioning is not advertised (domains"
                      & Domains.Value'Image & ")");
         else
            for Domain in 0 .. 5 loop
               declare
                  Bit : constant DD.Affinity_Domain := 2 ** Domain;
               begin
                  if (Domains.Value and Bit) /= 0 then
                     S.Partition_By_Affinity_Domain (Owner, Root, Bit, Result);
                     if Result.Stage /= S.Created then
                        --  The domain may not divide this device further.
                        Put_Line ("NOT_SUPPORTED: affinity domain" & Bit'Image & " stopped at "
                                  & Result.Stage'Image & " " & Result.Outcome.Kind'Image);
                     else
                        for Index in 1 .. S.Length (Owner) loop
                           declare
                              Origin : constant DD.Lineages.Result := DD.Parent (S.Borrow (Owner, Index));
                           begin
                              Require (Origin.Kind = R.Success and then not Origin.Value.Is_Root
                                         and then Origin.Value.Parent = Root, "affinity parent");
                           end;
                        end loop;
                        declare
                           Context : C.Context;
                        begin
                           C.Create (Context, Platform, S.Borrow_All (Owner), Outcome);
                           OK (Outcome, "affinity context");
                           Compute (Context, S.Borrow_All (Owner), "affinity");
                           C.Close (Context, Outcome); OK (Outcome, "affinity context close");
                        end;
                        Put_Line ("PASS: affinity domain" & Bit'Image & ":" & S.Length (Owner)'Image
                                  & " sub-devices computed");
                        S.Close (Owner, Outcome); OK (Outcome, "affinity release");
                     end if;
                  end if;
               end;
            end loop;
         end if;
      end;
      Nested;
   end Run_Schemes;

   Platforms : constant D.Platforms.Lists.Result := D.Platforms.Enumerate;
   Found : Boolean := False;
begin
   OK ((Platforms.Kind, Platforms.Status), "platforms");
   --  The first CPU that advertises a scheme, else the first CPU.
   Search :
   for Candidate of Platforms.Value loop
      declare
         CPUs : constant DD.Lists.Result := DD.Enumerate (Candidate, DD.CPU);
      begin
         if CPUs.Kind = R.Success then
            for Item of CPUs.Value loop
               declare
                  Schemes : constant DD.Partition_Lists.Result := DD.Partition_Properties (Item);
                  Usable : constant Boolean := Schemes.Kind = R.Success and then Schemes.Length > 0;
               begin
                  if Usable or else not Found then
                     Platform := Candidate;
                     Root := Item;
                     Found := True;
                  end if;
                  exit Search when Usable;
               end;
            end loop;
         end if;
      end;
   end loop Search;
   if not Found then
      Put_Line ("NOT_SUPPORTED: no CPU device");
      Require (not Argument ("--require-equally-and-counts"), "a partition-capable CPU is required");
      return;
   end if;
   declare
      Name : constant D.Strings.Result := DD.Name (Root);
      Origin : constant DD.Lineages.Result := DD.Parent (Root);
      Schemes : constant DD.Partition_Lists.Result := DD.Partition_Properties (Root);
      Maximum : constant DD.Counts.Result := DD.Max_Sub_Devices (Root);
      Listed : constant DD.Partition_Lists.Result := DD.Partition_Type (Root);
      Reported : constant DD.Counts.Result := DD.Reference_Count (Root);
   begin
      OK ((Name.Kind, Name.Status), "name");
      OK ((Schemes.Kind, Schemes.Status), "partition properties");
      OK ((Maximum.Kind, Maximum.Status), "maximum sub-devices");
      OK ((Listed.Kind, Listed.Status), "root partition type");
      OK ((Origin.Kind, Origin.Status), "root parent");
      OK ((Reported.Kind, Reported.Status), "root reference count");
      Require (Origin.Value.Is_Root and then Listed.Length = 0 and then Reported.Value = 1, "root device");
      Units := Compute_Units (Root);
      Put_Line ("  Device: " & Name.Value);
      Put_Line ("  Compute units:" & Units'Image & ", maximum sub-devices:" & Maximum.Value'Image
                & ", advertised schemes:" & Schemes.Length'Image);
      if Argument ("--expect-unsupported") then
         Require (Schemes.Length = 0, "the device unexpectedly advertises partitioning");
      end if;
      if Schemes.Length = 0 then
         declare
            Owner : S.Sub_Devices;
            Result : S.Partition_Result;
         begin
            S.Partition_Equally (Owner, Root, 1, Result);
            Require (Result.Stage = S.Capability and then Result.Outcome.Kind = R.Invalid_Argument
                       and then not S.Is_Open (Owner), "unsupported request is rejected");
         end;
         Put_Line ("NOT_SUPPORTED: the device advertises no partition scheme");
      elsif Units < 2 then
         --  PoCL 6.0 advertises schemes here although none can yield two sub-devices.
         Put_Line ("NOT_SUPPORTED: a device with one compute unit cannot yield two sub-devices");
      else
         Run_Schemes (Schemes);
      end if;
   end;
   if Argument ("--require-equally-and-counts") then
      Require (Exercised_Equally and then Exercised_Counts, "both schemes must have been exercised");
   end if;
   Put_Line ("DONE: live partitioning; equally exercised " & Exercised_Equally'Image
             & ", by counts exercised " & Exercised_Counts'Image);
end Partitioning_Live;
