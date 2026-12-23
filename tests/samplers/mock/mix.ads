--  SPDX-License-Identifier: Apache-2.0
with Interfaces.C;
with OpenCL.Contexts;
with OpenCL.Discovery;
with OpenCL.Discovery.Borrowing;
with OpenCL.Programs;
with OpenCL.Raw;
with OpenCL.Results;

package Mix is
   --  Controls of the strict native model (mix_fixture.c) and shared setup.
   package CL renames OpenCL.Raw;
   subtype Unsigned is Interfaces.C.unsigned;

   procedure Native_Take (Into : out Interfaces.C.char_array; Capacity : Unsigned)
     with Import, Convention => C, External_Name => "mix_take";
   function Device_ID return CL.Device_ID with Import, Convention => C, External_Name => "mix_device";
   function Refs (M : CL.Mem) return Unsigned with Import, Convention => C, External_Name => "mix_refs";
   function Refs (S : CL.Sampler) return Unsigned with Import, Convention => C, External_Name => "smp_refs";
   procedure Fail_Release (M : CL.Mem; Times : Unsigned)
     with Import, Convention => C, External_Name => "mix_fail_release";
   procedure Fail_Release (S : CL.Sampler; Times : Unsigned)
     with Import, Convention => C, External_Name => "smp_fail_release";
   procedure Fail_Retain (M : CL.Mem) with Import, Convention => C, External_Name => "mix_fail_retain";
   procedure Fail_Retain (S : CL.Sampler; After : Unsigned := 1)
     with Import, Convention => C, External_Name => "smp_fail_retain";
   procedure Count (K : CL.Kernel; N : CL.UInt) with Import, Convention => C, External_Name => "mix_count";
   procedure Set_Code (K : CL.Kernel; Code : CL.Int; Unset : Unsigned := 0)
     with Import, Convention => C, External_Name => "mix_set_code";
   procedure Fail_Kernel (K : CL.Kernel) with Import, Convention => C, External_Name => "mix_fail_kernel";
   function Kernel_Refs (K : CL.Kernel) return Unsigned
     with Import, Convention => C, External_Name => "mix_kernel_refs";
   procedure Rendezvous with Import, Convention => C, External_Name => "mix_rendezvous";
   function Generations return Unsigned with Import, Convention => C, External_Name => "mix_generations";
   procedure Create_Mode (Mode : Unsigned; Code : CL.Int := CL.Success)
     with Import, Convention => C, External_Name => "smp_create_mode";
   procedure Override (Selector : CL.Sampler_Info; Mode : Unsigned; Value : CL.ULong := 0)
     with Import, Convention => C, External_Name => "smp_override";
   procedure Describe (S : CL.Sampler; Normalized, Addressing, Filtering : out Unsigned)
     with Import, Convention => C, External_Name => "smp_describe";
   procedure Launch_Mode (Code : CL.Int; Output : Unsigned := 0)
     with Import, Convention => C, External_Name => "run_launch";
   procedure Finish_Code (Code : CL.Int) with Import, Convention => C, External_Name => "run_finish";
   procedure Status_Code (Code : CL.Int) with Import, Convention => C, External_Name => "run_status_code";
   function Enqueues return Unsigned with Import, Convention => C, External_Name => "run_enqueues";
   function Last_Event return CL.Event with Import, Convention => C, External_Name => "run_last_event";
   procedure Fail_Event_Release (E : CL.Event)
     with Import, Convention => C, External_Name => "run_fail_event_release";
   procedure Complete (E : CL.Event; Status : CL.Int := CL.Complete)
     with Import, Convention => C, External_Name => "run_complete";
   --  Drop references the binding deliberately never releases.
   procedure Recover (K : CL.Kernel; M : CL.Mem; S : CL.Sampler)
     with Import, Convention => C, External_Name => "mix_recover";
   procedure Done with Import, Convention => C, External_Name => "mix_done";
   procedure Wait_Code (Code : CL.Int) with Import, Convention => C, External_Name => "run_wait";
   procedure Set_Status (E : CL.Event; Status : CL.Int)
     with Import, Convention => C, External_Name => "run_status";
   function Number (S : CL.Sampler) return Unsigned with Import, Convention => C, External_Name => "mix_number";
   procedure Account (Acquired, Released, Abandoned : out Unsigned)
     with Import, Convention => C, External_Name => "smp_account";

   --  While watching, every heap ("@m") and secondary-stack ("@s") allocation is
   --  entered in the ledger; a nonzero Fail makes that one raise Storage_Error.
   procedure Watch (On, Fail : Unsigned) with Import, Convention => C, External_Name => "mix_watch";
   function Fired return Unsigned with Import, Convention => C, External_Name => "mix_fired";

   Passed : Natural := 0;
   procedure Check (Valid : Boolean; Label : String);
   procedure OK (Result : OpenCL.Results.Outcome; Label : String);
   function Native (Result : OpenCL.Results.Outcome; Code : CL.Int) return Boolean;
   function Take return String;
   --  The calling task's ledger, cleared.
   procedure Expect_Ledger (Expected, Label : String);

   function Device return OpenCL.Discovery.Device is (OpenCL.Discovery.Borrowing.View (Device_ID));
   procedure Open (Context : in out OpenCL.Contexts.Context);
   procedure Open (Program : in out OpenCL.Programs.Program; Context : OpenCL.Contexts.Context);
end Mix;
