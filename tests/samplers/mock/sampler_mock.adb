--  SPDX-License-Identifier: Apache-2.0
--  Deterministic sampler ownership and metadata qualification.
with Ada.Text_IO;
with Mix; use Mix;
with OpenCL.Contexts;
with OpenCL.Discovery;
with OpenCL.Results;
with OpenCL.Samplers;

procedure Sampler_Mock is
   package C renames OpenCL.Contexts;
   package D renames OpenCL.Discovery;
   package R renames OpenCL.Results;
   package S renames OpenCL.Samplers;
   use type CL.Context, CL.Int, CL.Sampler, CL.ULong, D.Count, R.Outcome_Kind, S.Addressing, S.Filtering, Unsigned;

   type Natives is array (S.Addressing) of Unsigned;
   Addressing_Values : constant Natives := [16#1130#, 16#1131#, 16#1132#, 16#1133#, 16#1134#];
   Filter_Values : constant array (S.Filtering) of Unsigned := [16#1140#, 16#1141#];

   procedure Combinations (Context : C.Context) is
      Result : R.Outcome;
      N, A, F : Unsigned;
   begin
      for Normalized in Boolean loop
         for Mode in S.Addressing loop
            for Filter in S.Filtering loop
               declare
                  Owner : S.Sampler;
                  Label : constant String := Normalized'Image & " " & Mode'Image & " " & Filter'Image;
               begin
                  S.Create (Owner, Context, Normalized, Mode, Filter, Result);
                  if not Normalized and then Mode in S.Repeat | S.Mirrored_Repeat then
                     Check (Result.Kind = R.Invalid_Argument and then not Result.Status.Present
                            and then not S.Is_Open (Owner), "invalid combination accepted: " & Label);
                     Expect_Ledger ("", "invalid combination reached native creation: " & Label);
                  else
                     Check (Result.Kind = R.Success and then S.Is_Open (Owner), "valid combination: " & Label);
                     Describe (S.Borrow (Owner), N, A, F);
                     Check (N = Boolean'Pos (Normalized), "forwarded normalized flag: " & Label);
                     Check (A = Addressing_Values (Mode), "forwarded addressing mode: " & Label);
                     Check (F = Filter_Values (Filter), "forwarded filter mode: " & Label);
                     Check (Refs (S.Borrow (Owner)) = 1, "exactly one reference");
                     Check (S.Normalized_Coordinates (Owner).Kind = R.Success and then S.Normalized_Coordinates (Owner).Value = Normalized,
                            "normalized query");
                     Check (S.Addressing_Mode (Owner).Kind = R.Success and then S.Addressing_Mode (Owner).Value = Mode,
                            "addressing query");
                     Check (S.Filter_Mode (Owner).Kind = R.Success and then S.Filter_Mode (Owner).Value = Filter,
                            "filter query");
                     Check (S.Reference_Count (Owner).Kind = R.Success and then S.Reference_Count (Owner).Value = 1,
                            "reference count query");
                     Check (S.Associated_Context (Owner).Kind = R.Success and then S.Associated_Context (Owner).Value = C.Borrow (Context),
                            "context query");
                     declare
                        Ignored : constant String := Take;
                     begin
                        null;
                     end;
                  end if;
               end;
               declare
                  Ignored : constant String := Take;
               begin
                  null;
               end;
            end loop;
         end loop;
      end loop;
   end Combinations;

   procedure Failures (Context : C.Context) is
      Failures_List : constant array (1 .. 5) of CL.Int :=
        [CL.Invalid_Operation, CL.Invalid_Value, CL.Invalid_Context, CL.Out_Of_Resources, CL.Out_Of_Host_Memory];
      Owner, Empty : S.Sampler;
      Closed : C.Context;
      Result : R.Outcome;

      procedure Attempt is
      begin
         S.Create (Owner, Context, True, S.Repeat, S.Linear, Result);
      end Attempt;

      procedure Refused (Mode : Unsigned; Code : CL.Int; Present : Boolean; Label : String) is
      begin
         Create_Mode (Mode, Code);
         Attempt;
         Check (Result.Kind = R.Inconsistent_Response and then not S.Is_Open (Owner)
                and then Result.Status.Present = Present, Label);
         Expect_Ledger ("Cs ", Label & " releases nothing");
      end Refused;
   begin
      S.Create (Owner, Closed, True, S.Clamp, S.Nearest, Result);
      Check (Result.Kind = R.Invalid_Argument, "closed context accepted");
      Expect_Ledger ("", "closed context reached native creation");
      for Code of Failures_List loop
         Create_Mode (1, Code);
         Attempt;
         Check (Native (Result, Code) and then not S.Is_Open (Owner), "native creation status preserved");
         Expect_Ledger ("Cs ", "failed creation");
      end loop;
      Refused (2, CL.Success, True, "success with a null sampler");
      Refused (3, CL.Invalid_Value, True, "failure with a sampler");
      Refused (4, CL.Success, False, "unwritten creation status");
      Create_Mode (0);
      Attempt;
      OK (Result, "usable after failures");
      declare
         Before : constant CL.Sampler := S.Borrow (Owner);
      begin
         Attempt;
         Check (Result.Kind = R.Invalid_Argument and then S.Borrow (Owner) = Before, "open owner overwritten");
         Expect_Ledger ("Cs ", "open owner reached native creation");
      end;

      --  Release failure keeps ownership; retry releases once.
      Fail_Release (S.Borrow (Owner), 2);
      for Attempt_Number in 1 .. 2 loop
         S.Close (Owner, Result);
         Check (Native (Result, CL.Out_Of_Host_Memory) and then S.Is_Open (Owner),
                "failed release preserves ownership");
         declare
            Line : constant String := Take;
         begin
            Check (Line'Length > 2 and then Line (Line'First .. Line'First + 1) = "!s", "one refused release");
         end;
      end loop;
      declare
         ID : constant CL.Sampler := S.Borrow (Owner);
      begin
         S.Close (Owner, Result);
         Check (Result.Kind = R.Success and then not S.Is_Open (Owner) and then S.Borrow (Owner) = CL.Null_Sampler,
                "release retry");
         Check (Take'Length > 0, "release recorded");
         S.Close (Owner, Result);
         OK (Result, "idempotent close");
         S.Close (Empty, Result);
         OK (Result, "closing an empty owner");
         Expect_Ledger ("", "empty close made a native call");
         pragma Assert (ID /= CL.Null_Sampler);
      end;
      Check (S.Reference_Count (Owner).Kind = R.Invalid_Argument and then
             S.Associated_Context (Owner).Kind = R.Invalid_Argument and then
             S.Normalized_Coordinates (Owner).Kind = R.Invalid_Argument and then
             S.Addressing_Mode (Owner).Kind = R.Invalid_Argument and then
             S.Filter_Mode (Owner).Kind = R.Invalid_Argument, "empty owner queries");
      Expect_Ledger ("", "empty owner query made a native call");
   end Failures;

   procedure Metadata (Context : C.Context) is
      Owner : S.Sampler;
      Result : R.Outcome;
      Small : constant D.Limits := (Max_Information_Bytes => 3, others => <>);

      type Query is (Count_Q, Context_Q, Normalized_Q, Addressing_Q, Filter_Q);
      Selectors : constant array (Query) of CL.Sampler_Info :=
        [CL.Sampler_Reference_Count, CL.Sampler_Context, CL.Sampler_Normalized_Coords, CL.Sampler_Addressing_Mode,
         CL.Sampler_Filter_Mode];

      function Run (Kind : Query; Budget : D.Limits := D.Default_Limits) return R.Outcome is
      begin
         case Kind is
            when Count_Q =>
               declare
                  V : constant S.Counts.Result := S.Reference_Count (Owner, Budget);
               begin
                  return (V.Kind, V.Status);
               end;
            when Context_Q =>
               declare
                  V : constant S.Context_Identities.Result := S.Associated_Context (Owner, Budget);
               begin
                  return (V.Kind, V.Status);
               end;
            when Normalized_Q =>
               declare
                  V : constant S.Flags.Result := S.Normalized_Coordinates (Owner, Budget);
               begin
                  return (V.Kind, V.Status);
               end;
            when Addressing_Q =>
               declare
                  V : constant S.Addressing_Modes.Result := S.Addressing_Mode (Owner, Budget);
               begin
                  return (V.Kind, V.Status);
               end;
            when Filter_Q =>
               declare
                  V : constant S.Filter_Modes.Result := S.Filter_Mode (Owner, Budget);
               begin
                  return (V.Kind, V.Status);
               end;
         end case;
      end Run;
   begin
      S.Create (Owner, Context, False, S.Clamp_To_Edge, S.Nearest, Result);
      OK (Result, "metadata sampler");
      declare
         Ignored : constant String := Take;
      begin
         null;
      end;
      for Kind in Query loop
         Check (Run (Kind).Kind = R.Success, "baseline query " & Kind'Image);
         Check (Take'Length = 3, "one native query " & Kind'Image);
         Check (Run (Kind, Small).Kind = R.Resource_Limit, "query budget " & Kind'Image);
         Expect_Ledger ("", "over-budget query reached native");
         for Mode in Unsigned range 1 .. 5 loop
            if Mode /= 3 then
               Override (Selectors (Kind), Mode, CL.ULong'(123));
               declare
                  Reply : constant R.Outcome := Run (Kind);
               begin
                  if Mode = 2 then
                     Check (Native (Reply, 123), "query status preserved " & Kind'Image);
                  else
                     Check (Reply.Kind = R.Inconsistent_Response,
                            "wrong width or unwritten value accepted " & Kind'Image & Mode'Image);
                  end if;
               end;
               declare
                  Ignored : constant String := Take;
               begin
                  null;
               end;
            end if;
         end loop;
         Override (0, 0);
      end loop;
      --  Values outside the reviewed sets are never converted.
      for Value in CL.ULong range 2 .. 3 loop
         Override (CL.Sampler_Normalized_Coords, 3, Value);
         Check (Run (Normalized_Q).Kind = R.Inconsistent_Response, "invalid Boolean accepted");
      end loop;
      for Value in CL.ULong range 16#1135# .. 16#1136# loop
         Override (CL.Sampler_Addressing_Mode, 3, Value);
         Check (Run (Addressing_Q).Kind = R.Inconsistent_Response, "unknown addressing mode accepted");
      end loop;
      for Value in CL.ULong range 16#1142# .. 16#1143# loop
         Override (CL.Sampler_Filter_Mode, 3, Value);
         Check (Run (Filter_Q).Kind = R.Inconsistent_Response, "unknown filter mode accepted");
      end loop;
      Override (CL.Sampler_Addressing_Mode, 3, 16#112F#);
      Check (Run (Addressing_Q).Kind = R.Inconsistent_Response, "unknown addressing mode accepted");
      Override (CL.Sampler_Filter_Mode, 3, 16#1130#);
      Check (Run (Filter_Q).Kind = R.Inconsistent_Response, "unknown filter mode accepted");
      Override (CL.Sampler_Context, 3);
      Check (Run (Context_Q).Kind = R.Inconsistent_Response, "null context accepted");
      Override (CL.Sampler_Reference_Count, 3, 0);
      Check (Run (Count_Q).Kind = R.Inconsistent_Response, "zero reference count accepted");
      Override (CL.Sampler_Reference_Count, 3, 16#FFFF_FFFF#);
      Check (S.Reference_Count (Owner).Value = 16#FFFF_FFFF#, "full-width reference count");
      Override (0, 0);
      declare
         Ignored : constant String := Take;
      begin
         null;
      end;
   end Metadata;

   procedure Lifetime is
      Survivor, Peer : S.Sampler;
      Result : R.Outcome;
      Parent : CL.Context;
      Scoped_ID : CL.Sampler;
   begin
      declare
         Context : C.Context;
      begin
         Open (Context);
         Parent := C.Borrow (Context);
         S.Create (Survivor, Context, True, S.Mirrored_Repeat, S.Linear, Result);
         OK (Result, "survivor");
         declare
            Scoped : S.Sampler;
         begin
            S.Create (Scoped, Context, False, S.None, S.Nearest, Result);
            OK (Result, "scoped");
            Scoped_ID := S.Borrow (Scoped);
            declare
               Ignored : constant String := Take;
            begin
               null;
            end;
         end;
         Check (Take'Length > 0, "finalization releases");
         S.Create (Peer, Context, False, S.Clamp, S.Nearest, Result);
         OK (Result, "peer");
         C.Close (Context, Result);
         OK (Result, "context close");
         Check (S.Associated_Context (Survivor).Value = Parent, "native attachment after context closure");
      end;
      Check (S.Associated_Context (Survivor).Value = Parent and then S.Addressing_Mode (Survivor).Value = S.Mirrored_Repeat,
             "native attachment after context finalization");
      Check (Scoped_ID /= S.Borrow (Survivor) and then S.Borrow (Peer) /= S.Borrow (Survivor), "independent owners");
      S.Close (Peer, Result);
      OK (Result, "peer close");
      Check (S.Reference_Count (Survivor).Value = 1, "peer release is independent");
      S.Close (Survivor, Result);
      OK (Result, "survivor close");

      --  A refused release during finalization is contained and attempted once.
      declare
         Context : C.Context;
         Refused : CL.Sampler;
      begin
         Open (Context);
         declare
            Scoped : S.Sampler;
         begin
            S.Create (Scoped, Context, False, S.Clamp, S.Nearest, Result);
            OK (Result, "refusing sampler");
            Refused := S.Borrow (Scoped);
            Fail_Release (Refused, 1);
            declare
               Ignored : constant String := Take;
            begin
               null;
            end;
         end;
         declare
            Line : constant String := Take;
         begin
            Check (Line'Length > 2 and then Line (Line'First) = '!' and then Refs (Refused) = 1,
                   "one best-effort finalization release");
         end;
         Recover (CL.Null_Kernel, CL.Null_Mem, Refused);
      end;
      declare
         Ignored : constant String := Take;
      begin
         null;
      end;
   end Lifetime;
begin
   declare
      Context : C.Context;
   begin
      Open (Context);
      Combinations (Context);
      Failures (Context);
      Metadata (Context);
   end;
   declare
      Ignored : constant String := Take;
   begin
      null;
   end;
   Lifetime;
   Done;
   Ada.Text_IO.Put_Line ("Sampler mock checks passed:" & Passed'Image & "; final native references cleared");
end Sampler_Mock;
