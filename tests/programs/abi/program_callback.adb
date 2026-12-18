--  SPDX-License-Identifier: Apache-2.0

package body Program_Callback is
   use type OpenCL.Raw.Program, System.Address;

   procedure Notify (Item : OpenCL.Raw.Program; Data : System.Address) is
   begin
      Calls := Calls + 1;
      Arguments_OK := Item = Expected and then Data = Token;
   exception
      when others => Arguments_OK := False;
   end Notify;
end Program_Callback;