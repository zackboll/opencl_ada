#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""OPENCL-016 negative controls: each defect must reach its intended diagnostic.

Edits are applied to disposable copies, never the checkout. ABI defects are
judged by the independent pinned-header C oracle (map_oracle.c) or the
linker; behavior defects by the deterministic mapping fixture (map_fixture.c
with guard-page and reference accounting, and buffer_map.adb). Every runner
starts with one unmodified control.
"""

import resource

from qualify_buffer_mutations import qualify

RAW = "src/opencl-raw.ads"
BODY = "src/opencl-buffers-mapping.adb"
ABI = "tests/buffers/abi/map_abi.adb"
SIZES = "      Offset                  : Size_T;\n      Size                    : Size_T;\n"
MAP_TAIL = ("      Num_Events_In_Wait_List : UInt;\n      Event_Wait_List         : access constant Event;\n"
            "      Event_Ret               : access Event;\n      Errcode_Ret             : access Int) return ")

ABI_CASES = (
    ("map flag width", [(RAW, (("type Map_Flags is new Interfaces.Unsigned_64;",
                                "type Map_Flags is new Interfaces.Unsigned_32;"),)),
                        (ABI, (("High : constant CL.Map_Flags := CL.Map_Flags'Last / 4 + 1;",
                                "High : constant CL.Map_Flags := 0;"),))],
     "map flag layout", False),
    ("wrong map flag value", [(RAW, (("Map_Write_Invalidate_Region : constant Map_Flags := 16#4#;",
                                      "Map_Write_Invalidate_Region : constant Map_Flags := 16#8#;"),))],
     "map flag values", False),
    ("map flags forwarded without high bits", [(ABI, (("Flags => High or CL.Map_Read or CL.Map_Write,",
                                                       "Flags => CL.Map_Read or CL.Map_Write,"),))],
     "map flag forwarding", False),
    ("map offset/size swapped", [(ABI, (("Offset => Large + 41, Size => Large + 42",
                                         "Offset => Large + 42, Size => Large + 41"),))],
     "map offset/size ABI", False),
    ("map offset/size formal order", [(RAW, ((SIZES + MAP_TAIL, SIZES.replace(
        "Offset                  : Size_T;\n      Size  ", "Size                    : Size_T;\n      Offset") + MAP_TAIL),))],
     "map offset/size ABI", False),
    ("truncated native size", [(RAW, ((SIZES + MAP_TAIL, SIZES.replace(
        "Size                    : Size_T;", "Size                    : UInt;") + MAP_TAIL),)),
                               # Keep the managed caller buildable; the oracle must reject truncation.
                               (BODY, (("CL.True_Value, Mask, Start, Count, 0,",
                                        "CL.True_Value, Mask, Start, CL.UInt'Mod (Count), 0,"),)),
                               (ABI, (("Size => Large + 42,", "Size => CL.UInt'Mod (Large + 42),"),
                                      ("Large + 43, Large + 44,", "Large + 43, CL.UInt'Mod (Large + 44),")))],
     "map offset/size ABI", False),
    ("incorrect pointer forwarded to unmap", [(ABI, (("Mapped_Ptr => Mapped,", "Mapped_Ptr => Mapped + 1,"),))],
     "unmap pointer identity", False),
    ("unmap event output not forwarded", [(ABI, (("Event_Ret => Output'Access) = CL.Invalid_Value",
                                                   "Event_Ret => null) = CL.Invalid_Value"),))],
     "event pointer forwarding", False),
    ("map status output not forwarded", [(ABI, (("Errcode_Ret => Status'Access);", "Errcode_Ret => null);"),))],
     "map status pointer", False),
    ("map import symbol", [(RAW, (('External_Name => "clEnqueueMapBuffer"', 'External_Name => "clEnqueueMapBufer"'),))],
     "undefined reference.*clEnqueueMapBufer", True),
    ("unmap import symbol", [(RAW, (('External_Name => "clEnqueueUnmapMemObject"',
                                     'External_Name => "clEnqueueUnmapMemObjects"'),))],
     "undefined reference.*clEnqueueUnmapMemObjects", True),
)

POINTER_AS_INT = ("incorrect pointer representation", [
    (RAW, ((SIZES + MAP_TAIL + "System.Address", SIZES + MAP_TAIL + "Interfaces.Unsigned_32"),)),
    # Keep the managed caller buildable; the oracle must reject the narrowed pointer.
    (BODY, (("            Address : constant System.Address := CL.Enqueue_Map_Buffer\n"
             "              (Region.Queue, Region.Memory, CL.True_Value, Mask, Start, Count, 0, null, null, Code'Access);",
             "            Address : constant System.Address := SE.To_Address (SE.Integer_Address (CL.Enqueue_Map_Buffer\n"
             "              (Region.Queue, Region.Memory, CL.True_Value, Mask, Start, Count, 0, null, null, Code'Access)));"),)),
    (ABI, (("with Interfaces.C;", "with Interfaces;\nwith Interfaces.C;"),
           ("   Mapped : System.Address;", "   Mapped : System.Address;\n   Bits : Interfaces.Unsigned_32;\n"
            "   use type Interfaces.Unsigned_32;"),
           ("   Mapped := CL.Enqueue_Map_Buffer", "   Bits := CL.Enqueue_Map_Buffer"),
           ("      Errcode_Ret => Status'Access);\n",
            "      Errcode_Ret => Status'Access);\n   Mapped := To_Address (Integer_Address (Bits));\n"),
           ("0, null, null, Status'Access) = System.Null_Address", "0, null, null, Status'Access) = 0"),
           ("0, null, null, null) =\n                  Storage + 1,",
            "0, null, null, null) =\n                  Interfaces.Unsigned_32'Mod (To_Integer (Storage + 1)),")))],
    "mapped pointer/status return|unmap pointer identity", False)

# Production behavior defects, each judged by the mapping fixture.
UNMAP_CALL = ("Code := CL.Enqueue_Unmap_Mem_Object (Region.Queue, Region.Memory, Region.Address, 0, null, "
              "Output'Access);")
MAP_CALL = "(Region.Queue, Region.Memory, CL.True_Value, Mask, Start, Count, 0, null, null, Code'Access);"
ACCESS = ("elsif (if Reading then Region.Mode not in Read_Only | Read_Write "
          "else Region.Mode = Read_Only) then")
FORWARDING = (
    ("wrong mapping flags", ((MAP_CALL, MAP_CALL.replace("Mask, Start", "Mask or CL.Map_Read, Start")),),
     "wrong map flags"),
    ("read/write mode mapped as write only", (("         when Read_Write       => CL.Map_Read or CL.Map_Write,",
                                               "         when Read_Write       => CL.Map_Write,"),),
     "wrong map flags"),
    ("wrong mapping offset", ((MAP_CALL, MAP_CALL.replace("Start, Count", "Start + 1, Count")),),
     "wrong map offset/size"),
    ("wrong mapping length", ((MAP_CALL, MAP_CALL.replace("Start, Count", "Start, Count - 1")),),
     "wrong map offset/size"),
    ("nonblocking managed map", ((MAP_CALL, MAP_CALL.replace("CL.True_Value", "CL.False_Value")),),
     "nonblocking managed map"),
    ("incorrect pointer forwarded to unmap", ((UNMAP_CALL, UNMAP_CALL.replace(
        "Region.Address,", "SE.\"+\" (Region.Address, 1),")),), "unmap pointer not returned by a map"),
)
VALIDATION = (
    ("missing invalid flag rejection", (("      else\n         Mode := Read_Only;\n         return False;",
                                         "      else\n         Mode := Read_Write;\n         return True;"),),
     "invalid map flags reached native call|unexpected map"),
    ("write-invalidate combination accepted", (("      elsif Flags = CL.Map_Write_Invalidate_Region then",
                                                 "      elsif (Flags and CL.Map_Write_Invalidate_Region) /= 0 then"),),
     "invalid map flags reached native call|unexpected map"),
    ("missing read permission check", ((ACCESS, "elsif (if Reading then False else Region.Mode = Read_Only) then"),),
     "ASSERTION: read refused"),
    ("missing write permission check", ((ACCESS, ACCESS.replace("else Region.Mode = Read_Only", "else False")),),
     "host write to read-only mapping"),
    ("missing host bounds check", (("      elsif Bytes = 0 or else Offset > Region.Length or else "
                                    "Bytes > Region.Length - Offset then", "      elsif Bytes = 0 then"),),
     "host access outside mapped region"),
    ("unchecked host bounds sum", (("Offset > Region.Length or else Bytes > Region.Length - Offset then",
                                    "Offset + Bytes > Region.Length then"),),
     "host access outside mapped region|ASSERTION: out-of-range access raised"),
    ("missing access limit", (("      elsif Bytes > Region.Access_Limit then\n"
                               "         return Rejection (R.Resource_Limit);\n", ""),), "ASSERTION: access limit"),
    ("missing buffer range check", (("         elsif Start > Extent.Value or else Count > Extent.Value - Start then\n"
                                     "            Reject (Buffer_Range);\n            return;\n", ""),),
     "map range reached native call|unexpected map"),
    ("missing map arithmetic overflow check", (("Start > Extent.Value or else Count > Extent.Value - Start then",
                                                "Start + Count > Extent.Value then"),),
     "map range reached native call|unexpected map"),
    ("missing context check", (("               elsif Actual.Value /= Parent.Value then\n"
                                "                  Reject (Buffer_Context);\n                  return;\n", ""),),
     "map context mismatch reached native call|unexpected map"),
)

PENDING = "         Region.Current := Unmap_Pending;\n"
LIFETIME = (
    ("missing buffer retain", (("Result.Memory_Retain := Native (CL.Retain_Mem_Object (Borrow (Owner)));",
                                "Result.Memory_Retain := Native (CL.Success);"),),
     "map without independent references"),
    ("missing queue retain", (("Result.Queue_Retain := Native (CL.Retain_Command_Queue (Q.Borrow (Queue)));",
                               "Result.Queue_Retain := Native (CL.Success);"),),
     "map without independent references"),
    ("failed retain not rolled back", (("            Result.State := Retain_Failed;\n            Roll_Back (Region, Result);",
                                        "            Result.State := Retain_Failed;"),),
     "ASSERTION: queue retain failure"),
    ("premature buffer release", ((PENDING, PENDING +
                                   "         Region.Unknown := CL.Release_Mem_Object (Region.Memory) /= CL.Success;\n"),),
     "premature buffer release"),
    ("premature queue release", ((PENDING, PENDING +
                                  "         Region.Unknown := CL.Release_Command_Queue (Region.Queue) /= CL.Success;\n"),),
     "premature queue release"),
    ("host access after unmap acceptance",
     (("         Region.Address := System.Null_Address;\n" + PENDING, PENDING),
      ("      if Region.Current /= Mapped or else Region.Address = System.Null_Address then",
       "      if Region.Address = System.Null_Address then")),
     "host access after unmap acceptance"),
    ("duplicate unmap submission", (("      if Region.Current /= Mapped then\n         return;\n      end if;\n      Code :=",
                                     "      if Region.Current not in Mapped | Unmap_Pending then\n         return;\n"
                                     "      end if;\n      Code :="),),
     "unexpected or duplicate unmap submission"),
    ("automatic unmap retry", (("         Result.State := Enqueue_Failed;",
                                "         Result.State := Enqueue_Failed;\n         " + UNMAP_CALL),),
     "unexpected or duplicate unmap submission"),
    ("failed synchronization treated as success", (("      if Result.Finish.Kind /= R.Success then\n",
                                                    "      if False then\n"),),
     "ASSERTION: failed Finish keeps the unmap pending"),
    ("failed unmap command treated as unmapped",
     (("                  Fail ((R.Runtime_Failure, (True, Reply.Value)));",
       "                  Region.Current := Unmapped;\n                  Result.Result := (R.Success, No_Status);"),),
     "premature buffer release|ASSERTION: unresolved unmap"),
    ("status query without Finish", (("      Result.Finish := Native (CL.Finish (Region.Queue));",
                                      "      Result.Finish := Native (CL.Success);"),),
     "ASSERTION: completed unmap"),
    ("premature cleanup of an unresolved unmap",
     (("         when Mapped | Unmap_Pending =>\n            Result.Result := Rejection;\n            return;",
       "         when Mapped | Unmap_Pending =>\n            null;"),),
     "premature buffer release|premature queue release"),
    ("buffer released while mapping state unknown", (("      if Region.Memory /= CL.Null_Mem and then Region.Unknown then",
                                                      "      if False then"),),
     "premature buffer release"),
    ("contradictory map adopted", (("            if Code = CL.Success and then Address /= System.Null_Address then",
                                    "            if Address /= System.Null_Address then"),),
     "ASSERTION: contradictory map|host access to an unadopted mapping"),
    ("finalization cleanup after unresolved Finish", (("      if Region.Current in Unmapped | Failed | Cleanup_Debt then\n"
                                                       "         Close (Region, Cleanup);",
                                                       "      if Region.Current /= Empty then\n"
                                                       "         Region.Current := Failed;\n"
                                                       "         Close (Region, Cleanup);"),),
     "premature buffer release|premature queue release"),
    ("finalization exception escapes", (("      when others => null;  --  Contained; the same fail-closed abandonment applies.",
                                         "      when others => raise;"),),
     "fixture exception inside native Finish|Program_Error|finaliz"),
)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    qualify("abi", (*ABI_CASES, POINTER_AS_INT))
    qualify("map", [(label, [(BODY, changes)], diagnostic, False)
                    for label, changes, diagnostic in (*FORWARDING, *VALIDATION, *LIFETIME)])
