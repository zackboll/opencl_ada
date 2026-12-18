#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Qualify queue negative controls without editing the candidate worktree."""

from pathlib import Path
import resource
import shutil
from tempfile import TemporaryDirectory

from qualify_abi_mutations import ROOT, run
from qualify_context_mutations import mutate

RAW = "src/opencl-raw.ads"
ABI = "tests/queues/abi/queue_abi.adb"
OWNER = "src/opencl-command_queues.adb"

ABI_CASES = (
    ("queue handle layout", RAW, (("type Command_Queue is new System.Address;",
                                  "type Command_Queue is new Interfaces.Unsigned_32;"),
                                 ("Command_Queue (System.Null_Address)", "0")), "queue ABI: handle layout"),
    ("property element width", RAW, (("type Queue_Properties is new Interfaces.Unsigned_64;",
                                      "type Queue_Properties is new Interfaces.Unsigned_32;"),), "queue ABI: queue word layout"),
    ("queue mask width", RAW, (("type Command_Queue_Properties is new Interfaces.Unsigned_64;",
                               "type Command_Queue_Properties is new Interfaces.Unsigned_32;"),), "queue ABI: mask layout"),
    ("creation parameter order", RAW, (("On_Context  : Context;\n      Device      : Device_ID;",
                                        "Device      : Device_ID;\n      On_Context  : Context;"),), "creation context identity/order"),
    ("context forwarding", ABI, (("On_Context => Parent, Device => Device, Flags => Mask, Errcode_Ret => null",
                                  "On_Context => CL.Null_Context, Device => Device, Flags => Mask, Errcode_Ret => null"),),
     "creation context identity/order"),
    ("device forwarding", ABI, (("On_Context => Parent, Device => Device, Property_List => null, Errcode_Ret => null",
                                 "On_Context => Parent, Device => CL.Null_Device, Property_List => null, Errcode_Ret => null"),),
     "creation device identity/order"),
    ("property list termination", ABI, (("CL.Queue_Properties (Mask), 0]", "CL.Queue_Properties (Mask), 1]"),),
     "modern list terminator"),
    ("external symbol", RAW, (('"clFlush"', '"clFlushWrong"'),), "undefined reference.*clFlushWrong"),
    ("information selector identity", RAW, (("Queue_Device : constant Command_Queue_Info := 16#1091#;",
                                            "Queue_Device : constant Command_Queue_Info := 16#1090#;"),),
     "information selector identity"),
)

LIFETIME_CASES = (
    ("missing queue release", (("Report (CL.Release_Command_Queue (Owner.ID))", "Report (CL.Success)"),),
     "unexpected parent references/attachments"),
    ("duplicate queue release", (("            Owner.ID := CL.Null_Command_Queue;",
                                  "            Result := Report (CL.Release_Command_Queue (Owner.ID));\n"
                                  "            Owner.ID := CL.Null_Command_Queue;"),), "unexpected queue release"),
    ("premature queue release", (("         Owner.ID := ID;", "         Owner.ID := ID;\n"
                                 "         Result := Report (CL.Release_Command_Queue (ID));"),), "unexpected queue release"),
    ("forgotten owner clear", (("            Owner.ID := CL.Null_Command_Queue;", "            null;"),), "owner not cleared"),
    ("publication after failure", (("         --  A non-null failure result does not transfer a reference.",
                                    "         Owner.ID := ID;"),), "published ownership after failed creation"),
    ("wrong parent identity", (("      return Read_Context (Query'Access, Budget.Max_Information_Bytes);",
                                "      declare\n"
                                "         View : constant Context_Identities.Result :=\n"
                                "           Read_Context (Query'Access, Budget.Max_Information_Bytes);\n"
                                "      begin\n"
                                "         return (if View.Kind = R.Success then\n"
                                "                    (Kind => R.Success, Status => <>, Value => CL.Null_Context) else View);\n"
                                "      end;"),),
     "wrong associated context identity"),
    ("wrong device identity", (("Value => Views.View (Value.Value)", "Value => Views.View (CL.Null_Device)"),),
     "wrong associated device identity"),
    ("implicit parent retain", (("         Owner.ID := ID;", "         Owner.ID := ID;\n"
                                "         Result := Report (CL.Retain_Context (Parent));"),), "unnecessary native parent retain"),
    ("implicit cleanup finish", (("         Result := Report (CL.Release_Command_Queue (Owner.ID));",
                                   "         Result := Report (CL.Finish (Owner.ID));\n"
                                   "         Result := Report (CL.Release_Command_Queue (Owner.ID));"),), "unexpected finish"),
)


def qualify(mode, cases):
    with TemporaryDirectory(prefix=f"opencl-queue-{mode}-") as directory:
        for i, (label, path, edits, diagnostic) in enumerate((("unmodified", None, (), None), *cases)):
            root = Path(directory) / str(i)
            sources = root / "src"
            sources.mkdir(parents=True)
            for name in ("alire.toml", "opencl_ada.gpr"):
                shutil.copy2(ROOT / name, root)
            for source in (ROOT / "src").glob("*.ad[bs]"):
                if mode == "mock" or source.name in {"opencl.ads", "opencl-raw.ads"}:
                    shutil.copy2(source, sources)
            shutil.copytree(ROOT / "upstream/khronos/headers", root / "upstream/khronos/headers")
            test = root / "tests/queues"
            test.mkdir(parents=True)
            for name in ("alire.toml", "queue_tests.gpr"):
                shutil.copy2(ROOT / "tests/queues" / name, test)
            shutil.copytree(ROOT / "tests/queues" / mode, test / mode)
            if path:
                mutate(root, path, edits)
            # Only the deliberate symbol miss is expected to fail at link time.
            link_failure = diagnostic if label == "external symbol" else None
            run(["alr", "-n", "build", "--", f"-XQUEUE_TEST_MODE={mode}"], test, link_failure)
            if not link_failure:
                run(["timeout", "30", f"./bin/queue_{mode}"], test, diagnostic)
            print(f"PASS: queue {mode}: {label}: {'rejected' if diagnostic else 'passed'}", flush=True)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    qualify("abi", ABI_CASES)
    qualify("mock", [(label, OWNER, edits, diagnostic) for label, edits, diagnostic in LIFETIME_CASES])