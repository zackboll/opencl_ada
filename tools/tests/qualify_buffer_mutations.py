#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Qualify buffer defects in disposable copies, requiring the intended failure."""

from pathlib import Path
import resource
import shutil
from tempfile import TemporaryDirectory

from qualify_abi_mutations import ROOT, run
from qualify_context_mutations import mutate

RAW = "src/opencl-raw.ads"
BODY = "src/opencl-buffers.adb"
DRIVER = "tests/buffers/abi/buffer_abi.adb"

ABI_CASES = (
    ("memory handle layout", [(RAW, (("type Mem is new System.Address;",
                                      "type Mem is new Interfaces.Unsigned_32;"),
                                     ("Mem (System.Null_Address)", "0")))], "memory handle layout", False),
    ("event handle layout", [(RAW, (("type Event is new System.Address;",
                                     "type Event is new Interfaces.Unsigned_32;"),
                                    ("Event (System.Null_Address)", "0")))], "event handle layout", False),
    ("memory flag width", [(RAW, (("type Mem_Flags is new Interfaces.Unsigned_64;",
                                   "type Mem_Flags is new Interfaces.Unsigned_32;"),))], "flag mask layout", False),
    ("size_t width in write", [
        (RAW, (("      Blocking_Write          : Bool;\n      Offset                  : Size_T;",
                "      Blocking_Write          : Bool;\n      Offset                  : UInt;"),)),
        (BODY, (("when To_Device   => CL.Enqueue_Write_Buffer\n"
                 "                 (Q.Borrow (Queue), Owner.ID, CL.True_Value, Start, Count",
                 "when To_Device   => CL.Enqueue_Write_Buffer\n"
                 "                 (Q.Borrow (Queue), Owner.ID, CL.True_Value, CL.UInt'Mod (Start), Count"),)),
        # Keep both callers buildable with the deliberately narrowed Raw
        # formal. The independent blocking ABI oracle must reject truncation.
        ("src/opencl-events-transfers.adb", ((
            "when To_Device => CL.Enqueue_Write_Buffer\n"
            "                 (Q.Borrow (Queue), Buffers.Borrow (Memory), CL.False_Value, Check.Offset,",
            "when To_Device => CL.Enqueue_Write_Buffer\n"
            "                 (Q.Borrow (Queue), Buffers.Borrow (Memory), CL.False_Value, CL.UInt'Mod (Check.Offset),"),)),
        (DRIVER, (("Offset => Large + 17, Size => Large + 31",
                   "Offset => CL.UInt'Mod (Large + 17), Size => Large + 31"),)),
    ], "transfer offset/length ABI", False),
    ("parameter order", [(RAW, (("      Blocking_Write          : Bool;\n      Offset                  : Size_T;\n"
                                 "      Size                    : Size_T;",
                                 "      Blocking_Write          : Bool;\n      Size                    : Size_T;\n"
                                 "      Offset                  : Size_T;"),))], "transfer offset/length ABI", False),
    ("external symbol", [(RAW, (('"clEnqueueWriteBuffer"', '"clEnqueueWriteBufferWrong"'),))],
     "undefined reference.*clEnqueueWriteBufferWrong", True),
    ("event-pointer forwarding", [(DRIVER, (("Event_Wait_List => Waits (1)'Access",
                                              "Event_Wait_List => Waits (2)'Access"),))],
     "event pointer forwarding", False),
    ("memory information selector", [(RAW, (("Mem_Size : constant Mem_Info := 16#1102#;",
                                              "Mem_Size : constant Mem_Info := 16#1101#;"),))],
     "memory information selector", False),
)

