--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Discovery;

package Map_Live is
   --  OPENCL-016 live qualification of managed mapped regions. Every byte is
   --  compared with an independent CPU calculation, including untouched
   --  sentinels. No zero-copy, pinning or performance claim is tested.

   procedure Mapped_Regions (Platform : OpenCL.Discovery.Platform; Device : OpenCL.Discovery.Device);
   --  Read-only, writable and write-invalidate maps; unmap and blocking
   --  readback; kernel consumption of mapped writes; operation after the
   --  original owners close or finalize; recorded native map counts.
   --  @param Platform The selected platform.
   --  @param Device The selected device on that platform.
end Map_Live;
