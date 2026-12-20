--  SPDX-License-Identifier: Apache-2.0

with Ada.Text_IO;
with OpenCL.Raw;
with OpenCL.Versions;

procedure Version_Comparison_Cases is
   package V renames OpenCL.Versions;
   use type V.Comparison, V.Requirement_Result, V.Version_Triple;
   Count : Natural := 0;

   procedure Check (Condition : Boolean; Label : String) is
   begin
      if not Condition then
         raise Program_Error with Label;
      end if;
      Count := Count + 1;
   end Check;

   function Reversed (Order : V.Comparison) return V.Comparison is
     (case Order is when V.Less => V.Greater, when V.Greater => V.Less, when others => Order);

   type Decode_Case is record
      Packed : OpenCL.Raw.Version_Number;
      Expected : V.Version_Triple;
   end record;
   Decode_Cases : constant array (Positive range <>) of Decode_Case :=
     [(16#0000_0000#, (0, 0, 0)), (16#FFCF_F5AE#, (1023, 255, 1454)),
      (16#FFFF_FFFF#, (1023, 1023, 4095)), (16#003F_F000#, (0, 1023, 0)),
      (16#FFC0_0FFF#, (1023, 0, 4095))];

   type Triple_Case is record
      Left, Right : V.Version_Triple;
      Expected : V.Complete_Comparison;
   end record;
   Triple_Cases : constant array (Positive range <>) of Triple_Case :=
     [((0, 1023, 4095), (1, 0, 0), V.Less),  --  Major precedence
      ((1, 2, 4095), (1, 3, 0), V.Less),     --  Minor precedence
      ((1, 2, 0), (1, 2, 4095), V.Less),     --  Patch precedence
      ((1023, 1023, 4095), (1023, 1023, 4095), V.Equal),
      ((1023, 0, 4095), (0, 1023, 0), V.Greater),
      ((1023, 1023, 0), (1023, 1023, 4095), V.Less)];

   procedure Check_Triples is
      Labels : constant array (1 .. 6) of String (1 .. 5) := ["major", "minor", "patch", "equal", "mixed", "limit"];
      --  A hand-ordered chain of fully specified triples: all i < j are Less.
      Chain : constant array (Positive range <>) of V.Version_Triple :=
        [(0, 0, 0), (0, 1023, 4095), (1, 0, 0), (1, 0, 4095), (1, 1, 0), (1023, 1023, 4095)];
   begin
      for I in Triple_Cases'Range loop
         declare
            Row : Triple_Case renames Triple_Cases (I);
         begin
            Check (V.Compare (Row.Left, Row.Right) = Row.Expected and then
                     V.Compare (Row.Right, Row.Left) = Reversed (Row.Expected) and then
                     (Row.Left = Row.Right) = (Row.Expected = V.Equal), "triple precedence: " & Labels (I));
         end;
      end loop;
      for I in Chain'First .. Chain'Last - 2 loop
         for J in I + 1 .. Chain'Last - 1 loop
            for K in J + 1 .. Chain'Last loop
               Check (V.Compare (Chain (I), Chain (J)) = V.Less and then
                        V.Compare (Chain (J), Chain (K)) = V.Less and then
                        V.Compare (Chain (I), Chain (K)) = V.Less and then
                        V.Compare (Chain (K), Chain (I)) = V.Greater, "numeric transitivity");
            end loop;
         end loop;
      end loop;
   end Check_Triples;

   Missing : constant V.Report := (Source => V.Unavailable);
   Legacy : constant V.Report := (V.Legacy_Text, 1, 2);
   Zero : constant V.Report := (V.Core_Query, (1, 2, 0));
   type Report_Case is record
      Left, Right : V.Report;
      Expected : V.Comparison;
   end record;
   Reports : constant array (Positive range <>) of Report_Case :=
     [(Legacy, Zero, V.Indeterminate), (Missing, Missing, V.Indeterminate),
      (Zero, (V.KHR_Query, (1, 2, 0)), V.Equal), (Legacy, Legacy, V.Indeterminate),
      (Missing, Legacy, V.Indeterminate), (Missing, Zero, V.Indeterminate),
      (Legacy, (V.Core_Query, (1, 1, 4095)), V.Greater),
      ((V.Legacy_Text, 0, 1023), Legacy, V.Less),
      ((V.Legacy_Text, 1, 1), Legacy, V.Less),
      (Zero, (V.KHR_Query, (1, 2, 4095)), V.Less)];

   type Minimum_Case is record
      Observed : V.Report;
      Minimum : V.Version_Triple;
      Revision, Full : V.Requirement_Result;
   end record;
   Minima : constant array (Positive range <>) of Minimum_Case :=
     [(Legacy, (1, 2, 1), V.Met, V.Indeterminate), (Legacy, (1, 2, 0), V.Met, V.Met),
      (Legacy, (1, 2, 4095), V.Met, V.Indeterminate), (Legacy, (1, 1, 4095), V.Met, V.Met),
      (Legacy, (1, 3, 0), V.Not_Met, V.Not_Met), (Legacy, (2, 0, 0), V.Not_Met, V.Not_Met),
      (Missing, (0, 0, 0), V.Indeterminate, V.Indeterminate),
      (Missing, (1023, 1023, 4095), V.Indeterminate, V.Indeterminate),
      (Zero, (1, 2, 1), V.Met, V.Not_Met), (Zero, (1, 2, 0), V.Met, V.Met),
      ((V.KHR_Query, (1023, 1023, 4095)), (1023, 1023, 4095), V.Met, V.Met)];
begin
   for I in Decode_Cases'Range loop
      Check (V.Decode (Decode_Cases (I).Packed) = Decode_Cases (I).Expected, "decode fields" & I'Image);
   end loop;
   Check_Triples;
   for I in Reports'Range loop
      declare
         Row : Report_Case renames Reports (I);
      begin
         Check (V.Compare (Row.Left, Row.Right) = Row.Expected and then
                  V.Compare (Row.Right, Row.Left) = Reversed (Row.Expected), "report ordering" & I'Image);
      end;
   end loop;
   for I in Minima'Range loop
      declare
         Row : Minimum_Case renames Minima (I);
      begin
         Check (V.Meets_Minimum (Row.Observed, Row.Minimum.Major, Row.Minimum.Minor) = Row.Revision and then
                  V.Meets_Minimum (Row.Observed, Row.Minimum) = Row.Full, "minimum requirement" & I'Image);
      end;
   end loop;
   Ada.Text_IO.Put_Line ("PASS:" & Count'Image & " version comparison and decode cases");
end Version_Comparison_Cases;