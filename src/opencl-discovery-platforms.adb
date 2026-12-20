--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Capabilities;
with OpenCL.Queries;
with System;

package body OpenCL.Discovery.Platforms is
   package CL renames Raw;
   package R renames Results;
   use type CL.Platform_ID;

   function Wrap (Value : CL.Platform_ID) return Platform is ((ID => Value));

   function Get_List is new Queries.Enumerate
     (CL.Platform_ID, CL.Null_Platform, CL.Platform_Not_Found_KHR, R.No_Platforms,
      Platform, Platform_List, Lists, Wrap);

   function Enumerate (Budget : Limits := Default_Limits) return Lists.Result is
      function Query (Capacity : CL.UInt; Values : access CL.Platform_ID;
                      Total : access CL.UInt) return CL.Int is
        (CL.Get_Platform_IDs (Capacity, Values, Total));
   begin
      return Get_List (Query'Access, Budget.Max_Platforms, Budget.Max_Attempts);
   end Enumerate;

   function Text (Item : Platform; Selector : CL.Platform_Info; Budget : Limits)
                  return Strings.Result
   is
      function Query (Capacity : CL.Size_T; Data : System.Address; Written : access CL.Size_T)
                      return CL.Int is
        (CL.Get_Platform_Info (Item.ID, Selector, Capacity, Data, Written));
   begin
      if Item.ID = CL.Null_Platform then
         return (Kind => R.Invalid_Argument, Length => 0, Status => <>);
      end if;
      return Queries.Read_String (Query'Access, Budget.Max_Information_Bytes, Budget.Max_Attempts);
   end Text;

   function Name (Item : Platform; Budget : Limits := Default_Limits)
                  return Strings.Result is (Text (Item, CL.Platform_Name, Budget));
   function Vendor (Item : Platform; Budget : Limits := Default_Limits)
                    return Strings.Result is (Text (Item, CL.Platform_Vendor, Budget));
   function Version (Item : Platform; Budget : Limits := Default_Limits)
                     return Strings.Result is (Text (Item, CL.Platform_Version, Budget));
   function Profile (Item : Platform; Budget : Limits := Default_Limits)
                     return Strings.Result is (Text (Item, CL.Platform_Profile, Budget));
   function Extensions (Item : Platform; Budget : Limits := Default_Limits)
                        return Strings.Result is (Text (Item, CL.Platform_Extensions, Budget));

   package Structured is new Capabilities.Discovery_Info
     (CL.Platform_ID, CL.Null_Platform, CL.Platform_Info, CL.Get_Platform_Info,
      CL.Platform_Version, CL.Platform_Extensions, CL.Platform_Numeric_Version,
      CL.Platform_Numeric_Version_KHR, CL.Platform_Extensions_With_Version,
      CL.Platform_Extensions_With_Version_KHR);

   function Runtime_Version (Item : Platform; Budget : Limits := Default_Limits)
                             return Versions.Reports.Result is (Structured.Runtime (Item.ID, Budget));

   function Extension_Inventory (Item : Platform; Budget : Limits := Default_Limits)
                                 return Versions.Inventory is (Structured.Extension_Inventory (Item.ID, Budget));
end OpenCL.Discovery.Platforms;