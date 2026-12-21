--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Discovery;

package Region_Live is
   --  OPENCL-015 live qualification. Every result is compared with an
   --  independent CPU calculation, including untouched sentinel bytes.

   --  Oclgrind_21_10 selects the exact, source-confirmed deviations of that
   --  simulator (no sub-buffer alignment check; overlap compared only for one
   --  cl_mem). They are asserted as observed and reported as FAIL, so neither
   --  a fix nor another regression passes silently. Otherwise the
   --  specification is asserted strictly.

   procedure Managed_Commands (Platform : OpenCL.Discovery.Platform; Device : OpenCL.Discovery.Device;
                               Oclgrind_21_10 : Boolean);
   --  Managed Fill for every native pattern size, partial and same-buffer
   --  Copy, local rejections, native overlap on aliased sub-buffers and
   --  foreign-context rejection.
   --  @param Platform The selected platform.
   --  @param Device The selected device on that platform.
   --  @param Oclgrind_21_10 Expect the recorded simulator deviations.

   procedure Raw_Regions (Platform : OpenCL.Discovery.Platform; Device : OpenCL.Discovery.Device;
                          Oclgrind_21_10 : Boolean);
   --  Raw sub-buffer creation, alignment and parent attachment, and
   --  rectangular read, write and copy with nontrivial origins, regions,
   --  row and slice pitches, padding and sentinels.
   --  @param Platform The selected platform.
   --  @param Device The selected device on that platform.
   --  @param Oclgrind_21_10 Expect the recorded simulator deviations.
end Region_Live;
