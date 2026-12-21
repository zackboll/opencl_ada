--  SPDX-License-Identifier: Apache-2.0

package body Map_Hooks is
   procedure Raise_Error is
   begin
      raise Program_Error with "fixture exception inside native Finish";
   end Raise_Error;
end Map_Hooks;
