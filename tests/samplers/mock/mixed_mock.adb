--  SPDX-License-Identifier: Apache-2.0
--  Image, sampler and buffer argument ownership in one transaction.
with Ada.Text_IO;
with Mix; use Mix;
with OpenCL.Buffers;
with OpenCL.Contexts;
with OpenCL.Discovery;
with OpenCL.Images;
with OpenCL.Kernels;
with OpenCL.Programs;
with OpenCL.Results;
with OpenCL.Samplers;

procedure Mixed_Mock is
   package B renames OpenCL.Buffers;
   package C renames OpenCL.Contexts;
   package I renames OpenCL.Images;
   package K renames OpenCL.Kernels;
   package P renames OpenCL.Programs;
   package R renames OpenCL.Results;
   package S renames OpenCL.Samplers;
   use type CL.Int, CL.Mem, CL.Sampler, OpenCL.Discovery.Byte_Count, OpenCL.Discovery.Count, K.Binding_Kind, R.Outcome_Kind, Unsigned;

   --  The earlier literals keep their positions; the new ones follow them.
   pragma Compile_Time_Error
     (K.Binding_Kind'Pos (K.Unset) /= 0 or else K.Binding_Kind'Pos (K.Scalar) /= 1
      or else K.Binding_Kind'Pos (K.Buffer) /= 2 or else K.Binding_Kind'Pos (K.Local_Memory) /= 3
      or else K.Binding_Kind'Pos (K.Uncertain) /= 4 or else K.Binding_Kind'Pos (K.Image) /= 5
      or else K.Binding_Kind'Pos (K.Sampler) /= 6, "binding kind positions changed");

   function Number (M : CL.Mem) return Unsigned with Import, Convention => C, External_Name => "mix_number";
   function Number (M : CL.Sampler) return Unsigned with Import, Convention => C, External_Name => "mix_number";

   type Kind is (A_Buffer, An_Image, A_Sampler, A_Scalar, A_Local);
   subtype Object_Kind is Kind range A_Buffer .. A_Sampler;
   type Which is range 1 .. 2;

   type Buffers is array (Which) of B.Buffer;
   type Images is array (Which) of I.Image;
   type Samplers is array (Which) of S.Sampler;

   type Set is record
      Buffer  : Buffers;
      Image   : Images;
      Sampler : Samplers;
   end record;

   procedure Make (Item : in out Set; Context : C.Context) is
      Result : R.Outcome;
   begin
      for N in Which loop
         B.Create (Item.Buffer (N), Context, 64, B.Read_Write, Result);
         OK (Result, "buffer");
         I.Create_2D (Item.Image (N), Context, I.To_Format (I.RGBA_Unsigned_Int8), 4, 4, I.Read_Write, Result);
         OK (Result, "image");
         S.Create (Item.Sampler (N), Context, False, S.Clamp, S.Nearest, Result);
         OK (Result, "sampler");
      end loop;
   end Make;

   function Digit (N : Unsigned) return String is
      Text : constant String := Unsigned'Image (N);
   begin
      return Text (Text'First + 1 .. Text'Last);
   end Digit;

   function Token (Item : Set; Of_Kind : Kind; N : Which) return String is
     (case Of_Kind is
         when A_Buffer  => "b" & Digit (Number (B.Borrow (Item.Buffer (N)))),
         when An_Image  => "i" & Digit (Number (I.Borrow (Item.Image (N)))),
         when A_Sampler => "s" & Digit (Number (S.Borrow (Item.Sampler (N)))),
         when A_Scalar  => "v",
         when A_Local   => "L");

   function References (Item : Set; Of_Kind : Object_Kind; N : Which) return Unsigned is
     (case Of_Kind is
         when A_Buffer  => Refs (B.Borrow (Item.Buffer (N))),
         when An_Image  => Refs (I.Borrow (Item.Image (N))),
         when A_Sampler => Refs (S.Borrow (Item.Sampler (N))));

   procedure Refuse_Release (Item : Set; Of_Kind : Object_Kind; N : Which; Times : Unsigned) is
   begin
      case Of_Kind is
         when A_Buffer  => Fail_Release (B.Borrow (Item.Buffer (N)), Times);
         when An_Image  => Fail_Release (I.Borrow (Item.Image (N)), Times);
         when A_Sampler => Fail_Release (S.Borrow (Item.Sampler (N)), Times);
      end case;
   end Refuse_Release;

   procedure Refuse_Retain (Item : Set; Of_Kind : Object_Kind; N : Which) is
   begin
      case Of_Kind is
         when A_Buffer  => Fail_Retain (B.Borrow (Item.Buffer (N)));
         when An_Image  => Fail_Retain (I.Borrow (Item.Image (N)));
         when A_Sampler => Fail_Retain (S.Borrow (Item.Sampler (N)));
      end case;
   end Refuse_Retain;

   procedure Assign
     (Owner : in out K.Kernel; Index : CL.UInt; Item : Set; Of_Kind : Kind; N : Which;
      Reply : out K.Assignment_Result; Limits : K.Argument_Limits := K.Default_Argument_Limits) is
   begin
      case Of_Kind is
         when A_Buffer  => K.Set_Argument (Owner, Index, Item.Buffer (N), Reply, Limits);
         when An_Image  => K.Set_Argument (Owner, Index, Item.Image (N), Reply, Limits);
         when A_Sampler => K.Set_Argument (Owner, Index, Item.Sampler (N), Reply, Limits);
         when A_Scalar  => K.Set_Argument (Owner, Index, CL.Int'(7), Reply, Limits);
         when A_Local   => K.Set_Local_Argument (Owner, Index, 16, Reply, Limits);
      end case;
   end Assign;

   --  The sampler setter's context compatibility query, visible in the ledger.
   function Query (Of_Kind : Kind) return String is (if Of_Kind = A_Sampler then "qc " else "");

   function State_Of (Of_Kind : Kind) return K.Binding_Kind is
     (case Of_Kind is
         when A_Buffer => K.Buffer, when An_Image => K.Image, when A_Sampler => K.Sampler,
         when A_Scalar => K.Scalar, when A_Local => K.Local_Memory);

   function Kind_At (Owner : K.Kernel; Index : CL.UInt := 0) return K.Binding_Kind is
     (K.Argument_State (Owner, Index).Value.Kind);

   procedure Open_Kernel (Owner : in out K.Kernel; Program : P.Program; Slots : CL.UInt := 1) is
      Result : R.Outcome;
   begin
      K.Create (Owner, Program, "mixed", Result);
      OK (Result, "kernel creation");
      Count (K.Borrow (Owner), Slots);
   end Open_Kernel;

   procedure Close_Kernel (Owner : in out K.Kernel) is
      Result : R.Outcome;
   begin
      K.Close (Owner, Result);
      OK (Result, "kernel close");
   end Close_Kernel;

   procedure Flush_Ledger is
      Ignored : constant String := Take;
   begin
      null;
   end Flush_Ledger;

   --  Every ordered pair of binding kinds, to the same identity and another.
   procedure Replacements (Program : P.Program; Item : Set) is
   begin
      for From in Kind loop
         for To in Kind loop
            for N in Which loop
               declare
                  Owner : K.Kernel;
                  Reply : K.Assignment_Result;
                  Label : constant String := From'Image & " -> " & To'Image & N'Image;
                  Old : constant String := Token (Item, From, 1);
                  Fresh : constant String := Token (Item, To, N);
               begin
                  Open_Kernel (Owner, Program);
                  Flush_Ledger;
                  Assign (Owner, 0, Item, From, 1, Reply);
                  OK (Reply.Assignment, Label & " first");
                  Expect_Ledger
                    (Query (From) & (if From in Object_Kind then "+" & Old & " " else "") & "=0:" & Old & " ",
                     Label & " first");
                  Assign (Owner, 0, Item, To, N, Reply);
                  Check (Native (Reply.Assignment, CL.Success) and then Reply.Cleanup.Kind = R.Success, Label);
                  --  Retain, assign, and only then release what was replaced.
                  Expect_Ledger
                    (Query (To) & (if To in Object_Kind then "+" & Fresh & " " else "") & "=0:" & Fresh & " " &
                     (if From in Object_Kind then "-" & Old & " " else ""), Label);
                  Check (Kind_At (Owner) = State_Of (To), Label & " state");
                  if From in Object_Kind then
                     Check (References (Item, From, 1) = (if From = To and then N = 1 then 2 else 1),
                            Label & " superseded count");
                  end if;
                  if To in Object_Kind then
                     Check (References (Item, To, N) = 2, Label & " bound count");
                  end if;
                  Check (K.Arguments_Ready (Owner).Value, Label & " ready");
                  Close_Kernel (Owner);
                  Expect_Ledger ("-k " & (if To in Object_Kind then "-" & Fresh & " " else ""), Label & " close");
               end;
            end loop;
         end loop;
      end loop;
   end Replacements;

   --  Candidate retain failure, assignment failure, rollback failure and
   --  superseded-release failure, for every pair of object families.
   procedure Failures (Program : P.Program; Item : Set) is
   begin
      for From in Object_Kind loop
         for To in Object_Kind loop
            declare
               Owner : K.Kernel;
               Reply : K.Assignment_Result;
               Outcome : R.Outcome;
               ID : CL.Kernel;
               Label : constant String := From'Image & " / " & To'Image & ": ";
               Old : constant String := Token (Item, From, 1);
               Fresh : constant String := Token (Item, To, 2);

               procedure Unchanged (Step : String) is
               begin
                  Check (Kind_At (Owner) = State_Of (From) and then References (Item, From, 1) = 2
                         and then References (Item, To, 2) = 1 and then not K.Has_Pending_Cleanup (Owner),
                         Label & Step);
               end Unchanged;
            begin
               Open_Kernel (Owner, Program);
               ID := K.Borrow (Owner);
               Assign (Owner, 0, Item, From, 1, Reply);
               OK (Reply.Assignment, Label & "initial");
               Flush_Ledger;

               Refuse_Retain (Item, To, 2);
               Assign (Owner, 0, Item, To, 2, Reply);
               Check (Native (Reply.Assignment, CL.Out_Of_Resources), Label & "retain status");
               Expect_Ledger (Query (To) & "~" & Fresh & " ", Label & "retain failure is inert");
               Unchanged ("retain failure changed a binding");

               Set_Code (ID, CL.Invalid_Arg_Value);
               Assign (Owner, 0, Item, To, 2, Reply);
               Check (Native (Reply.Assignment, CL.Invalid_Arg_Value) and then Reply.Cleanup.Kind = R.Success,
                      Label & "assignment status");
               Expect_Ledger
                 (Query (To) & "+" & Fresh & " =0:" & Fresh & "(-50) -" & Fresh & " ", Label & "candidate rollback");
               Unchanged ("failed assignment changed a binding");

               --  Failed rollback: the candidate is owed, in its own family.
               Refuse_Release (Item, To, 2, 2);
               Set_Code (ID, CL.Invalid_Arg_Size);
               Assign (Owner, 0, Item, To, 2, Reply);
               Check (Native (Reply.Assignment, CL.Invalid_Arg_Size)
                      and then Native (Reply.Cleanup, CL.Out_Of_Host_Memory)
                      and then K.Has_Pending_Cleanup (Owner) and then Kind_At (Owner) = State_Of (From)
                      and then References (Item, To, 2) = 2, Label & "failed rollback kept");
               Expect_Ledger
                 (Query (To) & "+" & Fresh & " =0:" & Fresh & "(-51) !" & Fresh & " ", Label & "failed candidate rollback");
               Assign (Owner, 0, Item, A_Scalar, 1, Reply);
               Check (Reply.Assignment.Kind = R.Resource_Limit, Label & "setter rejected while cleanup pends");
               Expect_Ledger ("", Label & "setter reached native while cleanup pends");
               K.Retry_Cleanup (Owner, Outcome);
               Check (Native (Outcome, CL.Out_Of_Host_Memory) and then K.Has_Pending_Cleanup (Owner),
                      Label & "refused retry kept");
               Expect_Ledger ("!" & Fresh & " ", Label & "cleanup retry family");
               K.Retry_Cleanup (Owner, Outcome);
               OK (Outcome, Label & "retry");
               Expect_Ledger ("-" & Fresh & " ", Label & "cleanup retry family");
               Unchanged ("retry changed a binding");

               --  Uncertain: the old reference stays, the candidate is released.
               Set_Code (ID, CL.Out_Of_Resources, Unset => 1);
               Assign (Owner, 0, Item, To, 2, Reply);
               Check (Native (Reply.Assignment, CL.Out_Of_Resources) and then Kind_At (Owner) = K.Uncertain
                      and then not K.Arguments_Ready (Owner).Value and then References (Item, From, 1) = 2
                      and then References (Item, To, 2) = 1, Label & "uncertain assignment");
               Expect_Ledger
                 (Query (To) & "+" & Fresh & " =0:" & Fresh & "(-5) -" & Fresh & " ", Label & "uncertain rollback");
               Check (K.Bound_Samplers (Owner)'Length = (if From = A_Sampler then 1 else 0),
                      Label & "uncertain slot keeps its sampler");

               --  Failed superseded release: committed, old reference owed.
               Refuse_Release (Item, From, 1, 1);
               Assign (Owner, 0, Item, To, 2, Reply);
               Check (Native (Reply.Assignment, CL.Success) and then Native (Reply.Cleanup, CL.Out_Of_Host_Memory)
                      and then K.Has_Pending_Cleanup (Owner) and then Kind_At (Owner) = State_Of (To)
                      and then K.Arguments_Ready (Owner).Value, Label & "committed with cleanup debt");
               Expect_Ledger (Query (To) & "+" & Fresh & " =0:" & Fresh & " !" & Old & " ", Label & "superseded release");
               K.Retry_Cleanup (Owner, Outcome);
               OK (Outcome, Label & "superseded retry");
               Expect_Ledger ("-" & Old & " ", Label & "cleanup retry family");
               Close_Kernel (Owner);
               Expect_Ledger ("-k -" & Fresh & " ", Label & "close");
               Check (References (Item, From, 1) = 1 and then References (Item, To, 2) = 1, Label & "final counts");
            end;
         end loop;
      end loop;
   end Failures;

   procedure Sharing_And_Lifetimes (Program : P.Program; Context : C.Context) is
      First, Second : K.Kernel;
      Reply : K.Assignment_Result;
      Outcome : R.Outcome;
      Buffer_ID, Image_ID : CL.Mem;
      Sampler_ID : CL.Sampler;
      ID : CL.Kernel;
   begin
      Open_Kernel (First, Program, 4);
      Open_Kernel (Second, Program, 4);
      ID := K.Borrow (First);
      declare
         Scoped : Set;
      begin
         Make (Scoped, Context);
         Buffer_ID := B.Borrow (Scoped.Buffer (1));
         Image_ID := I.Borrow (Scoped.Image (1));
         Sampler_ID := S.Borrow (Scoped.Sampler (1));
         --  One identity in several slots and several kernels.
         for Slot in CL.UInt range 0 .. 1 loop
            Assign (First, Slot, Scoped, An_Image, 1, Reply);
            OK (Reply.Assignment, "shared image");
         end loop;
         Assign (First, 2, Scoped, A_Sampler, 1, Reply);
         Assign (First, 3, Scoped, A_Buffer, 1, Reply);
         Assign (Second, 0, Scoped, An_Image, 1, Reply);
         for Slot in CL.UInt range 1 .. 2 loop
            Assign (Second, Slot, Scoped, A_Sampler, 1, Reply);
         end loop;
         Check (Refs (Image_ID) = 4 and then Refs (Sampler_ID) = 4 and then Refs (Buffer_ID) = 2,
                "one independent reference per slot");
         --  Explicit closure of one owner; the rest finalize here.
         I.Close (Scoped.Image (1), Outcome);
         OK (Outcome, "close original image");
         S.Close (Scoped.Sampler (1), Outcome);
         OK (Outcome, "close original sampler");
         Reply := (others => <>);
         Assign (First, 0, Scoped, An_Image, 1, Reply);
         Check (Reply.Assignment.Kind = R.Invalid_Argument, "closed image owner accepted");
         Assign (First, 0, Scoped, A_Sampler, 1, Reply);
         Check (Reply.Assignment.Kind = R.Invalid_Argument, "closed sampler owner accepted");
      end;
      Check (Refs (Image_ID) = 3 and then Refs (Sampler_ID) = 3 and then Refs (Buffer_ID) = 1,
             "bindings outlive closed and finalized owners");
      Check (K.Number_Of_Assigned_Arguments (First).Value = 4 and then K.Arguments_Ready (First).Value
             and then K.Arguments_Ready (Second).Value = False, "readiness of mixed bindings");
      Check (K.Bound_Samplers (First)'Length = 1 and then K.Bound_Samplers (Second)'Length = 2
             and then (for all Item of K.Bound_Samplers (Second) => Item = Sampler_ID), "bound sampler identities");
      Check (K.Bound_Local_Memory_Bytes (First).Value = 0, "objects charge no local memory");
      Flush_Ledger;

      --  A refused kernel release must not release any resource family.
      Fail_Kernel (ID);
      K.Close (First, Outcome);
      Check (Native (Outcome, CL.Out_Of_Resources) and then K.Is_Open (First) and then Refs (Image_ID) = 3
             and then Refs (Sampler_ID) = 3 and then Refs (Buffer_ID) = 1, "failed kernel close keeps references");
      Expect_Ledger ("-k ", "active references released after failed kernel close");

      --  Closed kernel: every obligation is kept in its own family.
      Fail_Release (Image_ID, 2);
      Fail_Release (Sampler_ID, 1);
      Fail_Release (Buffer_ID, 1);
      K.Close (First, Outcome);
      Check (Outcome.Kind = R.Runtime_Failure and then not K.Is_Open (First) and then K.Has_Pending_Cleanup (First)
             and then Refs (Image_ID) = 3 and then Refs (Sampler_ID) = 3 and then Refs (Buffer_ID) = 1,
             "closed kernel keeps refused releases");
      Flush_Ledger;
      K.Retry_Cleanup (First, Outcome);
      OK (Outcome, "closed cleanup retry");
      Check (not K.Has_Pending_Cleanup (First) and then Refs (Image_ID) = 1 and then Refs (Sampler_ID) = 2
             and then Refs (Buffer_ID) = 0, "mixed-family cleanup retry");
      Flush_Ledger;
      Close_Kernel (Second);
      Check (Refs (Image_ID) = 0 and then Refs (Sampler_ID) = 0, "last shared references");
      Flush_Ledger;
   end Sharing_And_Lifetimes;

   type Pending is (Candidate, Superseded, Persistent);

   --  Kernel finalization with mixed families and one independent debt.
   procedure Finalize_Mixed (Program : P.Program; Context : C.Context; Family : Object_Kind; Scenario : Pending) is
      Label : constant String := "finalization " & Family'Image & " " & Scenario'Image & ": ";
      Item : Set;
      ID : CL.Kernel;
      Reply : K.Assignment_Result;
      Image_ID : CL.Mem;
      Sampler_ID : CL.Sampler;
      Buffer_ID : CL.Mem;
   begin
      Make (Item, Context);
      Buffer_ID := B.Borrow (Item.Buffer (1));
      Image_ID := I.Borrow (Item.Image (1));
      Sampler_ID := S.Borrow (Item.Sampler (1));
      Flush_Ledger;
      declare
         Owner : K.Kernel;
         Code : constant CL.Int := (if Scenario = Superseded then CL.Success else CL.Invalid_Arg_Value);
         --  Owed: the replaced object in slot 0, or the rejected candidate.
         Owed : constant Which := (if Scenario = Superseded then 1 else 2);
      begin
         Open_Kernel (Owner, Program, 3);
         ID := K.Borrow (Owner);
         Assign (Owner, 0, Item, Family, 1, Reply);
         Assign (Owner, 1, Item, An_Image, 1, Reply);
         Assign (Owner, 2, Item, A_Sampler, 1, Reply);
         Refuse_Release (Item, Family, Owed, (if Scenario = Persistent then Unsigned'Last else 1));
         Set_Code (ID, Code);
         Assign (Owner, 0, Item, Family, 2, Reply);
         Check (Native (Reply.Cleanup, CL.Out_Of_Host_Memory) and then K.Has_Pending_Cleanup (Owner),
                Label & "pending reference");
         Flush_Ledger;
         Fail_Kernel (ID);
      end;
      declare
         Line : constant String := Take;
         Owed : constant String := Token (Item, Family, (if Scenario = Superseded then 1 else 2));
      begin
         Check (Line = "-k " & (if Scenario = Persistent then "!" else "-") & Owed & " ",
                Label & "exactly one pending release and no active releases: " & Line);
      end;
      Check (Kernel_Refs (ID) = 1, Label & "one failed kernel release");
      --  Only the fixture takes over the deliberately unreleased references.
      Recover (ID, CL.Null_Mem, CL.Null_Sampler);
      Recover (CL.Null_Kernel, Image_ID, Sampler_ID);
      declare
         Bound : constant Which := (if Scenario = Superseded then 2 else 1);
      begin
         case Family is
            when A_Buffer => Recover (CL.Null_Kernel, B.Borrow (Item.Buffer (Bound)), CL.Null_Sampler);
            when An_Image => Recover (CL.Null_Kernel, I.Borrow (Item.Image (Bound)), CL.Null_Sampler);
            when A_Sampler => Recover (CL.Null_Kernel, CL.Null_Mem, S.Borrow (Item.Sampler (Bound)));
         end case;
         if Scenario = Persistent then
            case Family is
               when A_Buffer => Recover (CL.Null_Kernel, B.Borrow (Item.Buffer (2)), CL.Null_Sampler);
               when An_Image => Recover (CL.Null_Kernel, I.Borrow (Item.Image (2)), CL.Null_Sampler);
               when A_Sampler => Recover (CL.Null_Kernel, CL.Null_Mem, S.Borrow (Item.Sampler (2)));
            end case;
            Refuse_Release (Item, Family, 2, 0);
         end if;
      end;
      pragma Assert (Buffer_ID /= CL.Null_Mem);
      Flush_Ledger;
   end Finalize_Mixed;

   procedure Rejections (Program : P.Program; Context, Foreign : C.Context; Item : Set) is
      Owner, Closed : K.Kernel;
      Other : Set;
      Reply : K.Assignment_Result;
      Limits : constant K.Argument_Limits := (Max_Entries => 0, others => <>);
   begin
      Open_Kernel (Owner, Program);
      Make (Other, Foreign);
      Flush_Ledger;
      for Of_Kind in An_Image .. A_Sampler loop
         Assign (Closed, 0, Item, Of_Kind, 1, Reply);
         Check (Reply.Assignment.Kind = R.Invalid_Argument, "closed kernel accepted");
         Assign (Owner, 1, Item, Of_Kind, 1, Reply);
         Check (Reply.Assignment.Kind = R.Invalid_Argument, "index accepted");
         Assign (Owner, 0, Other, Of_Kind, 1, Reply);
         Check (Reply.Assignment.Kind = R.Invalid_Argument, "foreign context accepted");
         Assign (Owner, 0, Item, Of_Kind, 1, Reply, Limits);
         Check (Reply.Assignment.Kind = R.Resource_Limit, "entry limit ignored");
         --  Only the two context queries: no retain, assignment or release.
         Expect_Ledger (Query (Of_Kind) & Query (Of_Kind),
                        "local rejection made a native reference change " & Of_Kind'Image);
      end loop;
      Check (Kind_At (Owner) = K.Unset and then C.Is_Open (Context), "rejections leave the slot unset");
   end Rejections;

   --  Two tasks, distinct kernels and objects, inside the same native call.
   procedure Concurrent (Program : P.Program; Context : C.Context) is
      Owners : array (Which) of K.Kernel;
      Sets : array (Which) of Set;
      Passes : array (Which) of Boolean := [others => False];
      Before : constant Unsigned := Generations;
   begin
      for N in Which loop
         Open_Kernel (Owners (N), Program, 2);
         Make (Sets (N), Context);
      end loop;
      Flush_Ledger;
      Rendezvous;
      declare
         task type Worker (N : Which);
         task body Worker is
            Reply : K.Assignment_Result;
            Image_1 : constant String := Token (Sets (N), An_Image, 1);
            Image_2 : constant String := Token (Sets (N), An_Image, 2);
            Sampler_1 : constant String := Token (Sets (N), A_Sampler, 1);
            Sampler_2 : constant String := Token (Sets (N), A_Sampler, 2);
            Good : Boolean := True;
         begin
            for Round in Which loop
               Assign (Owners (N), 0, Sets (N), An_Image, Round, Reply);
               Good := Good and Reply.Assignment.Kind = R.Success;
               Assign (Owners (N), 1, Sets (N), A_Sampler, Round, Reply);
               Good := Good and Reply.Assignment.Kind = R.Success;
            end loop;
            --  This task's own native ledger, independent of its peer's.
            Good := Good and Take =
              "+" & Image_1 & " =0:" & Image_1 & " qc +" & Sampler_1 & " =1:" & Sampler_1 & " +" &
              Image_2 & " =0:" & Image_2 & " -" & Image_1 & " qc +" & Sampler_2 & " =1:" & Sampler_2 & " -" &
              Sampler_1 & " ";
            Passes (N) := Good;
         end Worker;
         One : Worker (1);
         Two : Worker (2);
      begin
         null;
      end;
      Check (Passes (1) and Passes (2), "independent concurrent ledgers");
      Check (Generations = Before + 4, "concurrent assignments did not overlap");
      for N in Which loop
         Check (References (Sets (N), An_Image, 2) = 2 and then References (Sets (N), A_Sampler, 2) = 2
                and then References (Sets (N), An_Image, 1) = 1 and then References (Sets (N), A_Sampler, 1) = 1,
                "concurrent final counts");
         Close_Kernel (Owners (N));
      end loop;
      Flush_Ledger;
   end Concurrent;
begin
   declare
      Context, Foreign : C.Context;
      Program : P.Program;
      Item : Set;
   begin
      Open (Context);
      Open (Foreign);
      Open (Program, Context);
      Make (Item, Context);
      Replacements (Program, Item);
      Failures (Program, Item);
      Rejections (Program, Context, Foreign, Item);
      Sharing_And_Lifetimes (Program, Context);
      for Family in Object_Kind loop
         for Scenario in Pending loop
            Finalize_Mixed (Program, Context, Family, Scenario);
         end loop;
      end loop;
      Concurrent (Program, Context);
      Flush_Ledger;
   end;
   Done;
   Ada.Text_IO.Put_Line ("Mixed argument mock checks passed:" & Passed'Image & "; final native references cleared");
end Mixed_Mock;
