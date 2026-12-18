#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Context ABI and lifecycle negative controls; never modify the checkout."""

from pathlib import Path
import shutil
import resource
from tempfile import TemporaryDirectory

from qualify_abi_mutations import ROOT, run

RAW = "src/opencl-raw.ads"
OWNER = "src/opencl-contexts.adb"
ABI = "tests/contexts/abi/context_abi.adb"
ABI_CASES = (
    ("context handle representation", RAW, (
        ("type Context is new System.Address;", "type Context is new Interfaces.Unsigned_32;"),
        ("Context (System.Null_Address)", "0"),
    ), None, "context handle representation"),
    ("intptr_t width", RAW, (("Interfaces.C.ptrdiff_t", "Interfaces.Integer_32"),), None, "intptr_t width/alignment"),
    ("intptr_t signedness", RAW, (("Interfaces.C.ptrdiff_t", "Interfaces.C.size_t"),),
     'value not in range of type "Interfaces.Integer_64"', None),
    ("property list layout", ABI, (("[CL.Context_Platform, Platform_Word, 0]",
                                    "[CL.Context_Platform, 0, Platform_Word]"),), None, "property list layout"),
    ("creation parameter order", RAW, (("Num_Devices : UInt;\n      Devices     : access constant Device_ID;",
                                        "Devices     : access constant Device_ID;\n      Num_Devices : UInt;"),),
     None, "clCreateContext arguments/order"),
    ("context external symbol", RAW, (('"clRetainContext"', '"clRetainContextWrong"'),),
     "undefined reference.*clRetainContextWrong", None),
    ("callback parameter order", RAW, (("Private_Info : System.Address;\n      Cb           : Size_T;",
                                        "Cb           : Size_T;\n      Private_Info : System.Address;"),),
     'expected type "Context_Notify"', None),
    ("callback size_t width", RAW, (("Cb           : Size_T;", "Cb           : Interfaces.Unsigned_32;"),),
     'expected type "Context_Notify"', None),
    ("callback pointer forwarding", ABI, (("Mask, Context_Callback.Notify'Access,", "Mask, null,"),),
     None, "callback/user_data forwarding"),
    ("user_data forwarding", ABI, (("Cookie'Address, null) = CL.Null_Context", "System.Null_Address, null) = CL.Null_Context"),),
     None, "callback/user_data forwarding"),
)
LIFETIME_CASES = (
    ("missing release", (("Code : constant CL.Int := CL.Release_Context (Owner.ID);", "Code : constant CL.Int := CL.Success;"),),
     "release call count"),
    ("duplicate release", (("            Owner.ID := CL.Null_Context;",
                            "            if CL.Release_Context (Owner.ID) = CL.Success then null; end if;\n"
                            "            Owner.ID := CL.Null_Context;"),), "already dead context"),
    ("premature release", (("         Owner.ID := ID;", "         Owner.ID := ID;\n"
                             "         if CL.Release_Context (ID) = CL.Success then null; end if;"),), "query of unknown or dead context"),
    ("forgotten state clearing", (("            Owner.ID := CL.Null_Context;", "            null;"),), "owner not cleared"),
    ("incorrect context identity", (("(CL.Get_Context_Info (Owner.ID, Selector, Capacity, Data, Written));",
                                    "(CL.Get_Context_Info (CL.Null_Context, Selector, Capacity, Data, Written));"),),
     "query of unknown or dead context"),
    ("publication after failed creation", (("      elsif (ID = CL.Null_Context) = (Code = CL.Success) then",
                                           "      elsif (ID = CL.Null_Context) = (Code = CL.Success) then\n"
                                           "         Owner.ID := ID;"),),
     "published ownership after failed creation"),
    ("wrong platform property", (("Property_Lists.Platform_Word (Views.Borrow (Item))",
                                  "Property_Lists.Platform_Word (CL.Null_Platform)"),), "wrong platform property/layout"),
)


def mutate(root, filename, edits):
    path = root / filename
    text = path.read_text()
    for old, new in edits:
        if text.count(old) != 1:
            raise RuntimeError(f"{filename}: missing or ambiguous mutation anchor {old!r}")
        text = text.replace(old, new)
    path.write_text(text)


def qualify(mode, cases):
    with TemporaryDirectory(prefix=f"opencl-context-{mode}-") as directory:
        base = Path(directory)
        for i, (label, filename, edits, build_failure, runtime_failure) in enumerate(cases):
            root = base / str(i)
            root.mkdir()
            for name in ("opencl_ada.gpr", "alire.toml"):
                shutil.copy2(ROOT / name, root)
            (root / "src").mkdir()
            for source in (ROOT / "src").glob("*.ad[bs]"):
                if mode != "abi" or source.name in {"opencl.ads", "opencl-raw.ads"}:
                    shutil.copy2(source, root / "src")
            shutil.copytree(ROOT / "upstream/khronos/headers", root / "upstream/khronos/headers")
            test = root / "tests/contexts"
            test.mkdir(parents=True)
            for name in ("alire.toml", "context_tests.gpr"):
                shutil.copy2(ROOT / "tests/contexts" / name, test)
            shutil.copytree(ROOT / "tests/contexts" / mode, test / mode)
            if edits:
                mutate(root, filename, edits)
            run(["alr", "-n", "build", "--", f"-XCONTEXT_TEST_MODE={mode}"], test, build_failure)
            if build_failure is None:
                run(["timeout", "30", f"./bin/context_{mode}"], test, runtime_failure)
            disposition = "compiler/linker rejection" if build_failure else "runtime rejection" if runtime_failure else "passed"
            print(f"PASS: context {mode}: {label}: {disposition}", flush=True)
            shutil.rmtree(root)


if __name__ == "__main__":
    # The runtime oracles deliberately abort at a rejected invariant.
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    control = ("unmodified control", None, (), None, None)
    qualify("abi", (control, *ABI_CASES))
    qualify("mock", (control, *((name, OWNER, edits, None, msg) for name, edits, msg in LIFETIME_CASES)))