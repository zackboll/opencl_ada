--  SPDX-License-Identifier: Apache-2.0

with OpenCL.Command_Queues;
with OpenCL.Contexts;
with OpenCL.Discovery;

package Raw_Images is
   --  Raw-level native qualification: modern and legacy constructors, Raw
   --  format enumeration and metadata, and padded host row pitches.
   procedure Run (Parent : OpenCL.Contexts.Context; Queue : OpenCL.Command_Queues.Command_Queue;
                  Device : OpenCL.Discovery.Device; Oclgrind_21_10 : Boolean);
   --  Oclgrind_21_10 asserts its source-confirmed CL_IMAGE_ROW_PITCH deviation exactly.
end Raw_Images;
