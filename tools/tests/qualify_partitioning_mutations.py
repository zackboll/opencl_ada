#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""OPENCL-021 negative controls: each defect must reach its intended diagnostic.

Edits are applied to disposable copies, never the checkout. ABI defects are
judged by the independent pinned-header C oracle (partitioning_oracle.c), the
linker or, for a narrowed word, the compiler; behavior defects by the strict
native model (partitioning_fixture.c) and its exact ledgers. Each mode starts
with an unmodified control, which must pass. A build failure counts only for
the deliberate linker and compiler cases, and only with exactly their errors.
Oracles run directly under a deadline: a timeout, signal, failed launch, other
exit code or any additional or different diagnostic is never a detection.
"""

from collections import Counter
import re
import resource
import shutil
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

from mutation_commands import budgeted
from qualify_abi_mutations import ROOT
from qualify_context_mutations import mutate

RAW = "src/opencl-raw.ads"
BODY = "src/opencl-devices-partitioning.adb"
QUERIES = "src/opencl-discovery-devices.adb"
DRIVER = "tests/partitioning/mock/partitioning_mock.adb"

EQUAL_LIST = "[CL.Device_Partition_Equally, Word (Units_Per_Device), 0];"
COUNT_WORD = "List.Data (I + 1) := Word (Counts (Counts'First + (I - 1)));"
LIST_END = "List.Data (Length + 2) := CL.Device_Partition_By_Counts_List_End;"
FRAMING = "      Framing : constant := 3;\n"
LAST_WORD = "         List.Data (Length + 3) := 0;\n"
AFFINITY_SCHEME = "[CL.Device_Partition_By_Affinity_Domain,"
DOMAIN_WORD = "CL.Device_Partition_Property (Domain), 0];"
SCHEME_CHECK = "elsif not (for some Item of Schemes.Value => Item = Scheme) then"
MAXIMUM_CHECK = "elsif Total > Units or else Requested > Maximum then"
EQUAL_COUNT = "        or else (Scheme = DD.Equally and then D.Count (Count) > Units / Total)\n"
QUERIED_COUNT = "        or else (Requested /= 0 and then D.Count (Count) /= Requested)\n"
RETURNED_COUNT = "        or else (Requested /= 0 and then D.Count (Returned) /= Requested)\n"
BOUNDS = ("      elsif Interfaces.Unsigned_64 (Count) > Interfaces.Unsigned_64 (Budget.Max_Sub_Devices)\n"
          "        or else D.Native_Size (Count) > Budget.Max_List_Bytes / Handle_Bytes\n      then\n")
CREATE = "(Source, List (List'First)'Access, Count, Items.IDs (1)'Access, Returned'Access);"
CREATE_FAILURE = "      if Code /= CL.Success then\n         --  An identity written with an error"
HOLD = "         for I in 1 .. Positive (Returned) loop\n"
PUBLISH = "         Owner.Items := Items;\n         Owner.Length := Positive (Returned);\n"
UNIQUE = "              or else (for some J in IDs'First .. I - 1 => IDs (J) = IDs (I))\n"
BEYOND = "         elsif IDs (I) /= CL.Null_Device then\n"
RETAIN = "      Code := CL.Retain_Device (Source);\n"
RETAIN_STORAGE = "      Items := new Block (Capacity => 1);\n      Items.IDs := [others => Source];\n      Items.Held := [others => False];\n"
RELEASE = "            Code := CL.Release_Device (Owner.Items.IDs (I));\n"
COMMIT = ("            if Code = CL.Success then\n               Owner.Items.Held (I) := False;\n"
          "            elsif Result.Kind = R.Success then\n")
REPORT = ("               Result := (Kind => R.Runtime_Failure, Status => (True, Code));\n"
          "            end if;\n         end if;\n      end loop;\n")
BORROW = "      return Views.View (Owner.Items.IDs (Index));\n"
BORROW_ALL = "Result (Next) := Views.View (Owner.Items.IDs (I));"
FINAL = "      Close (Owner, Ignored);\n      --  One pass only"


def case(category, label, diagnostic, *changes, build=None, path=BODY):
    return category, label, diagnostic, ((path, changes),), build


def query(category, label, diagnostic, *changes):
    return case(category, label, diagnostic, *changes, path=QUERIES)


def abi(category, label, diagnostic, old, new):
    return case(category, label, diagnostic, (old, new), path=RAW)


WORD = "type Device_Partition_Property is new Intptr_T;"
MASK = "type Device_Affinity_Domain is new Interfaces.Unsigned_64;"
ABI_CASES = (
    *(case("incorrect native symbol", f"{symbol} renamed", f"{symbol}Wrong",
           (f'External_Name => "{symbol}"', f'External_Name => "{symbol}Wrong"'), build="link", path=RAW)
      for symbol in ("clCreateSubDevices", "clRetainDevice", "clReleaseDevice")),
    abi("wrong signedness", "unsigned partition word", "signed partition word",
        WORD, "type Device_Partition_Property is new Interfaces.Unsigned_64;"),
    abi("wrong signedness", "signed affinity mask", "unsigned 64-bit affinity mask",
        MASK, "type Device_Affinity_Domain is new Interfaces.Integer_64;"),
    abi("incorrect ABI representation", "32-bit affinity mask", "unsigned 64-bit affinity mask",
        MASK, "type Device_Affinity_Domain is new Interfaces.Unsigned_32;"),
    case("incorrect ABI representation", "32-bit partition word",
         ('value not in range of type "Device_Partition_Property" defined at opencl-raw.ads:LINE',
          "static expression fails Constraint_Check"),
         (WORD, "type Device_Partition_Property is new Interfaces.Integer_32;"), build="compile", path=RAW),
    abi("incorrect constant", "equal scheme", "pinned partitioning constant 6",
        "Device_Partition_Equally : constant Device_Partition_Property := 16#1086#;",
        "Device_Partition_Equally : constant Device_Partition_Property := 16#1087#;"),
    abi("incorrect constant", "count-list terminator", "pinned partitioning constant 8",
        "Device_Partition_By_Counts_List_End : constant Device_Partition_Property := 16#0#;",
        "Device_Partition_By_Counts_List_End : constant Device_Partition_Property := 16#1#;"),
    abi("incorrect constant", "partition type selector", "pinned partitioning constant 4",
        "Device_Partition_Type : constant Device_Info := 16#1046#;",
        "Device_Partition_Type : constant Device_Info := 16#1047#;"),
    abi("incorrect constant", "next-partitionable bit", "pinned partitioning constant 15",
        "Device_Affinity_Next_Partitionable : constant Device_Affinity_Domain := 16#20#;",
        "Device_Affinity_Next_Partitionable : constant Device_Affinity_Domain := 16#40#;"),
)

LISTS = "malformed property list"
COUNTS = "truncated or unchecked count"
IDENTITY = "wrong identity"
EARLY = "premature release"
TWICE = "duplicate release"
DEBT = "lost cleanup obligation"
CHECKS = "missing validation"
STATUS = "lost native status"

MOCK_CASES = (
    case(LISTS, "equal list unterminated", "missing property-list terminator",
         (EQUAL_LIST, EQUAL_LIST.replace(", 0];", ", 1];"))),
    case(LISTS, "count list unterminated", "property list shorter than its terminators",
         (LIST_END, LIST_END.replace("CL.Device_Partition_By_Counts_List_End", "1"))),
    case(LISTS, "single terminator for by-counts", "property list shorter than its terminators",
         (FRAMING, FRAMING.replace("3", "2")), (LAST_WORD, "")),
    case(LISTS, "counts reversed", "native ledger: both terminators",
         (COUNT_WORD, COUNT_WORD.replace("Counts'First + (I - 1)", "Counts'Last - (I - 1)"))),
    case(LISTS, "affinity list with the equal scheme", "native ledger: affinity list",
         (AFFINITY_SCHEME, "[CL.Device_Partition_Equally,")),
    case(LISTS, "requested domain replaced", "native ledger: affinity list", (DOMAIN_WORD, "1, 0];")),
    query(LISTS, "missing terminator accepted", "missing terminator",
          ("      elsif Reply.Length < 2 or else Reply.Value (Reply.Length) /= 0\n"
           "        or else not Well_Formed (Reply.Value)\n      then\n", "      elsif False then\n")),
    query(LISTS, "interior zero accepted", "interior zero",
          ("if (for some Index in 1 .. Length => Reply.Value (Index) = 0) then", "if False then")),
    query(LISTS, "short fill accepted", "unwritten byte count",
          ("Budget.Max_Attempts, Exact_Bytes => True);", "Budget.Max_Attempts);")),
    query(LISTS, "unknown affinity bits dropped", "all affinity bits preserved",
          ("Value => Affinity_Domain (Value.Value));", "Value => Affinity_Domain (Value.Value) and 63);")),

    case(COUNTS, "output array shorter than the count", "equal partition: stage CREATION",
         (CREATE, CREATE.replace("Count, Items", "Count - 1, Items"))),
    case(COUNTS, "truncated count query accepted", "truncated count: stage CREATION", (QUERIED_COUNT, "")),
    case(COUNTS, "truncated reply accepted", "truncated by-counts reply: stage CREATED", (RETURNED_COUNT, "")),
    case(COUNTS, "queried count owned instead of returned", "own exactly the returned count",
         (HOLD, "         for I in Items.Held'Range loop\n"),
         (PUBLISH, PUBLISH.replace("Positive (Returned)", "Positive (Count)"))),
    case(COUNTS, "impossible equal count accepted", "more than the units allow: stage CREATED",
         (EQUAL_COUNT, "")),

    case(IDENTITY, "borrow returns the first identity", "identities in runtime order",
         (BORROW, BORROW.replace("IDs (Index)", "IDs (1)"))),
    case(IDENTITY, "borrow all reverses the order", "all identities in order",
         (BORROW_ALL, BORROW_ALL.replace("IDs (I)", "IDs (Owner.Length + 1 - I)"))),
    query(IDENTITY, "device reported as its own parent", "parent identity",
          ("Value => (Is_Root => False, Parent => Wrap (Reply.Value)));",
           "Value => (Is_Root => False, Parent => Item));")),
    query(IDENTITY, "unwritten parent accepted", "unwritten parent",
          ("return Boolean is (Value /= Item.ID);", "return Boolean is (True);")),
    case(IDENTITY, "duplicate identities owned", "duplicate identity: stage CREATED", (UNIQUE, "")),
    case(IDENTITY, "parent owned as a sub-device", "parent returned as a sub-device: stage CREATED",
         ("or else IDs (I) = Parent\n", "\n")),
    case(IDENTITY, "unexpected extra identity ignored", "identity beyond the count: stage CREATED",
         (BEYOND, "         elsif False then\n")),
    case(IDENTITY, "identities with an error owned", "identities with an error: stage CREATED",
         (CREATE_FAILURE, CREATE_FAILURE.replace(
             "CL.Success then", "CL.Success and then (for all ID of Items.IDs => ID = CL.Null_Device) then"))),

    case(EARLY, "released right after creation", "native ledger: equal partition",
         (PUBLISH, PUBLISH + "         Code := CL.Release_Device (Items.IDs (1));\n")),
    case(EARLY, "parent released", "root device released",
         (PUBLISH, PUBLISH + "         Code := CL.Release_Device (Source);\n")),
    case(EARLY, "retain skipped", "native ledger: one retain", (RETAIN, "      Code := CL.Success;\n")),
    case(EARLY, "root device retained", "root device retained",
         ("elsif Origin.Value.Is_Root then", "elsif False then")),

    case(TWICE, "two releases per reference", "release of a released or unowned device reference",
         (RELEASE, RELEASE + RELEASE)),
    case(TWICE, "successful release not committed", "closed owner",
         (COMMIT, COMMIT.replace("Owner.Items.Held (I) := False;", "null;"))),
    case(TWICE, "every release targets the first reference", "release of a released or unowned device reference",
         (RELEASE, RELEASE.replace("IDs (I)", "IDs (1)"))),
    case(TWICE, "finalization makes a second pass", "native ledger: finalization makes one pass",
         (FINAL, FINAL.replace("      --", "      Close (Owner, Ignored);\n      --"))),

    case(DEBT, "refused release forgets ownership", "two references remain",
         (COMMIT, "            Owner.Items.Held (I) := False;\n            if Code = CL.Success then\n"
                  "               null;\n            elsif Result.Kind = R.Success then\n")),
    case(DEBT, "cleanup stops at the first failure", "native ledger: every reference attempted",
         (REPORT, REPORT.replace("         end if;\n      end loop;",
                                 "         end if;\n         exit when Result.Kind /= R.Success;\n      end loop;"))),
    case(DEBT, "release failure hidden", "first failed release: SUCCESS (no status)",
         (REPORT, REPORT.replace("Result := (Kind => R.Runtime_Failure, Status => (True, Code));", "null;"))),
    case(DEBT, "finalization releases nothing", "native ledger: finalization releases the reused owner",
         (FINAL, FINAL.replace("Close (Owner, Ignored);", "null;"))),
    case(DEBT, "ownership storage allocated after creation", "allocation after native acquisition",
         (PUBLISH, "         Items := new Block'(Items.all);\n" + PUBLISH)),
    case(DEBT, "ownership storage allocated after retain", "allocation after native acquisition",
         (RETAIN_STORAGE, ""), (RETAIN, RETAIN + RETAIN_STORAGE)),

    case(CHECKS, "zero units forwarded", "equal partition size",
         ("        or else Units_Per_Device = 0\n", "\n")),
    case(CHECKS, "aggregate overflow unchecked", "aggregate overflow: stage CREATED",
         ("if Units = 0 or else Units > D.Count'Last - Total then", "if Units = 0 then")),
    case(CHECKS, "advertised schemes ignored", "no scheme: equally: stage CREATED",
         (SCHEME_CHECK, "elsif False then")),
    case(CHECKS, "advertised domains ignored", "unadvertised affinity domain or scheme",
         ("elsif (Domains.Value and Domain) = 0 then", "elsif False then")),
    case(CHECKS, "maximum sub-devices ignored", "more sub-devices than the maximum: stage COUNT_QUERY",
         (MAXIMUM_CHECK, "elsif Total > Units then")),
    case(CHECKS, "resource bound ignored", "sub-device bound: stage CREATED",
         (BOUNDS, "      elsif False then\n")),
    query(CHECKS, "zero reference count accepted", "zero reference count",
          ("if Reply.Kind = R.Success and then Reply.Value = 0 then", "if False then")),

    case(STATUS, "count query status replaced", "count query failure: RUNTIME_FAILURE-30",
         ("Result := Native (Count_Query, R.Runtime_Failure, Code);",
          "Result := Native (Count_Query, R.Runtime_Failure, CL.Invalid_Value);")),
    case(STATUS, "creation status replaced", "count grew between calls: RUNTIME_FAILURE-5",
         ("             else R.Inconsistent_Response),\n            Code);",
          "             else R.Inconsistent_Response),\n            CL.Out_Of_Resources);")),
    case(STATUS, "retain status replaced", "refused retain: RUNTIME_FAILURE-30",
         ("         Result := (Kind => R.Runtime_Failure, Status => (True, Code));\n         return;\n",
          "         Result := (Kind => R.Runtime_Failure, Status => (True, CL.Invalid_Value));\n         return;\n")),
    query(STATUS, "parent query status dropped", "parent failure is not a root: RUNTIME_FAILURE (no status)",
          ("return Lineages.Failed (Reply.Kind, Reply.Status);", "return Lineages.Failed (Reply.Kind);")),
    query(STATUS, "failed parent query reported as a root", "parent failure is not a root: SUCCESS (no status)",
          ("return Lineages.Failed (Reply.Kind, Reply.Status);",
           "return (Kind => R.Success, Status => <>, Value => (Is_Root => True));")),
)

BUILD_CASES = (
    case("ownership copying", "assignment of a sub-device owner",
         ("left hand of assignment must not be limited type",),
         ("         Owner : S.Sub_Devices;\n         Result : S.Partition_Result;\n"
          "         Before : Interfaces.C.unsigned_long;\n      begin\n",
          "         Owner, Copy : S.Sub_Devices;\n         Result : S.Partition_Result;\n"
          "         Before : Interfaces.C.unsigned_long;\n      begin\n         Copy := Owner;\n"),
         build="compile", path=DRIVER),
)

# Diagnostics of the C fixture itself. Every other mock diagnostic is a label
# that the Ada driver prints and then raises.
FIXTURE_CHECKS = {
    "missing property-list terminator", "property list shorter than its terminators", "root device released",
    "root device retained", "release of a released or unowned device reference",
    "allocation after native acquisition", "equal partition size", "unadvertised affinity domain or scheme",
}
# After these mutants print their label, raising the exception or finalizing the
# defective owner reaches the fixture, which exits before GNAT can report it.
UNOWNED = "release of a released or unowned device reference"
UNTRUSTED = "release of an untrusted identity"
ALLOCATION = "allocation after native acquisition"
UNWINDING = {
    "queried count owned instead of returned": "release of an unknown identity",
    "impossible equal count accepted": ALLOCATION,
    "duplicate identities owned": UNTRUSTED,
    "parent owned as a sub-device": UNTRUSTED,
    "unexpected extra identity ignored": UNTRUSTED,
    "identities with an error owned": UNTRUSTED,
    "released right after creation": UNOWNED,
    "retain skipped": UNOWNED,
    "successful release not committed": UNOWNED,
    "aggregate overflow unchecked": ALLOCATION,
    "advertised schemes ignored": ALLOCATION,
    "resource bound ignored": ALLOCATION,
}
CONTROLS = {"abi": "PASS: partitioning ABI: ", "mock": "PASS: deterministic device partitioning: "}


def reject(command, result, expected):
    raise RuntimeError(f"{command}: unexpected exit {result.returncode}; expected {expected!r}\n"
                       f"{result.stdout}{result.stderr}")


def run_oracle(command, root, mode, label, diagnostic, timeout=60):
    """Accept exit 1 with exactly one oracle's complete report, or a passing control.

    Neither C oracle nor the Ada drivers signal a rejection by dying. Direct
    execution keeps a signal distinct (negative) and makes a timeout raise.
    """
    result = subprocess.run(command, cwd=root, capture_output=True, text=True, timeout=timeout)
    lines = [line for line in result.stderr.splitlines() if line]
    if diagnostic is None:
        output = result.stdout.splitlines()
        if result.returncode != 0 or lines or not output or not output[-1].startswith(CONTROLS[mode]):
            reject(command, result, CONTROLS[mode])
        return
    if mode == "abi":
        expected = [f"raised ADA.ASSERTIONS.ASSERTION_ERROR : {diagnostic}"]
    elif diagnostic in FIXTURE_CHECKS:
        expected = [f"partitioning mock: {diagnostic}"]
    else:
        if diagnostic.startswith("native ledger: "):
            # The fixture first prints both ledgers, whose text is not a verdict.
            if [line[:11] for line in lines[:2]] != ["ledger:   [", "expected: ["]:
                reject(command, result, diagnostic)
            lines = lines[2:]
        expected = [diagnostic, f"partitioning mock: {UNWINDING[label]}" if label in UNWINDING else
                    f"raised PROGRAM_ERROR : {diagnostic}"]
    if result.returncode != 1 or lines != expected or result.stdout:
        reject(command, result, expected)


def run_build(command, root, main, diagnostic=None, build=None, timeout=180):
    """Require success, or only the intended errors from the intended phase."""
    result = subprocess.run(command, cwd=root, capture_output=True, text=True, timeout=timeout)
    if build is None:
        if result.returncode != 0:
            reject(command, result, "a successful build")
        return
    # Every compiler or linker error must be intended, not just one of them.
    errors = [line for line in result.stderr.splitlines()
              if re.search(r"\berror: |\bld: |undefined reference", line)]
    if build == "link":
        phase = f"gprbuild: link of {main}.adb failed"
        context = re.compile(rf".*\bld: {main}\.o: in function .*:")
        undefined = re.compile(rf".*{main}\.adb:\(\S+\): undefined reference to [`']{re.escape(diagnostic)}'")
        found = [line for line in errors if not context.fullmatch(line)]
        intended = (len(found) > 1 and found[-1] == "collect2: error: ld returned 1 exit status"
                    and all(undefined.fullmatch(line) for line in found[:-1]))
    else:
        phase = f"compilation of {main}.adb failed"
        found = [re.fullmatch(rf"{main}\.adb:\d+:\d+: error: (.*)", line) for line in errors]
        intended = all(found) and tuple(
            re.sub(r"(\.ads:)\d+$", r"\1LINE", match[1]) for match in found) == diagnostic
    phases = re.findall(r"^\s*((?:gprbuild: link|compilation) of .* failed)$", result.stdout, re.M)
    if result.returncode != 1 or phases != [phase] or not intended:
        reject(command, result, diagnostic)


def qualify(mode, cases, totals):
    main = f"partitioning_{mode}"
    with TemporaryDirectory(prefix=f"opencl-partitioning-{mode}-") as temp:
        for index, (category, label, diagnostic, edits, build) in enumerate(
                (("control", "unmodified", None, (), None), *cases)):
            root = Path(temp) / str(index)
            root.mkdir()
            for name in ("alire.toml", "opencl_ada.gpr"):
                shutil.copy2(ROOT / name, root)
            (root / "src").mkdir()
            for source in (ROOT / "src").glob("*.ad[bs]"):
                # A representation defect is judged on Raw alone.
                if mode != "abi" or source.name in {"opencl.ads", "opencl-raw.ads"}:
                    shutil.copy2(source, root / "src")
            shutil.copytree(ROOT / "upstream/khronos/headers", root / "upstream/khronos/headers")
            test = root / "tests/partitioning"
            test.mkdir(parents=True)
            for name in ("alire.toml", "partitioning_tests.gpr"):
                shutil.copy2(ROOT / "tests/partitioning" / name, test)
            shutil.copytree(ROOT / "tests/partitioning" / mode, test / mode)
            for path, changes in edits:
                mutate(root, path, changes)
            run_build(budgeted(["alr", "-n", "build", "--", f"-XPARTITIONING_TEST_MODE={mode}"]), test, main,
                      diagnostic, build)
            if build is None:
                run_oracle([f"./bin/{main}"], test, mode, label, diagnostic)
            print(f"PASS: partitioning {mode}: {label}: " +
                  (f"intended {build or 'runtime'} rejection" if diagnostic else "unmodified passed"), flush=True)
            totals[category] += 1
            shutil.rmtree(root)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    totals = Counter()
    qualify("abi", ABI_CASES, totals)
    qualify("mock", (*MOCK_CASES, *BUILD_CASES), totals)
    for name, count in sorted(totals.items()):
        print(f"  {count:3} {name}")
    print(f"PASS: {sum(totals.values())} partitioning mutation/control cases")