WRITE_CALL = "(Q.Borrow (Queue), Owner.ID, CL.True_Value, Start, Count, Data, 0, null, null),"
BEHAVIOR = (
    ("missing release", "Report (CL.Release_Mem_Object (Owner.ID))", "Report (CL.Success)", "outcome SUCCESS expected RUNTIME_FAILURE"),
    ("duplicate release", "            Owner.ID := CL.Null_Mem;",
     "            Result := Report (CL.Release_Mem_Object (Owner.ID));\n            Owner.ID := CL.Null_Mem;",
     "unexpected memory release/handle"),
    ("premature release", "         Owner.ID := ID;",
     "         Owner.ID := ID;\n         Result := Report (CL.Release_Mem_Object (ID));", "unexpected memory release/handle"),
    ("forgotten owner clear", "            Owner.ID := CL.Null_Mem;", "            null;", "owner not cleared"),
    ("publication after failed creation", "         --  A contradictory result does not transfer ownership.",
     "         Owner.ID := ID;", "published ownership after failed creation"),
    ("unnecessary parent retain", "         Owner.ID := ID;",
     "         Owner.ID := ID;\n         Result := Report (CL.Retain_Context (Parent));", "unnecessary parent retain"),
    ("wrong memory handle", WRITE_CALL, WRITE_CALL.replace("Owner.ID", "CL.Null_Mem"), "wrong transfer handle/context"),
    ("wrong byte offset", WRITE_CALL, WRITE_CALL.replace("Start", "Start + 1"), "wrong transfer offset/length"),
    ("wrong transfer length", WRITE_CALL, WRITE_CALL.replace("Count", "Count - 1"), "wrong transfer offset/length"),
    ("substituted host/device operation", "when To_Device   => CL.Enqueue_Write_Buffer",
     "when To_Device   => CL.Enqueue_Read_Buffer", "wrong transfer operation"),
    ("not blocking", WRITE_CALL, WRITE_CALL.replace("True_Value", "False_Value"), "not a blocking transfer"),
    ("non-null event wait count", WRITE_CALL, WRITE_CALL.replace("0, null, null", "1, null, null"),
     "non-null event arguments"),
)
# Range and context validation is shared with nonblocking transfers.
RANGES = "src/opencl-buffer_ranges.adb"
SHARED = (
    ("missing range check", "         elsif Start > Extent.Value or else Count > Extent.Value - Start then\n"
     "            return Reject (R.Invalid_Argument);\n", "",
     "unexpected enqueue \\(local rejection bypassed\\)"),
    ("missing context check", "               elsif Queue_Context.Value /= Memory_Context.Value then\n"
     "                  return Reject (R.Invalid_Argument);\n", "",
     "unexpected enqueue \\(local rejection bypassed\\)"),
)


def qualify(mode, cases):
    with TemporaryDirectory(prefix=f"opencl-buffer-{mode}-") as directory:
        for i, (label, edits, diagnostic, link) in enumerate((("unmodified", (), None, False), *cases)):
            root = Path(directory) / str(i)
            root.mkdir()
            for name in ("alire.toml", "opencl_ada.gpr"):
                shutil.copy2(ROOT / name, root)
            shutil.copytree(ROOT / "src", root / "src")
            shutil.copytree(ROOT / "upstream/khronos/headers", root / "upstream/khronos/headers")
            test = root / "tests/buffers"
            test.mkdir(parents=True)
            for name in ("alire.toml", "buffer_tests.gpr"):
                shutil.copy2(ROOT / "tests/buffers" / name, test)
            shutil.copytree(ROOT / "tests/buffers" / mode, test / mode)
            for path, changes in edits:
                mutate(root, path, changes)
            run(["alr", "-n", "build", "--", f"-XBUFFER_TEST_MODE={mode}"], test, diagnostic if link else None)
            if not link:
                run(["timeout", "30", f"./bin/buffer_{mode}"], test, diagnostic)
            print(f"PASS: buffer {mode}: {label}: " +
                  ("linker rejection" if link else "intended runtime rejection" if diagnostic else "unmodified passed"),
                  flush=True)
            shutil.rmtree(root)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    qualify("abi", ABI_CASES)
    qualify("mock", [
        (label, [(BODY, ((old, new),))], diagnostic, False) for label, old, new, diagnostic in BEHAVIOR
    ] + [
        (label, [(RANGES, ((old, new),))], diagnostic, False) for label, old, new, diagnostic in SHARED
    ] + [
        ("non-null event output", [(BODY, (
            ("      Max_Transfer_Bytes : D.Native_Size; Budget : D.Limits) return R.Outcome\n   is",
             "      Max_Transfer_Bytes : D.Native_Size; Budget : D.Limits) return R.Outcome\n   is\n"
             "      Event : aliased CL.Event := CL.Null_Event;"),
            (WRITE_CALL, WRITE_CALL.replace("0, null, null", "0, null, Event'Access")),
        ))], "non-null event arguments", False)
    ])