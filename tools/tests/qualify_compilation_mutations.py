#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Separate compilation: only a specific, normal runtime rejection counts."""

from pathlib import Path
import resource
import shutil
import subprocess
from tempfile import TemporaryDirectory

from qualify_abi_mutations import ROOT, run
from qualify_context_mutations import mutate

RAW = "src/opencl-raw.ads"
BODY = "src/opencl-programs-compilation.adb"
OWNER = "src/opencl-programs.adb"
DRIVER = "tests/compilation/abi/compilation_abi.adb"

# The fixture supplies decoy symbols. Even import mutants must build and run.
ABI = [
    ("wrong compile import", RAW, [('"clCompileProgram"', '"wrong_compile"')]),
    ("wrong link import", RAW, [('"clLinkProgram"', '"wrong_link"')]),
    ("native count widths", DRIVER, [("16#FEDCBA98#, D (3)'Access, null,\n                               16#81234567#",
                                      "16#7EDCBA98#, D (3)'Access, null,\n                               16#81234567#")]),
    # Pass a character pointer in place of a pointer to the first pointer slot.
    ("header name indirection", RAW, [("Header_Include_Names : access Source_Char_Pointer;",
                                       "Header_Include_Names : Source_Char_Pointer;")]),
]


def defect(diagnostic, old, new, path=BODY):
    return diagnostic, path, [(old, new)]


PUBLISH = "         Owner.ID := ID;"
MEMBER = "not Member (Item, Available.Value)"
MOCK = [
    defect("independent linker availability", "CL.Device_Linker_Available", "CL.Device_Compiler_Available",
           "src/opencl-discovery-devices.adb"),
    defect("device identity", "for Item of Devices => Views.Borrow (Item)",
           "for Item of Devices => Views.Borrow (Devices (Devices'First))"),
    defect("target identity", "(Owner.ID, Devices'Length, IDs.Data", "(CL.Null_Program, Devices'Length, IDs.Data"),
    defect("link input order", "for Item of Inputs => Item.Source.ID",
           "for I in 1 .. Inputs'Length => Inputs (Inputs'Last - (I - 1)).Source.ID"),
    defect("header program order", "Programs.Data (J) := Headers (I).Source.ID;",
           "Programs.Data (Headers'Length + 1 - J) := Headers (I).Source.ID;"),
    defect("first header name", "Slots.Data (J) := Text.Data", "Slots.Data (Headers'Length + 1 - J) := Text.Data"),
    defect("string terminator", "Text.Data (Next) := C.nul;", "Text.Data (Next) := C.To_C ('X');"),
    defect("string terminator", "Bytes.Data (Length) := C.nul;", "Bytes.Data (Length) := C.To_C ('X');"),
    defect("zero header representation", "Bytes.Data (0)'Access), Headers'Length,",
           "Bytes.Data (0)'Access), CL.UInt'Max (1, Headers'Length),"),
    defect("compiler failure status", "R.Success else R.Runtime_Failure), (True, Code)",
           "R.Success else R.Success), (True, Code)"),
    defect("linker failure status", "Result := (R.Runtime_Failure, (True, Code));",
           "Result := (R.Success, (True, Code));"),
    defect("foreign header admitted", "Same_Context (H.Source.all, Parent.Value, Budget.Build.Information)", "OK"),
    defect("foreign input admitted", "Same_Context (Item.Source.all, Parent, Budget)", "OK"),
    ("descendant admitted", BODY, [
        ("   function Selection", """   function Parent_Admitted (Item : Discovery.Device; List : DD.Device_List) return Boolean is
      Parent : aliased CL.Device_ID := CL.Null_Device;
      Size_Ret : aliased Size;
   begin
      return CL.Get_Device_Info (Views.Borrow (Item), 16#1042#, CL.Device_ID'Object_Size / 8,
                                 Parent'Address, Size_Ret'Access) = CL.Success
        and then Member (Views.View (Parent), List);
   end Parent_Admitted;

   function Selection"""),
        (MEMBER, MEMBER + " and then not Parent_Admitted (Item, Available.Value)")]),
    ("executable selection", BODY, [
        ("Validate (Devices, Options, Output, Budget.Build, Left, Length);",
         "Validate (Devices, Options, Library, Budget.Build, Left, Length);"),
        ("Prepare (Devices, Options, Output, Length, IDs, Bytes);",
         "Prepare (Devices, Options, Library, Length, IDs, Bytes);")]),
    defect("library selection", "Put (Bytes.Data.all, Next, Flag);",
           'Put (Bytes.Data.all, Next, "-create-librarY");'),
    defect("contradictory adoption", "--  An ambiguous handle is neither published nor released.", "Owner.ID := ID;"),
    defect("unowned release", "--  An ambiguous handle is neither published nor released.",
           "if CL.Release_Program (ID) = CL.Success then null; end if;"),
    defect("premature program release", PUBLISH, PUBLISH + "\n         if CL.Release_Program (ID) = CL.Success then null; end if;"),
    defect("duplicate program release", "Owner.ID := CL.Null_Program;",
           "if CL.Release_Program (Owner.ID) = CL.Success then null; end if; Owner.ID := CL.Null_Program;", OWNER),
    defect("unexpected clRetainProgram", PUBLISH, PUBLISH + "\n         if CL.Retain_Program (ID) = CL.Success then null; end if;"),
    ("shared option storage", BODY, [
        ("   function Compile", '''   Shared : aliased C.char_array := C.To_C ("-DAA");
   function Compile'''),
        ("Bytes.Data (0)'Access), Headers'Length,", "Shared (0)'Access), Headers'Length,")]),
    defect("aggregate limit", "Size (H.Name'Length) + 1) then", "Size (H.Name'Length)) then"),
    defect("header limit", "Headers'Length > Budget.Max_Headers", "False"),
    defect("input limit", "Inputs'Length > Budget.Max_Inputs", "False"),
    defect("partial coverage", "Present /= 0 and then Present /= Inputs'Length", "False"),
]


