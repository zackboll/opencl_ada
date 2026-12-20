--  SPDX-License-Identifier: Apache-2.0

package Device_Commands is
   --  Deterministic OPENCL-015 copy and fill scenarios against the C fixture.

   procedure Run (Scenarios : in out Natural);
   --  Run all sequential scenarios, adding the number that passed.
   --  @param Scenarios Running scenario count.

   procedure Concurrent (Scenarios : in out Natural);
   --  Run two independent callers whose native enqueues rendezvous.
   --  @param Scenarios Running scenario count.
end Device_Commands;
