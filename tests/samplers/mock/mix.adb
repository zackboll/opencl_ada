--  SPDX-License-Identifier: Apache-2.0
with Ada.Text_IO;
with OpenCL.Discovery.Platforms;

package body Mix is
   package R renames OpenCL.Results;
   use type CL.Int, R.Outcome_Kind;

   procedure Check (Valid : Boolean; Label : String) is
   begin
      if not Valid then
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "FAIL: " & Label);
         raise Program_Error with Label;
      end if;
      Passed := Passed + 1;
   end Check;

   procedure OK (Result : R.Outcome; Label : String) is
   begin
      Check (Result.Kind = R.Success, Label);
   end OK;

   function Native (Result : R.Outcome; Code : CL.Int) return Boolean is
     (Result.Kind = (if Code = CL.Success then R.Success else R.Runtime_Failure) and then
      Result.Status.Present and then Result.Status.Code = Code);

   function Take return String is
      Buffer : Interfaces.C.char_array (0 .. 4095);
   begin
      Native_Take (Buffer, Buffer'Length);
      return Interfaces.C.To_Ada (Buffer);
   end Take;

   procedure Expect_Ledger (Expected, Label : String) is
      Actual : constant String := Take;
   begin
      Check (Actual = Expected, Label & ": ledger expected [" & Expected & "] got [" & Actual & "]");
   end Expect_Ledger;

   procedure Open (Context : in out OpenCL.Contexts.Context) is
      Result : R.Outcome;
   begin
      OpenCL.Contexts.Create
        (Context, OpenCL.Discovery.Platforms.Enumerate.Value (1), [Device], Result);
      OK (Result, "context creation");
   end Open;

   procedure Open (Program : in out OpenCL.Programs.Program; Context : OpenCL.Contexts.Context) is
      Result : R.Outcome;
   begin
      OpenCL.Programs.Create_From_Source (Program, Context, "fixture", Result);
      OK (Result, "program creation");
   end Open;
end Mix;
