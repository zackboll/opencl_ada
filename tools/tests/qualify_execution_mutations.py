#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Prove that independent ABI and execution assertions reject controlled faults."""

from pathlib import Path
import resource
import shutil
from tempfile import TemporaryDirectory

from qualify_abi_mutations import ROOT, run
from qualify_context_mutations import mutate

RAW = "src/opencl-raw.ads"
BODY = "src/opencl-execution.adb"
DRIVER = "tests/execution/abi/execution_abi.adb"
WIDTH = "16#FEDCBA03#"
GEOMETRY = "CL.Size_T (At_Position (Global_Offset, I))"
CALL = "CL.Enqueue_ND_Range_Kernel"
ENQUEUE = "         Code : constant CL.Int := " + CALL
FINISH = "CL.Finish (Q.Borrow (Queue))"


def edit(path, old, new):
    return path, ((old, new),)


ABI = (
    ("narrow work_dim", [edit(RAW, "Work_Dim                : UInt;",
                              "Work_Dim                : UChar;"),
                         edit(DRIVER, WIDTH, f"CL.UChar'Mod ({WIDTH})"),
                         edit(BODY, "K.Borrow (Item), CL.UInt (Dim)", "K.Borrow (Item), CL.UChar (Dim)")],
     "optional null pointers"),
    ("narrow event count", [edit(RAW, "      Num_Events_In_Wait_List : UInt;\n      Event_Wait_List         : access constant Event;\n"
                                 "      Event_Ret               : access Event) return Int\n"
                                 '     with Import, Convention => C, External_Name => "clEnqueueNDRangeKernel";',
                                 "      Num_Events_In_Wait_List : UShort;\n      Event_Wait_List         : access constant Event;\n"
                                 "      Event_Ret               : access Event) return Int\n"
                                 '     with Import, Convention => C, External_Name => "clEnqueueNDRangeKernel";'),
                            edit(DRIVER, "16#89ABC002#", "CL.UShort'Mod (16#89ABC002#)")], "full event count width"),
    ("dimension stride", [edit(DRIVER, "Global : constant Sizes := [16#1300000007#, 16#210000000F#, 16#FF00000005#];",
                               "Global : constant array (1 .. 6) of aliased CL.Size_T :=\n"
                               "     [16#1300000007#, 0, 16#210000000F#, 0, 16#FF00000005#, 0];")],
     "size_t dimension layout and order"),
    ("dimension order", [edit(DRIVER, "16#210000000F#, 16#FF00000005#", "16#FF00000005#, 16#210000000F#")],
     "size_t dimension layout and order"),
    ("non-null omitted pointer", [edit(DRIVER, "Kernel, 3, null, Global", "Kernel, 3, Offset (1)'Access, Global")],
     "optional null pointers"),
    ("external symbol", [edit(RAW, '"clEnqueueNDRangeKernel"', '"clEnqueueNDRangeKernelWrong"')],
     "undefined reference.*clEnqueueNDRangeKernelWrong"),
    ("event pointer forwarding", [edit(DRIVER, "Waits (1)'Access, Out_Event'Access", "null, Out_Event'Access")],
     "event pointer forwarding"),
)


def body(old, new):
    return [edit(BODY, old, new)]


