--  SPDX-License-Identifier: Apache-2.0

package body Context_Callback is
   use type Interfaces.C.int, Interfaces.C.char;
   function Matches
     (Text : access constant Interfaces.C.char; Info : System.Address;
      Size : OpenCL.Raw.Size_T; User : System.Address) return Interfaces.C.int
     with Import, Convention => C, External_Name => "ctx_abi_callback_args";

   procedure Notify
     (Errinfo : access constant Interfaces.C.char; Private_Info : System.Address;
      Cb : OpenCL.Raw.Size_T; User_Data : System.Address) is
      Contained : exception;
   begin
      if Matches (Errinfo, Private_Info, Cb, User_Data) = 1 and then Errinfo.all = Interfaces.C.To_C ('O') then
         raise Contained;
      end if;
   exception
      when Contained => Passed := True;
      when others    => Passed := False;
   end Notify;
end Context_Callback;