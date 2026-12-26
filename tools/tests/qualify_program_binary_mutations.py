#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""OPENCL-022 negative controls: each defect must reach its intended diagnostic.

Edits are applied to disposable copies, never the checkout. ABI defects are
judged by the independent pinned-header C oracle (program_binary_oracle.c) or
the linker; behavior defects by the strict native model
(program_binary_fixture.c) with its call and reference ledgers and by the
expected bytes held in the Ada scenarios. Each mode starts with an unmodified
control, which must pass. A build failure counts only for the deliberate linker
cases; a timeout or any other diagnostic does not count as detection.
"""

from collections import Counter
from pathlib import Path
import re
import resource
import shutil
from tempfile import TemporaryDirectory

from qualify_abi_mutations import ROOT, run
from qualify_context_mutations import mutate

RAW = "src/opencl-raw.ads"
BODY = "src/opencl-programs-binaries.adb"


def case(category, label, diagnostic, *edits, path=BODY, link=False):
    return category, label, diagnostic, ((path, edits),), link


def abi(label, diagnostic, old, new, *, link=False):
    return case("incorrect ABI representation", label, diagnostic, (old, new), path=RAW, link=link)


ABI_CASES = (
    abi("creation symbol renamed", "undefined reference.*clCreateProgramWithBinaryWrong",
        '"clCreateProgramWithBinary"', '"clCreateProgramWithBinaryWrong"', link=True),
    abi("lengths and binaries exchanged", "native length array",
        "Lengths       : access constant Size_T;\n      Binaries      : access Binary_Byte_Pointer;",
        "Binaries      : access Binary_Byte_Pointer;\n      Lengths       : access constant Size_T;"),
    abi("binary size selector", "program binary selectors",
        "Program_Binary_Sizes : constant Program_Info := 16#1165#;",
        "Program_Binary_Sizes : constant Program_Info := 16#1164#;"),
    abi("binary retrieval selector", "program binary selectors",
        "Program_Binaries : constant Program_Info := 16#1166#;",
        "Program_Binaries : constant Program_Info := 16#1167#;"),
    abi("library binary type value", "binary type constants",
        "Program_Binary_Type_Library : constant Program_Binary_Type := 16#2#;",
        "Program_Binary_Type_Library : constant Program_Binary_Type := 16#3#;"),
    abi("64-bit binary type", "binary type layout",
        "type Program_Binary_Type is new Interfaces.Unsigned_32;",
        "type Program_Binary_Type is new Interfaces.Unsigned_64;"),
)

SIZE_TEST = "(for some Size of Values => Size = Unreported)"
SLOT = "Slots (Index) := Held (Index).Data (0)'Address;"
AGAIN = "Again.Data := new Native_Bytes'(0 .. Before (Selected) - 1 => 16#FF#);"
STORE = "Bytes.Data (Index) := C.unsigned_char (Byte);"
PUBLISH = "               Owner.ID := Native;\n"
RELEASE = "               Released : constant CL.Int := CL.Release_Program (Native);\n"
CALL_END = "            Errcode_Ret => Code'Access);\n"
MEMBER = ("         elsif Position (Devices.Value, ID) = 0 then\n            return;\n"
          "         end if;\n      end;\n")
TARGET = "Target : Integer := Into'First;"
SIZE_FAILURE = ("return (Kind => R.Runtime_Failure, Status => (True, Code));\n"
                "      elsif Written /= Bytes or else " + SIZE_TEST)
FILL_FAILURE = ("return (Kind => R.Runtime_Failure, Status => (True, Code));\n"
                "      elsif Written /= Bytes or else Sent /= Slots")
LIMIT = "CL.Size_T'Min (Budget.Max_Binary_Bytes, Budget.Max_Total_Bytes)"
ITEM_SIZE = "return (Kind => R.Success, Status => <>, Value => Item.Size);"
SIZE_ENTRY = ("   begin\n      if not Is_Open (Owner) or else ID = CL.Null_Device then\n"
              "         return Sizes.Failed")
SIZE_MEMBER = ("            return Sizes.Failed (R.Invalid_Argument);\n"
               "         end if;\n")
CONFIRM = ("         --  A second agreeing read before acting on the snapshot.\n"
           "         Revalidate;\n")
BETWEEN = ("            --  Never repeat a retrieval into buffers that no longer match.\n"
           "            Revalidate;\n"
           "            if not Holds then\n"
           "               return;\n"
           "            end if;\n")

BEHAVIOR = (
    case("incorrect native size handling", "short size array accepted", "short size count: state",
         ("elsif Written /= Bytes or else " + SIZE_TEST, "elsif Written > Bytes or else " + SIZE_TEST)),
    case("incorrect native size handling", "unwritten size accepted", "unwritten first size: state",
         (SIZE_TEST, "False")),
    case("incorrect native size handling", "32-bit size elements", "size array shape",
         ("Size_Width : constant CL.Size_T := CL.Size_T'Size / System.Storage_Unit;",
          "Size_Width : constant CL.Size_T := 4;")),
    case("incorrect native size handling", "reported size narrowed", "full-width size",
         ("(Devices.Value (Index), Values (Index))", "(Devices.Value (Index), Values (Index) mod 2 ** 32)")),
    case("incorrect native size handling", "changed sizes ignored", "retrieval into an abandoned snapshot",
         ("Changed := After /= Before;", "Changed := After'Length /= Before'Length;")),
    case("incorrect device association", "size taken from the first device", "selected size",
         (ITEM_SIZE, "return (Kind => R.Success, Status => <>, Value => List.Value (1).Size);")),
    case("incorrect device association", "size list reversed", "per-device sizes",
         ("(Devices.Value (Index), Values (Index))",
          "(Devices.Value (Index), Values (Devices.Length - Index + 1))")),
    case("incorrect device association", "export takes the first device", "export A: length",
         ("Selected := Position (Devices.Value, ID);",
          "Selected := Natural'Min (1, Position (Devices.Value, ID));")),
    case("incorrect device association", "device reorder ignored", "reorder of equal sizes: exact bytes",
         ("/= Views.Borrow (Devices (Index)));", "/= Views.Borrow (Current.Value (Index)));")),
    case("inconsistent metadata snapshot", "size list not confirmed", "sizes after reorder: device order",
         ("if not Changed then\n                  if State.Kind /= R.Success then",
          "if True then\n                  if State.Kind /= R.Success then")),
    case("inconsistent metadata snapshot", "stale count reported as failure", "sizes after a device left: outcome",
         ("if Current.Kind = R.Success then\n            Changed",
          "if Current.Kind = R.Success and then State.Kind = R.Success then\n            Changed")),
    case("inconsistent metadata snapshot", "size matched by earlier position", "size after reorder",
         (SIZE_ENTRY, "      Earlier : Natural := 0;\n" + SIZE_ENTRY),
         (SIZE_MEMBER, SIZE_MEMBER + "         Earlier := Position (Devices.Value, ID);\n"),
         (ITEM_SIZE, ITEM_SIZE.replace("Item.Size", "List.Value (Earlier).Size"))),
    case("inconsistent metadata snapshot", "size attempt limit exceeded", "size list attempt bound",
         ("for Try in 1 .. Budget.Max_Attempts loop", "for Try in 1 .. Budget.Max_Attempts + 1 loop")),
    case("inconsistent metadata snapshot", "recheck status dropped", "device list recheck status: outcome",
         ("elsif State.Kind = R.Success then\n            State := (Kind => Current.Kind",
          "elsif False then\n            State := (Kind => Current.Kind")),
    case("inconsistent metadata snapshot", "unavailability not confirmed",
         "transient zero size: state BINARY_UNAVAILABLE",
         (CONFIRM, "         if Before (Selected) = 0 then\n"
                   "            Result := (State => Binary_Unavailable, Outcome => State, Length => 0);\n"
                   "            return;\n"
                   "         end if;\n" + CONFIRM)),
    case("inconsistent metadata snapshot", "no recheck between retrievals", "retrievals around size change 3",
         (BETWEEN, "")),
    case("inconsistent metadata snapshot", "order not rechecked between retrievals",
         "retrieval against stale metadata",
         (BETWEEN, "            State := Read_Sizes (Owner, After);\n"
                   "            if State.Kind = R.Success and then After /= Before then\n"
                   "               Changed := True;\n"
                   "               return;\n"
                   "            end if;\n")),
    case("incorrect pointer-array layout", "only the selected destination",
         "null destination for an available binary",
         ("if Before (Index) /= 0 then", "if Before (Index) /= 0 and then Index = Selected then")),
    case("incorrect pointer-array layout", "shared destinations", "aliased destinations",
         (AGAIN, AGAIN + "\n         Slots := [for Index in Slots'Range =>\n"
                 "                     (if Slots (Index) = System.Null_Address then System.Null_Address\n"
                 "                      else Held (Selected).Data (0)'Address)];")),
    case("incorrect pointer-array layout", "32-bit pointer elements", "binary pointer array shape",
         ("Slot_Width : constant CL.Size_T := System.Address'Size / System.Storage_Unit;",
          "Slot_Width : constant CL.Size_T := 4;")),
    case("ignored native binary status", "rejected binary published", "success with rejected binary: state",
         ("if Native /= CL.Null_Program and then Status = CL.Success then",
          "if Native /= CL.Null_Program then")),
    case("ignored native binary status", "binary status not reported", "success: binary status",
         ("Result.Binary_Status := (True, Status);", "null;")),
    case("ignored native binary status", "rejection known only per device", "status-only rejection: state",
         ("if Code = CL.Invalid_Binary or else Status = CL.Invalid_Binary then",
          "if Code = CL.Invalid_Binary then")),
    case("ignored native creation status", "publication follows the handle", "rejected with handle: state",
         ("elsif Code = CL.Success then", "elsif Native /= CL.Null_Program then")),
    case("ignored native creation status", "unwritten status accepted",
         "unwritten creation status with handle: state",
         ("if Code = Unwritten then", "if False and then Code = Unwritten then")),
    case("lost binary bytes", "embedded zeros rewritten on import", "creation bytes",
         (STORE, "Bytes.Data (Index) := C.unsigned_char (if Byte in 0 then 1 else Byte);")),
    case("lost binary bytes", "import shifted by one byte", "creation bytes",
         ("Slot := Bytes.Data (0)'Unchecked_Access;", "Slot := Bytes.Data (1)'Unchecked_Access;")),
    case("lost binary bytes", "export stops at a zero byte", "export A: exact bytes",
         ("               Into (Target) := Buffers.Byte (Again.Data (Offset));\n",
          "               exit when Again.Data (Offset) in 0;\n"
          "               Into (Target) := Buffers.Byte (Again.Data (Offset));\n")),
    case("lost binary bytes", "final byte not reported", "export A: length",
         ("Length => Natural (Before (Selected)));", "Length => Natural (Before (Selected)) - 1);")),
    case("lost binary bytes", "unwritten bytes not verified", "truncated binary: state",
         ("elsif Again.Data.all /= Held (Selected).Data.all then",
          "elsif False and then Again.Data.all /= Held (Selected).Data.all then")),
    case("lost binary bytes", "identical prefills hide truncation", "truncated binary: state",
         (AGAIN, AGAIN.replace("16#FF#", "0"))),
    case("incorrect output bounds", "off-by-one destination", "export A: exact bytes",
         (TARGET, "Target : Integer := Into'First + 1;")),
    case("incorrect output bounds", "assumed one-based destination", "export A: export raised",
         (TARGET, "Target : Integer := 1;")),
    case("incorrect output bounds", "capacity not checked", "destination one byte short: export raised",
         ("or else Interfaces.Unsigned_64 (Before (Selected)) > Interfaces.Unsigned_64 (Into'Length)\n", "\n")),
    case("partial publication", "destination written before verification", "destination written on failure",
         (AGAIN, AGAIN + "\n         Into (Into'First) := Buffers.Byte (Before (Selected) mod 7);")),
    case("missing allocation limit", "per-binary export limit", "per-binary limit: state",
         ("Fits (Interfaces.Unsigned_64 (Size), Budget.Max_Binary_Bytes)",
          "Fits (Interfaces.Unsigned_64 (Size), CL.Size_T'Last)")),
    case("missing allocation limit", "aggregate export limit", "aggregate without verification copy: state",
         (" or else Size > Remaining then", " then")),
    case("missing allocation limit", "verification copy not counted", "aggregate limit: state",
         ("if Before (Selected) > Remaining\n", "if False\n")),
    case("missing allocation limit", "per-binary import limit", "unexpected binary creation",
         (LIMIT, "Budget.Max_Total_Bytes")),
    case("missing allocation limit", "total import limit", "unexpected binary creation",
         (LIMIT, "Budget.Max_Binary_Bytes")),
    case("missing allocation limit", "attempt limit exceeded", "single attempt: state",
         ("for Try in 1 .. Budget.Information.Max_Attempts loop",
          "for Try in 1 .. Budget.Information.Max_Attempts + 1 loop")),
    case("incorrect device membership", "import skips membership", "unexpected binary creation",
         (MEMBER, "         end if;\n      end;\n")),
    case("incorrect device membership", "type query skips membership", "build information device",
         ("elsif Position (Devices.Value, ID) = 0 then\n            return Binary_Types.Failed",
          "elsif False then\n            return Binary_Types.Failed")),
    case("premature owner assignment", "owner assigned before validation", "rejected with handle: ownership",
         (CALL_END, CALL_END + "         Owner.ID := Native;\n")),
    case("missing native release", "failed creation keeps its reference", "rejected with handle: release count",
         (RELEASE, "               Released : constant CL.Int := CL.Success;\n")),
    case("missing native release", "contradiction keeps its reference",
         "success with rejected binary: release count",
         ("if Native /= CL.Null_Program then\n            declare",
          "if Native /= CL.Null_Program and then Result.State /= Contradictory_Response then\n            declare")),
    case("missing native release", "cleanup status dropped", "rejected with handle: cleanup: native status",
         ("Status => (True, Released));", "Status => (Present => False));")),
    case("duplicate native release", "reference released twice", "program released twice",
         (RELEASE, RELEASE + "               Again : constant CL.Int := CL.Release_Program (Native);\n")),
    case("duplicate native release", "published reference released", "success: release count",
         (PUBLISH, PUBLISH + "               Result.Cleanup.Status :=\n"
                             "                 (True, CL.Release_Program (Native));\n")),
    case("duplicate native release", "refused cleanup retried", "refused cleanup status",
         (RELEASE, "               Refused : constant CL.Int := CL.Release_Program (Native);\n"
                   "               Released : constant CL.Int :=\n"
                   "                 (if Refused = CL.Success then Refused else CL.Release_Program (Native));\n")),
    case("incorrect unavailable handling", "unavailable reported as exported", "unavailable binary: state",
         ("State => Binary_Unavailable, Outcome => State", "State => Exported, Outcome => State")),
    case("incorrect unavailable handling", "destination for a missing binary",
         "destination for an unavailable binary",
         ("if Before (Index) /= 0 then", "if True then"),
         ("new Native_Bytes'(0 .. Before (Index) - 1 => 0);",
          "new Native_Bytes'(0 .. CL.Size_T'Max (Before (Index), 1) - 1 => 0);")),
    case("incorrect error propagation", "size status translated", "size status: native status",
         (SIZE_FAILURE, SIZE_FAILURE.replace("(True, Code)", "(True, CL.Invalid_Value)"))),
    case("incorrect error propagation", "retrieval failure swallowed", "first fill status: outcome INCONSISTENT_RESPONSE",
         (FILL_FAILURE, FILL_FAILURE.replace("Kind => R.Runtime_Failure, Status => (True, Code)",
                                             "Kind => R.Success, Status => <>"))),
    case("incorrect error propagation", "creation status translated", "status-only rejection: native status",
         ("Result.Outcome := (Kind => R.Runtime_Failure, Status => (True, Code));",
          "Result.Outcome := (Kind => R.Runtime_Failure, Status => (True, CL.Invalid_Binary));")),
    case("incorrect error propagation", "membership status dropped", "membership status: native status",
         ("Result.Outcome := (Kind => Devices.Kind, Status => Devices.Status);",
          "Result.Outcome := (Kind => Devices.Kind, Status => <>);")),
    case("incorrect error propagation", "export metadata status dropped", "device count status: native status",
         ("Query_Failed ((Kind => Devices.Kind, Status => Devices.Status));",
          "Query_Failed ((Kind => Devices.Kind, Status => <>));")),
    case("incorrect error propagation", "type query status dropped", "type status: native status",
         ("return Binary_Types.Failed (Reply.Kind, Reply.Status);",
          "return Binary_Types.Failed (Reply.Kind);")),
    case("incorrect type interpretation", "library reported as object", "binary type 2",
         ("when CL.Program_Binary_Type_Library         => Library,",
          "when CL.Program_Binary_Type_Library         => Compiled_Object,")),
)


def qualify(mode, cases, counts):
    control = ("unmodified control", f"{mode} unmodified", None, (), False)
    with TemporaryDirectory(prefix=f"opencl-program-binary-{mode}-") as directory:
        for index, (category, label, diagnostic, edits, link) in enumerate((control, *cases)):
            root = Path(directory) / str(index)
            root.mkdir()
            for name in ("alire.toml", "opencl_ada.gpr"):
                shutil.copy2(ROOT / name, root)
            shutil.copytree(ROOT / "src", root / "src")
            shutil.copytree(ROOT / "upstream/khronos/headers", root / "upstream/khronos/headers")
            test = root / "tests/program_binaries"
            test.mkdir(parents=True)
            for name in ("alire.toml", "program_binary_tests.gpr"):
                shutil.copy2(ROOT / "tests/program_binaries" / name, test)
            shutil.copytree(ROOT / "tests/program_binaries" / mode, test / mode)
            for path, changes in edits:
                mutate(root, path, changes)
            run(["alr", "-n", "build", "--", f"-XPROGRAM_BINARY_TEST_MODE={mode}"], test,
                diagnostic if link else None)
            if not link:
                run(["timeout", "60", f"./bin/program_binary_{mode}"], test,
                    diagnostic if diagnostic is None else re.escape(diagnostic))
            print(f"PASS: program binary {mode}: {label}: " +
                  ("linker rejection" if link else "intended runtime rejection" if diagnostic else "unmodified passed"),
                  flush=True)
            counts[category] += 1
            shutil.rmtree(root)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    totals = Counter()
    qualify("abi", ABI_CASES, totals)
    qualify("mock", BEHAVIOR, totals)
    for name, count in sorted(totals.items()):
        print(f"  {count:3} {name}")
    print(f"PASS: {sum(totals.values())} program binary mutation/control cases")