def qualify(mode, cases):
    with TemporaryDirectory(prefix="opencl-compilation-") as directory:
        for i, (diagnostic, path, edits) in enumerate([(None, None, []), *cases]):
            root = Path(directory) / str(i)
            root.mkdir()
            for name in ("alire.toml", "opencl_ada.gpr"):
                shutil.copy2(ROOT / name, root)
            for name in ("src", "upstream/khronos/headers", "tests/compilation"):
                shutil.copytree(ROOT / name, root / name,
                                ignore=shutil.ignore_patterns("obj", "bin", "alire", "config"))
            if path:
                mutate(root, path, edits)
            if diagnostic == "header name indirection":
                mutate(root, DRIVER, [("N (8)'Access", "N (8)")])
                mutate(root, BODY, [("Slots.Data (1)'Access", "Slots.Data (1)")])
            test = root / "tests/compilation"
            run(["alr", "-n", "build", "--", f"-XCOMPILATION_TEST_MODE={mode}"], test)
            result = subprocess.run([f"./bin/compilation_{mode}"], cwd=test, timeout=30,
                                    capture_output=True, text=True)
            if diagnostic:
                ok = result.returncode in (1, 42) and f"REJECT: {diagnostic}" in result.stderr.splitlines()
            else:
                ok = result.returncode == 0 and result.stdout.startswith("PASS: separate compilation")
            if not ok:
                raise RuntimeError(f"{mode} expected {diagnostic!r}, exit {result.returncode}: "
                                   f"{result.stdout}{result.stderr}")
            print(f"PASS: compilation {mode}: {diagnostic or 'unmodified control'}", flush=True)
            shutil.rmtree(root)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    qualify("abi", ABI)
    qualify("mock", MOCK)
    print(f"PASS: {2 + len(ABI) + len(MOCK)} compilation mutation/control cases")
