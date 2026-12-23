#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Require targeted rejection of argument ABI and ownership defects."""

from pathlib import Path
import resource
import shutil
from tempfile import TemporaryDirectory

from qualify_abi_mutations import ROOT, run
from qualify_context_mutations import mutate

RAW = "src/opencl-raw.ads"
BODY = "src/opencl-kernels.adb"
FILL_COLOR = "src/opencl-images-operations.ads"
ABI_DRIVER = "tests/arguments/abi/argument_abi.adb"
CALL = "CL.Set_Kernel_Arg (Owner.ID, Index, Size, Data)"
RELEASE = "when Memory_Object  => Code := CL.Release_Mem_Object (Item.Memory);"
NO_RELEASE = "when Memory_Object  => Code := CL.Success;"
BIND = "Data'Size / System.Storage_Unit, Data'Address,\n                 (Memory_Object, Data)"


def edit(path, *changes):
    return path, changes


ABI = (
    ("scalar width", [edit(RAW, ("type Char is new Interfaces.Integer_8;",
                                "type Char is new Interfaces.Integer_16;"))], "argument ABI layout 0"),
    ("integer signedness", [edit(RAW, ("type UShort is new Interfaces.Unsigned_16;",
                                      "type UShort is new Interfaces.Integer_16;")),
                            edit(ABI_DRIVER, ("CL.UShort, 16#FEDC#", "CL.UShort, -292"))], "integer signedness"),
    # Keep the library buildable: the typed image fill color fixes 32-bit
    # components, and the argument oracle must be what rejects the wide type.
    ("floating-point representation", [edit(RAW, ("type Float is new Interfaces.C.C_float;",
                                                 "type Float is new Interfaces.C.double;")),
                                       edit(FILL_COLOR, ("of Raw.Float\n     with Component_Size => 32,",
                                                         "of Raw.Float\n     with Component_Size => 64,"))],
     "argument ABI layout 8"),
    ("narrow index formal", [edit(RAW, ("Arg_Index : UInt;", "Arg_Index : UShort;")),
                            edit(BODY, (CALL, CALL.replace("Index", "CL.UShort'Mod (Index)"))),
                            edit(ABI_DRIVER, ("Base + Index,", "CL.UShort'Mod (Base + Index),"),
                                 ("Base + 11,", "CL.UShort'Mod (Base + 11),"))], "argument ABI bytes/forwarding 0"),
    ("narrow size formal", [edit(RAW, ("Arg_Size  : Size_T;", "Arg_Size  : UInt;")),
                           edit(BODY, (CALL, CALL.replace("Size", "CL.UInt'Mod (Size)"))),
                           edit(ABI_DRIVER, ("Data'Size / Unit,", "CL.UInt (Data'Size / Unit),"),
                                ("16#1234_5678_9ABC_DEF0#,", "CL.UInt'Mod (16#1234_5678_9ABC_DEF0#),"))],
     "argument ABI null pointer, native size and status"),
    ("wrong memory indirection", [edit(ABI_DRIVER, ("Data : aliased constant Scalar := Value;",
                                                    "Data : aliased constant Scalar := Value;\n"
                                                    "      Ptr : aliased constant System.Address := Data'Address;"),
                                       ("Data'Address) = CL.Success,",
                                        "(if Index = 10 then Ptr'Address else Data'Address)) = CL.Success,"))],
     "argument ABI bytes/forwarding 10"),
    ("external symbol", [edit(RAW, ('"clSetKernelArg"', '"clSetKernelArgWrong"'))],
     "undefined reference.*clSetKernelArgWrong"),
    ("error constant", [edit(RAW, ("Invalid_Arg_Size : constant Int := -51;",
                                  "Invalid_Arg_Size : constant Int := -52;"))], "argument ABI error constants 2"),
)

