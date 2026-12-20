--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Discovery.Versions;
with OpenCL.Queries;
with OpenCL.Raw;
with OpenCL.Results;
with System;

private package OpenCL.Capabilities is
   package CL renames Raw;
   package V renames Discovery.Versions;
   package D renames Discovery;
   package R renames Results;
   use type R.Outcome_Kind;

   function Failed (Kind : R.Failure_Kind; Status : R.Runtime_Status := (Present => False))
                    return V.Inventory;
   function Unavailable return V.Inventory;

   package Packed is new Queries.Fixed (CL.Version_Number);
   package Boolean_Result is new R.Scalars (Boolean);
   function At_Least (Text : V.Report; Major, Minor : Natural) return Boolean;
   function Same_Revision (Text : V.Report; Number : V.Version_Triple) return Boolean;
   function Parse_Version (Text : String; Prefix : String) return V.Reports.Result;
   function Reconcile (Text : V.Report; Numeric : Packed.Output.Result; Source : V.Version_Source)
                       return V.Reports.Result;

   type Array_Kind is (Extensions, Language_Versions, Features);

   generic
      type Handle is private;
      Null_Handle : Handle;
      type Selector is private;
      with function Info
        (Item : Handle; Param_Name : Selector; Param_Value_Size : CL.Size_T;
         Param_Value : System.Address; Param_Value_Size_Ret : access CL.Size_T) return CL.Int;
      Version_Text, Extension_Text, Numeric_Core, Numeric_KHR,
      Extensions_Core, Extensions_KHR : Selector;
   package Discovery_Info is
      function Text (Item : Handle; Name : Selector; Budget : D.Limits) return R.Strings.Result;
      function Numeric (Item : Handle; Name : Selector; Budget : D.Limits) return Packed.Output.Result;
      function Version_Text_Report (Item : Handle; Budget : D.Limits) return V.Reports.Result;
      function Runtime (Item : Handle; Budget : D.Limits) return V.Reports.Result;
      function Extension_Inventory (Item : Handle; Budget : D.Limits) return V.Inventory;
      function Read_Inventory
        (Item : Handle; Name : Selector; Budget : D.Limits;
         Kind : Array_Kind; Source : V.Inventory_Source) return V.Inventory;
      function Advertises_Extended_Versioning (Item : Handle; Budget : D.Limits)
                                               return Boolean_Result.Result;
   end Discovery_Info;
end OpenCL.Capabilities;