--  SPDX-License-Identifier: Apache-2.0

package OpenCL.Kernels.Argument_Info is
   --  Observational only. Synchronize the owner as for OpenCL.Kernels.
   --  Request metadata at build time with -cl-kernel-arg-info. Even on
   --  OpenCL 1.2 or later it may be unavailable. Queries never rebuild,
   --  bind arguments, retain objects or affect execution readiness.
   --  A type name establishes no Ada representation, size or alignment;
   --  qualifiers do not establish ownership.

   type Address_Space is (Global, Local, Constant_Space, Private_Space, Unknown_Address);
   --  OpenCL C address space, or an unrecognized native value.
   --  @enum Global Global memory.
   --  @enum Local Work-group local memory.
   --  @enum Constant_Space Constant memory.
   --  @enum Private_Space Work-item private memory.
   --  @enum Unknown_Address Other numeric address space.

   type Access_Mode is (Read_Only, Write_Only, Read_Write, No_Access_Qualifier, Unknown_Access);
   --  No_Access_Qualifier is distinct from an unrecognized native value.
   --  @enum Read_Only Read access.
   --  @enum Write_Only Write access.
   --  @enum Read_Write Read and write access.
   --  @enum No_Access_Qualifier No access qualifier applies.
   --  @enum Unknown_Access Other numeric access mode.

   type Address_Info is record
      Space : Address_Space;
      Native : Raw.Kernel_Arg_Address_Qualifier;
   end record;
   --  Address space and its original value.
   --  @field Space Decoded address space.
   --  @field Native Exact unsigned value, even for Unknown_Address.

   type Access_Info is record
      Mode : Access_Mode;
      Native : Raw.Kernel_Arg_Access_Qualifier;
   end record;
   --  Access mode and its original value.
   --  @field Mode Decoded access qualifier.
   --  @field Native Exact unsigned value, even for Unknown_Access.

   type Type_Info is record
      Is_Const, Is_Restrict, Is_Volatile : Boolean;
      Native, Unknown_Bits : Raw.Kernel_Arg_Type_Qualifier;
   end record;
   --  Decoded flags and lossless bitmasks.
   --  @field Is_Const The const bit is set.
   --  @field Is_Restrict The restrict bit is set.
   --  @field Is_Volatile The volatile bit is set.
   --  @field Native The complete native bitmask.
   --  @field Unknown_Bits All bits other than the three OpenCL 1.2 flags.

   package Addresses is new Results.Scalars (Address_Info);
   --  Address space results.
   package Modes is new Results.Scalars (Access_Info);
   --  Access mode results.
   package Qualifiers is new Results.Scalars (Type_Info);
   --  Type qualifier results.

   function Is_Unavailable (Kind : Results.Outcome_Kind; Status : Results.Runtime_Status) return Boolean;
   --  Distinguish unavailable metadata from other errors.
   --  @param Kind The query result classification.
   --  @param Status Its original native status.
   --  @return True only for a runtime failure with CL_KERNEL_ARG_INFO_NOT_AVAILABLE.

   function Argument_Name
     (Owner : Kernel; Index : Argument_Index; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Results.Strings.Result;
   --  Read the argument name.
   --  @param Owner An open kernel.
   --  @param Index Zero-based argument index.
   --  @param Budget Bounds count and name storage (including NUL) and retrieval attempts.
   --  @return The complete name without its terminating NUL, or a failure.

   function Argument_Type_Name
     (Owner : Kernel; Index : Argument_Index; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Results.Strings.Result;
   --  Read the native type spelling without inferring an ABI.
   --  @param Owner An open kernel.
   --  @param Index Zero-based argument index.
   --  @param Budget Bounds count and type-name storage (including NUL) and retrieval attempts.
   --  @return The complete reported spelling without its terminating NUL, or a failure.

   function Address_Qualifier
     (Owner : Kernel; Index : Argument_Index; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Addresses.Result;
   --  Read the argument address space.
   --  @param Owner An open kernel.
   --  @param Index Zero-based argument index.
   --  @param Budget Maximum native bytes per information query.
   --  @return The reported address space, or a failure.

   function Access_Qualifier
     (Owner : Kernel; Index : Argument_Index; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Modes.Result;
   --  Read the argument access mode.
   --  @param Owner An open kernel.
   --  @param Index Zero-based argument index.
   --  @param Budget Maximum native bytes per information query.
   --  @return The reported access mode, or a failure.

   function Type_Qualifiers
     (Owner : Kernel; Index : Argument_Index; Budget : Discovery.Limits := Discovery.Default_Limits)
      return Qualifiers.Result;
   --  Read the full type qualifier bitmask.
   --  @param Owner An open kernel.
   --  @param Index Zero-based argument index.
   --  @param Budget Maximum native bytes per information query.
   --  @return All reported type qualifier flags, or a failure.
end OpenCL.Kernels.Argument_Info;