MOCK = (
    ("missing candidate retain", [edit(BODY, ("when Memory_Object  => CL.Retain_Mem_Object (Candidate.Memory),",
                                             "when Memory_Object  => CL.Success,"))],
     "candidate retain precedes assignment"),
    ("missing buffer release", [edit(BODY, (RELEASE, NO_RELEASE))], "same-slot retain/release balance"),
    ("duplicate release", [edit(BODY, (RELEASE, RELEASE + "\n               Code := CL.Release_Mem_Object (Item.Memory);"))],
     "same-slot retain/release balance"),
    ("premature old release", [edit(BODY, ("      Code := " + CALL + ";",
                                         "      if Node.Held.Family = Memory_Object then\n"
                                         "         Code := CL.Release_Mem_Object (Node.Held.Memory);\n"
                                         "         Node.Held := (Family => No_Object);\n"
                                         "      end if;\n      Code := " + CALL + ";"))], "retain failure is inert|candidate rollback preserves old binding"),
    ("forgotten candidate rollback", [edit(BODY, ("         Result.Assignment := (R.Runtime_Failure, (True, Code));\n"
                                                 "         if Code in",
                                                 "         Owner.Pending := (Family => No_Object);\n"
                                                 "         Result.Assignment := (R.Runtime_Failure, (True, Code));\n"
                                                 "         if Code in"))], "candidate rollback preserves old binding"),
    ("lost failed-cleanup obligation", [edit(BODY, ("         elsif Result.Kind = R.Success then\n",
                                                   "         elsif Result.Kind = R.Success then\n"
                                                   "            Item := (Family => No_Object);\n"))],
     "failed candidate cleanup kept"),
    ("commit on failure", [edit(BODY, ("Code := " + CALL + ";\n      if Code = CL.Success then",
                                      "Code := " + CALL + ";\n      if Code /= CL.Invalid_Kernel then"))],
     "native size failure preserves scalar"),
    ("discard bindings on failed kernel release", [edit(BODY, ("            if Code /= CL.Success then\n"
                                                               "               Result := (Kind => R.Runtime_Failure,",
                                                               "            if Code /= CL.Success then\n"
                                                               "               Owner.Entries := null;\n"
                                                               "               Result := (Kind => R.Runtime_Failure,"))],
     "kernel release failure keeps bindings"),
    ("duplicate kernel release on cleanup retry", [edit(BODY, ("            Owner.ID := CL.Null_Kernel;",
                                                              "            null;"))], "duplicate kernel release"),
    ("incorrect argument index", [edit(BODY, (CALL, CALL.replace("Index", "Index + 1")))], "exact argument index"),
    ("wrong kernel identity", [edit(BODY, (CALL, CALL.replace("Owner.ID", "CL.Null_Kernel")))],
     "unexpected assignment or kernel identity"),
    ("wrong buffer identity", [edit(BODY, (BIND, BIND.replace("Data'Address,", "Wrong'Address,")),
                                    ("      Data : aliased constant CL.Mem := Buffers.Borrow (Value);",
                                     "      Data : aliased constant CL.Mem := Buffers.Borrow (Value);\n"
                                     "      Wrong : aliased constant CL.Mem := CL.Null_Mem;"))],
     "exact buffer indirection and identity"),
    ("missing context compatibility", [edit(BODY, ("elsif K_Context.Value /= B_Context.Value then", "elsif False then"))],
     "unexpected assignment or kernel identity"),
    ("local pointer not null", [edit(BODY, ("Native_Bytes, System.Null_Address,",
                                          "Native_Bytes, Bytes'Address,"))], "local argument must use null"),
    ("local size wrong", [edit(BODY, ("Native_Bytes, System.Null_Address,",
                                    "Native_Bytes - 1, System.Null_Address,"))], "exact argument size"),
    ("double-counted local replacement", [edit(BODY, ("if Node.Index /= Index then", "if True then"))],
     "local native success"),
    ("overflowing aggregate", [edit(BODY, ("if Node.Local_Upper_Bound > Remaining then",
                                       "if Node.Local_Upper_Bound > Remaining and then\n"
                                       "              Limits.Max_Local_Total_Bytes /= D.Byte_Count'Last then"))],
     "unexpected assignment or kernel identity"),
    ("uncertain considered assigned", [edit(BODY, ("if Node.State.Kind in Scalar | Buffer | Local_Memory | Image | Sampler then",
                                                   "if Node.State.Kind /= Unset then"))], "uncertain assignment not ready"),
    ("missing entry bound", [edit(BODY, ("if Owner.Tracked > Limits.Max_Entries or else (Node = null and then Owner.Tracked = Limits.Max_Entries)\n"
                                         "        or else (State.Kind = Local_Memory and then not Check_Local_Budget (Owner, Index, State.Bytes, Limits))",
                                         "if State.Kind = Local_Memory and then not Check_Local_Budget (Owner, Index, State.Bytes, Limits)"))],
     "unexpected assignment or kernel identity"),
    ("assign despite pending cleanup", [edit(BODY, ("elsif Has_Pending_Cleanup (Owner) then", "elsif False then"))],
     "unexpected assignment or kernel identity"),
    ("abandon independent pending cleanup after failed kernel finalization",
     [edit(BODY, ("      if Has_Pending_Cleanup (Owner) then",
                  "      if not Is_Open (Owner) and then Has_Pending_Cleanup (Owner) then"))],
     "finalization CANDIDATE: exactly one pending release attempt and no active releases"),
)


def qualify(mode, cases):
    with TemporaryDirectory(prefix=f"opencl-argument-{mode}-") as directory:
        for index, (label, edits, diagnostic) in enumerate((("unmodified", (), None), *cases)):
            root = Path(directory) / str(index)
            root.mkdir()
            for path in ("alire.toml", "opencl_ada.gpr"):
                shutil.copy2(ROOT / path, root)
            for path in ("src", "upstream/khronos/headers", f"tests/arguments/{mode}"):
                shutil.copytree(ROOT / path, root / path)
            test = root / "tests/arguments"
            for path in ("alire.toml", "argument_tests.gpr"):
                shutil.copy2(ROOT / "tests/arguments" / path, test)
            for path, changes in edits:
                mutate(root, path, changes)
            link = label == "external symbol"
            run(["alr", "-n", "build", "--", f"-XARGUMENT_TEST_MODE={mode}"], test, diagnostic if link else None)
            if not link:
                run(["timeout", "30", f"./bin/argument_{mode}"], test, diagnostic)
            print(f"PASS: argument {mode}: {label}: " +
                  ("linker rejection" if link else "intended runtime rejection" if diagnostic else "unmodified passed"),
                  flush=True)
            shutil.rmtree(root)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    qualify("abi", ABI)
    qualify("mock", MOCK)