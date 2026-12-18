--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Raw;
with System;

package Program_Callback is
   Calls : Natural := 0;
   Arguments_OK : Boolean := False;
   function Expected return OpenCL.Raw.Program with Import, Convention => C, External_Name => "oracle_program";
   function Token return System.Address with Import, Convention => C, External_Name => "oracle_token";
   procedure Notify (Item : OpenCL.Raw.Program; Data : System.Address) with Convention => C;
end Program_Callback;