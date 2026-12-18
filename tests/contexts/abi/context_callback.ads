--  SPDX-License-Identifier: Apache-2.0
with Interfaces.C;
with OpenCL.Raw;
with System;

package Context_Callback is
   Passed : Boolean := False with Atomic;
   procedure Notify
     (Errinfo : access constant Interfaces.C.char; Private_Info : System.Address;
      Cb : OpenCL.Raw.Size_T; User_Data : System.Address) with Convention => C;
end Context_Callback;