MOCK = (
    ("queue identity", body("(Q.Borrow (Queue), K.Borrow (Item), CL.UInt (Dim)",
                            "(CL.Null_Command_Queue, K.Borrow (Item), CL.UInt (Dim)"), "enqueue queue and kernel identity"),
    ("kernel identity", body("(Q.Borrow (Queue), K.Borrow (Item), CL.UInt (Dim)",
                             "(Q.Borrow (Queue), CL.Null_Kernel, CL.UInt (Dim)"), "enqueue queue and kernel identity"),
    ("context compatibility", body("elsif Queue_ID.Value /= Kernel_ID.Value then", "elsif False then"),
     "unexpected native phase d"),
    ("device executable", body("elsif Status.Value /= CL.Build_Success then", "elsif False then"),
     "unexpected native phase t"),
    ("binary type executable", body("elsif Kind.Value /= CL.Program_Binary_Type_Executable then", "elsif False then"),
     "unexpected native phase m"),
    ("argument readiness", body("elsif not Ready.Value then", "elsif False then"), "unexpected native phase q"),
    ("pending cleanup", body("elsif K.Has_Pending_Cleanup (Item) then", "elsif False then"), "unexpected native phase a"),
    ("work_dim", body("K.Borrow (Item), CL.UInt (Dim)", "K.Borrow (Item), CL.UInt (Dim + 1)"), "exact work_dim"),
    ("global offset", body(GEOMETRY, "CL.Size_T (At_Position (Global_Offset, I) + 1)"),
     "native geometry values and ordering"),
    ("global size", body("for V of Global_Size => CL.Size_T (V)", "for V of Global_Size => CL.Size_T (V + 1)"),
     "native geometry values and ordering"),
    ("local size", body("CL.Size_T (At_Position (Local_Size, I))", "CL.Size_T (At_Position (Local_Size, I) + 1)"),
     "native geometry values and ordering"),
    ("dimension bounds", [edit(BODY, "Global_Size'Length not in 1 .. 3", "Global_Size'Length = 0"),
                          edit(BODY, "Dim := Global_Size'Length;", "Dim := Natural'Min (Global_Size'Length, 3);")],
     "unexpected native phase a"),
    ("global product overflow", body("elsif Global_Count > Host_Max / Extent then", "elsif False then"),
     "unexpected native phase a"),
    ("local product overflow", body("elsif Local_Count > Host_Max / Extent then", "elsif False then"),
     "rejection step/status: LOCAL_PRODUCT"),
    ("uniform local divisibility", body("if Explicit_Local and then At_Position (Global_Size, I) mod At_Position (Local_Size, I) /= 0 then",
                                       "if False then"), "unexpected native phase a"),
    ("required group mismatch", body("if Work_Size (Required.Value (I)) /= (if I <= Dim then At_Position (Local_Size, I) else 1) then",
                                    "if False then"), "unexpected native phase n"),
    ("ignored native capacity", body("if Native > Capacity.Value or else Dynamic > Capacity.Value - Native then",
                                    "if Dynamic > Capacity.Value then"), "unexpected native phase e"),
    ("ignored dynamic capacity", body("if Native > Capacity.Value or else Dynamic > Capacity.Value - Native then",
                                     "if Native > Capacity.Value then"), "unexpected native phase e"),
    ("event arguments", body("Local_Native (1)'Access else null), 0, null, null)",
                             "Local_Native (1)'Access else null), 1, null, null)"), "zero and null event arguments"),
    ("missing Finish", body(FINISH, "CL.Success"), "missing phase in native sequence"),
    ("Finish after failed enqueue", body("            Report.State := Enqueue_Failed;",
                                         "            Report.Finish_Status := (True, " + FINISH + ");\n"
                                         "            Report.State := Enqueue_Failed;"), "unexpected native phase f"),
    ("duplicate enqueue", body(ENQUEUE + "\n", "         First : constant CL.Int := " + CALL + "\n"
                               "           (Q.Borrow (Queue), K.Borrow (Item), CL.UInt (Dim),\n"
                               "            (if Explicit_Offset then Offset_Native (1)'Access else null), Global_Native (1)'Access,\n"
                               "            (if Explicit_Local then Local_Native (1)'Access else null), 0, null, null);\n"
                               + ENQUEUE + "\n"), "unexpected native phase e"),
    ("enqueue failure reported as success", body("Report.State := Enqueue_Failed;", "Report.State := Completed;"),
     "exact completion classification: ENQUEUE_FAILED"),
    ("unknown completion reported as success", body("then Completed else Completion_Unknown", "then Completed else Completed"),
     "exact completion classification: COMPLETION_UNKNOWN"),
    ("native status substitution", body("Report.Enqueue_Status := (True, Code);", "Report.Enqueue_Status := (True, CL.Success);"),
     "exact independent phase statuses"),
)


def qualify(mode, cases):
    with TemporaryDirectory(prefix=f"opencl-execution-{mode}-") as temp:
        for index, (label, edits, diagnostic) in enumerate((("unmodified", (), None), *cases)):
            root = Path(temp) / str(index)
            root.mkdir()
            for name in ("alire.toml", "opencl_ada.gpr"):
                shutil.copy2(ROOT / name, root)
            for name in ("src", "upstream/khronos/headers", f"tests/execution/{mode}"):
                shutil.copytree(ROOT / name, root / name)
            test = root / "tests/execution"
            for name in ("alire.toml", "execution_tests.gpr"):
                shutil.copy2(ROOT / "tests/execution" / name, test)
            for name, changes in edits:
                mutate(root, name, changes)
            link = label == "external symbol"
            run(["alr", "-n", "build", "--", f"-XEXECUTION_TEST_MODE={mode}"], test, diagnostic if link else None)
            if not link:
                run(["timeout", "30", f"./bin/execution_{mode}"], test, diagnostic)
            mechanism = "linker rejection" if link else "intended runtime rejection" if diagnostic else "unmodified passed"
            print(f"PASS: execution {mode}: {label}: {mechanism}", flush=True)
            shutil.rmtree(root)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    qualify("abi", ABI)
    qualify("mock", MOCK)