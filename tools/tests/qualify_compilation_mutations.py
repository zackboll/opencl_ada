#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Separate compilation: only a specific rejection counts, normally at run time.

Wrong count declarations are instead rejected by one exact compiler diagnostic,
because a widened or signed count can reach C unchanged in a register.
"""

from collections import Counter
from pathlib import Path
import resource
import shutil
import subprocess
from tempfile import TemporaryDirectory

from mutation_commands import budgeted
from qualify_abi_mutations import ROOT, run
from qualify_context_mutations import mutate

RAW = "src/opencl-raw.ads"
BODY = "src/opencl-programs-compilation.adb"
OWNER = "src/opencl-programs.adb"
DRIVER = "tests/compilation/abi/compilation_abi.adb"

ORACLE = "tests/compilation/abi/compilation_oracle.c"
DECLARATIONS = "tests/compilation/abi/compilation_declarations.ads"
MOCK_DRIVER = "tests/compilation/mock/compilation_mock.adb"
KERNELS = "src/opencl-kernels.adb"
BINARIES = "src/opencl-programs-binaries.adb"
PINNED = "upstream/khronos/headers"

# Leave out the compile-time profile check, to reach the C oracle at run time.
UNCHECKED = ("with Compilation_Declarations;\npragma Unreferenced (Compilation_Declarations);\n", "")

# The fixture supplies decoy symbols. Even import mutants must build and run.
ABI = [
    ("wrong compile import", RAW, [('"clCompileProgram"', '"wrong_compile"')]),
    ("wrong link import", RAW, [('"clLinkProgram"', '"wrong_link"')]),
    # Pass a character pointer in place of a pointer to the first pointer slot.
    ("header name indirection", RAW, [("Header_Include_Names : access Source_Char_Pointer;",
                                       "Header_Include_Names : Source_Char_Pointer;")]),
]
# These change what the test driver supplies, never the binding. They show that
# the oracle checks values, not that a wrong declaration would be detected.
ABI_CONTROLS = [
    ("compile num_devices value", DRIVER, [("Program (ID (5)), 16#FEDCBA98#", "Program (ID (5)), 16#7EDCBA98#")]),
    ("cl_uint representation", DRIVER, [("C.unsigned_long_long (CL.UInt'Last)", "C.unsigned_long_long (CL.Int'Last)")]),
]

# (function and line of its profile, oracle diagnostic, parameter, driver call)
COMPILE, LINK = ("Compile_Program", 13), ("Link_Program", 24)
COUNTS = [
    (COMPILE, "compile num_devices value", "Num_Devices          : ", "Program (ID (5)), {}", "16#FEDCBA98#"),
    (COMPILE, "compile num_input_headers value", "Num_Input_Headers    : ",
     "{}, P (7)'Access, N (8)'Access", "16#81234567#"),
    (LINK, "link num_devices value", "Num_Devices        : ", "Context (ID (6)), {}", "16#FEDCBA98#"),
    (LINK, "link num_input_programs value", "Num_Input_Programs : ",
     "{}, P (7)'Access, null, System", "16#81234567#"),
]
# Narrower, wider, and the same width with the wrong signedness.
WRONG_COUNTS = ("Unsigned_16", "Unsigned_64", "Integer_32")


def defect(diagnostic, old, new, path=BODY):
    return diagnostic, path, [(old, new)]


def shared(diagnostic, declaration, old, new):
    """Give the two paired callers one buffer. It is never written, and the
    fixture compares addresses after its barrier and before reading contents."""
    return diagnostic, BODY, [
        ("   function Compile\n", f"""   function Lane return C.unsigned with Import, Convention => C, External_Name => "current_lane";
   function Paired return Boolean is (C."=" (Lane, 1) or else C."=" (Lane, 2));
   Common : aliased {declaration};
   function Compile\n"""),
        (old, new)]


PUBLISH = "      else\n         Owner.ID := ID;"
ADOPT = "            Owner.ID := ID;\n            Owner.Failed_Link := True;\n"
RELEASE = "            Code : constant CL.Int := CL.Release_Program (Owner.ID);\n         begin\n"
COMMON_DEVICES = "Native_Devices := [1 .. 2 => CL.Null_Device]"
COMMON_PROGRAMS = "Native_Programs := [1 .. 2 => CL.Null_Program]"
COMMON_TEXT = "constant C.char_array := [0 .. 7 => C.nul]"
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
    ("shared compile option storage", BODY, [
        ("   function Compile", '''   Shared : aliased C.char_array := C.To_C ("-DAA");
   function Compile'''),
        ("Bytes.Data (0)'Access), Headers'Length,", "Shared (0)'Access), Headers'Length,")]),
    defect("aggregate limit", "Size (H.Name'Length) + 1) then", "Size (H.Name'Length)) then"),
    defect("header limit", "Headers'Length > Budget.Max_Headers", "False"),
    defect("input limit", "Inputs'Length > Budget.Max_Inputs", "False"),
    shared("shared compile device storage", COMMON_DEVICES, "(Owner.ID, Devices'Length, IDs.Data (1)'Access,",
           "(Owner.ID, Devices'Length, (if Paired then Common (1)'Access else IDs.Data (1)'Access),"),
    shared("shared compile program storage", COMMON_PROGRAMS, "else Programs.Data (1)'Access)",
           "elsif Paired then Common (1)'Access else Programs.Data (1)'Access)"),
    shared("shared compile name slots", "Name_Array := [1 .. 2 => null]", "else Slots.Data (1)'Access)",
           "elsif Paired then Common (1)'Access else Slots.Data (1)'Access)"),
    shared("shared compile name bytes", COMMON_TEXT, "Slots.Data (J) := Text.Data (Next)'Unchecked_Access;",
           "Slots.Data (J) := (if Paired then Common (Size (4 * (J - 1)))'Unchecked_Access "
           "else Text.Data (Next)'Unchecked_Access);"),
    shared("shared link device storage", COMMON_DEVICES, "(Contexts.Borrow (On_Context), Devices'Length, IDs.Data (1)'Access,",
           "(Contexts.Borrow (On_Context), Devices'Length, (if Paired then Common (1)'Access else IDs.Data (1)'Access),"),
    shared("shared link program storage", COMMON_PROGRAMS, "Handles.Data (1)'Access, null,",
           "(if Paired then Common (1)'Access else Handles.Data (1)'Access), null,"),
    shared("shared link option storage", COMMON_TEXT, "else Bytes.Data (0)'Access), Inputs'Length,",
           "elsif Paired then Common (0)'Access else Bytes.Data (0)'Access), Inputs'Length,"),
    # The classification reviewed at edb9a3d: every non-null error is contradictory.
    defect("failed link classification", "else Code not in CL.Success | CL.Link_Program_Failure)",
           "else Code /= CL.Success)"),
    defect("failed link reference owned", ADOPT, "            null;\n"),
    defect("failed link identified", ADOPT, "            Owner.ID := ID;\n"),
    defect("contradictory adoption", "else Code not in CL.Success | CL.Link_Program_Failure)", "else False)"),
    defect("contradictory adoption", "or else (for some Item of Inputs => ID = Item.Source.ID)", ""),
    defect("failed link forwarded", " or else Item.Source.Failed_Link then", " then"),
    defect("failed link built", " or else Is_Failed_Link (Owner)", "", OWNER),
    defect("unexpected clCreateKernel", " or else Programs.Is_Failed_Link (On_Program)", "", KERNELS),
    defect("failed link state cleared", "            Owner.Failed_Link := False;\n", "", OWNER),
    defect("failed link identified", RELEASE, RELEASE + "            Owner.Failed_Link := False;\n", OWNER),
    defect("finalization release count", "      Close (Owner, Ignored);\n", "      Close (Owner, Ignored);\n" * 2, OWNER),
    defect("refused close keeps provenance", RELEASE, RELEASE + "            Owner.From_Source := False;\n", OWNER),
    defect("linked program as source target", "            Owner.From_Source := False;\n", "", OWNER),
    defect("imported program as source target", "               Owner.ID := Native;\n",
           "               Owner.ID := Native;\n               Owner.From_Source := True;\n", BINARIES),
    defect("partial coverage", "Present /= 0 and then Present /= Inputs'Length", "False"),
]


MOCK_CONTROLS = [
    # Without the explicit accounting, the refused finalization is a leak.
    defect("ownership balance", "      Abandon (Abandoned);\n", "", MOCK_DRIVER),
]


def prepare(root, edits):
    """Copy the tree and mutate it, but never the oracle or the pinned headers."""
    root.mkdir()
    for name in ("alire.toml", "opencl_ada.gpr"):
        shutil.copy2(ROOT / name, root)
    for name in ("src", PINNED, "tests/compilation"):
        shutil.copytree(ROOT / name, root / name, ignore=shutil.ignore_patterns("obj", "bin", "alire", "config"))
    for path, changes in edits:
        mutate(root, path, changes)
    for path in [ROOT / ORACLE, *(ROOT / PINNED).rglob("*.h")]:
        name = path.relative_to(ROOT)
        if (root / name).read_bytes() != path.read_bytes():
            raise RuntimeError(f"mutation changed the pinned oracle: {name}")
    return root / "tests/compilation"


def execute(root, mode, diagnostic, edits):
    test = prepare(root, edits)
    run(["alr", "-n", "build", "--", f"-XCOMPILATION_TEST_MODE={mode}"], test)
    result = subprocess.run([f"./bin/compilation_{mode}"], cwd=test, timeout=30, capture_output=True, text=True)
    if diagnostic:
        ok = result.returncode in (1, 42) and f"REJECT: {diagnostic}" in result.stderr.splitlines()
    else:
        ok = result.returncode == 0 and result.stdout.startswith("PASS: separate compilation")
    if not ok:
        raise RuntimeError(f"{mode} expected {diagnostic!r}, exit {result.returncode}: "
                           f"{result.stdout}{result.stderr}")
    shutil.rmtree(root)


def check_profiles(test, expected):
    """Compile only the profile restatement; accept exactly the expected errors."""
    result = subprocess.run(budgeted(["alr", "-n", "build", "--", "-XCOMPILATION_TEST_MODE=abi", "-u", "-c",
                                      Path(DECLARATIONS).name]), cwd=test, timeout=180, capture_output=True, text=True)
    output = result.stdout + result.stderr
    errors = [line.strip() for line in output.splitlines() if ": error: " in line]
    if errors != expected or (result.returncode == 0) != (not expected):
        raise RuntimeError(f"expected {expected}, exit {result.returncode}: {output}")


def reject_declaration(root, profile, parameter, wrong):
    function, line = profile
    change = [(parameter + "UInt;", f"{parameter}Interfaces.{wrong};")]
    test = prepare(root, [(RAW, change)])
    check_profiles(test, [f"{Path(DECLARATIONS).name}:{line}:04: error: no visible subprogram matches "
                          f'the specification for "{function}"'])
    # The same change to the restatement is accepted: nothing else differed.
    mutate(root, DECLARATIONS, [(parameter + "CL.UInt;", f"{parameter}Interfaces.{wrong};")])
    check_profiles(test, [])
    shutil.rmtree(root)


def main():
    totals = Counter()

    def done(kind, label):
        totals[kind] += 1
        print(f"PASS: compilation {kind}: {label}", flush=True)

    with TemporaryDirectory(prefix="opencl-compilation-") as directory:
        root = Path(directory) / "case"
        for mode, defects, controls in (("abi", ABI, ABI_CONTROLS), ("mock", MOCK, MOCK_CONTROLS)):
            execute(root, mode, None, [])
            done("unmodified control", mode)
            for kind, cases in (("production mutation", defects), ("fixture control", controls)):
                for diagnostic, path, edits in cases:
                    changes = [(path, edits)]
                    if diagnostic == "header name indirection":
                        changes += [(DRIVER, [UNCHECKED, ("N (8)'Access", "N (8)")]),
                                    (BODY, [("Slots.Data (1)'Access", "Slots.Data (1)")])]
                    execute(root, mode, diagnostic, changes)
                    done(kind, f"{mode}: {diagnostic}")

        check_profiles(prepare(root, []), [])
        shutil.rmtree(root)
        done("unmodified control", "declared profiles")
        for profile, diagnostic, parameter, call, value in COUNTS:
            name = diagnostic.removesuffix(" value")
            for wrong in WRONG_COUNTS:
                reject_declaration(root, profile, parameter, wrong)
                done("production mutation", f"declared {name} as {wrong}")
            # A truncated count also reaches C. The conversion only lets the
            # driver call the narrowed binding; the oracle is unchanged.
            execute(root, "abi", diagnostic, [
                (RAW, [(parameter + "UInt;", f"{parameter}Interfaces.Unsigned_16;")]),
                (DRIVER, [UNCHECKED, (call.format(value), call.format(f"Interfaces.Unsigned_16'Mod ({value})"))])])
            done("production mutation", f"narrowed {name} at run time")
    print(f"PASS: {totals.total()} compilation cases: {totals['production mutation']} production mutations, "
          f"{totals['fixture control']} fixture controls, {totals['unmodified control']} unmodified controls")


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    main()
