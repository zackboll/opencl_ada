#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Require event controls to fail at their named compiler, linker or runtime check."""

from pathlib import Path
import resource
import shutil
from tempfile import TemporaryDirectory

from qualify_abi_mutations import ROOT, run
from qualify_context_mutations import mutate

RAW = "src/opencl-raw.ads"
BODY = "src/opencl-events.adb"
DRIVER = "tests/events/abi/event_abi.adb"
MOCK_DRIVER = "tests/events/mock/event_mock.adb"
PROBE = "CL.Wait_For_Events (16#FEDC_0002#,"
WAIT_DECL = "     (Num_Events : UInt;\n      Event_List : access constant Event) return Int"
DISPATCH = "      Dispatch (CL.UInt (Count), Native.Data (1)'Access, Result);"
MISMATCH = "            elsif Expected /= Context.Value then"
MARKER = "               when Marker  => CL.Enqueue_Marker_With_Wait_List (Q.Borrow (Queue), Count, First, Output),"


def edit(path, old, new):
    return path, ((old, new),)


def body(old, new):
    return edit(BODY, old, new)


ABI = (
    ("event count width", "runtime", "full event count width", (
        edit(RAW, WAIT_DECL, WAIT_DECL.replace(": UInt", ": UChar")),
        edit(DRIVER, PROBE, "CL.Wait_For_Events (CL.UChar'Mod (16#FEDC_0002#),"),
        body("CL.Wait_For_Events (Count, First)", "CL.Wait_For_Events (CL.UChar'Mod (Count), First)"),
    )),
    ("native symbol name", "linker", "undefined reference.*clWaitForEventsWrong", (
        edit(RAW, '"clWaitForEvents"', '"clWaitForEventsWrong"'),
    )),
)

MOCK = (
    ("copy event owner", "compiler", r"left hand of assignment must not be limited|assignment.*limited type", (
        edit(MOCK_DRIVER, "      New_Marker (Consumer, B);", "      B := A;\n      New_Marker (Consumer, B);"),
    )),
    ("swapped event info selectors", "runtime", "associated context selector after external retain", (
        body("Item.ID, CL.Event_Command_Queue, Capacity", "Item.ID, Swap_Temporary, Capacity"),
        body("Item.ID, CL.Event_Context, Capacity", "Item.ID, CL.Event_Command_Queue, Capacity"),
        body("Item.ID, Swap_Temporary, Capacity", "Item.ID, CL.Event_Context, Capacity"),
    )),
    ("unsigned execution status", "runtime", "exact execution state FAILED", (
        body("   use type CL.Context, CL.Event, CL.Int, CL.ULong, R.Outcome_Kind;",
             "   use type CL.Context, CL.Event, CL.Int, CL.UInt, CL.ULong, R.Outcome_Kind;"),
        body("(if Status.Value < 0 then Failed else Unrecognized)",
             "(if CL.UInt'Mod (Status.Value) < 0 then Failed else Unrecognized)"),
    )),
    ("narrowed profiling timestamp", "runtime", "exact profiling timestamp", (
        body("      return Read (Query'Access, Budget.Max_Information_Bytes);\n   end Profiling;",
             "      declare\n         Value : Timestamps.Result := Read (Query'Access, Budget.Max_Information_Bytes);\n"
             "      begin\n         if Value.Kind = R.Success then\n"
             "            Value.Value := CL.ULong (CL.UInt'Mod (Value.Value));\n         end if;\n"
             "         return Value;\n      end;\n   end Profiling;"),
    )),
    ("wrong metadata event identity", "runtime", "event info identity", (
        body("CL.Get_Event_Info (Item.ID, Selector,", "CL.Get_Event_Info (CL.Null_Event, Selector,"),
    )),
    ("reversed dependencies", "runtime", "dependency identities/order", (
        body("Native.Data (Index) := Item.ID;", "Native.Data (Count + 1 - Index) := Item.ID;"),
    )),
    ("duplicated dependencies", "runtime", "dependency identities/order", (
        body("Native.Data (Index) := Item.ID;", "Native.Data (Index) := Items (Items'First).ID;"),
    )),
    ("nonempty list with null pointer", "runtime", "dependency count/pointer", (
        body(DISPATCH, DISPATCH.replace("Native.Data (1)'Access", "null")),
    )),
    ("shared dependency storage", "runtime", "overlapping dependency or output storage", (
        body("   package Storage is new Queries.Scratch (Native_List);",
             "   package Storage is new Queries.Scratch (Native_List);\n"
             "   Shared : Native_List (1 .. Event_Limit'Last);"),
        body("Native.Data (Index) := Item.ID;", "Shared (Index) := Item.ID;"),
        body(DISPATCH, DISPATCH.replace("Native.Data (1)'Access", "Shared (1)'Access")),
    )),
    ("missing context compatibility", "runtime", "unexpected enqueue after local rejection", (
        body(MISMATCH, "            elsif False and then Expected /= Context.Value then"),
    )),
    ("marker dispatches barrier", "runtime", "marker/barrier dispatch and queue", (
        body(MARKER, MARKER.replace("CL.Enqueue_Marker", "CL.Enqueue_Barrier")),
    )),
    ("enqueue after local rejection", "runtime", "unexpected enqueue after local rejection", (
        body("      Result := List_Preflight (After, Budget);\n      if Result.Kind /= R.Success then\n         return;",
             "      Result := List_Preflight (After, Budget);\n      if Result.Kind /= R.Success then\n"
             "         Dispatch (0, null, Result);\n         return;"),
    )),
    ("missing output pointer", "runtime", "missing event output pointer", (
        body(MARKER, MARKER.replace("First, Output", "First, null")),
    )),
    ("accepting null success", "runtime", "null success: classification SUCCESS", (
        body("if (ID = CL.Null_Event) = (Code = CL.Success) then", "if ID /= CL.Null_Event and then Code /= CL.Success then"),
    )),
    ("lost reference after failed release", "runtime", "failed release preserves owner", (
        body("         if Result.Kind = R.Success then", "         if Result.Kind in R.Success | R.Runtime_Failure then"),
    )),
    ("double release", "runtime", "native release identity or double release", (
        body("            Owner.ID := CL.Null_Event;", "            Result := Report (CL.Release_Event (Owner.ID));\n"
             "            Owner.ID := CL.Null_Event;"),
    )),
    ("implicit Finish in event cleanup", "runtime", "unexpected Finish", (
        body("         Result := Report (CL.Release_Event (Owner.ID));",
             "         Result := Report (CL.Finish (Associated_Queue (Borrow (Owner)).Value));\n"
             "         Result := Report (CL.Release_Event (Owner.ID));"),
    )),
    ("wrong wait failure classification", "runtime", "native wait failure: classification INVALID_ARGUMENT", (
        body("then (R.Success, (True, Code)) else Report (Code)",
             "then (R.Success, (True, Code)) else (R.Invalid_Argument, (True, Code))"),
    )),
    ("negative execution reported complete", "runtime", "exact execution state FAILED", (
        body("then Failed else Unrecognized", "then Complete else Unrecognized"),
    )),
    ("fabricated profiling success", "runtime", "unavailable profiling: classification SUCCESS", (
        body("      return Read (Query'Access, Budget.Max_Information_Bytes);\n   end Profiling;",
             "      declare\n         Value : constant Timestamps.Result := Read (Query'Access, Budget.Max_Information_Bytes);\n"
             "      begin\n         return (if Value.Kind = R.Runtime_Failure then (R.Success, No_Status, 0) else Value);\n"
             "      end;\n   end Profiling;"),
    )),
)


def qualify(mode, cases):
    with TemporaryDirectory(prefix=f"opencl-event-{mode}-") as temp:
        for i, (name, mechanism, diagnostic, edits) in enumerate((("unmodified", None, None, ()), *cases)):
            root = Path(temp) / str(i)
            root.mkdir()
            for file in ("alire.toml", "opencl_ada.gpr"):
                shutil.copy2(ROOT / file, root)
            for path in ("src", "upstream/khronos/headers", f"tests/events/{mode}"):
                shutil.copytree(ROOT / path, root / path)
            test = root / "tests/events"
            for file in ("alire.toml", "event_tests.gpr"):
                shutil.copy2(ROOT / "tests/events" / file, test)
            for file, changes in edits:
                mutate(root, file, changes)
            run(["alr", "-n", "build", "--", f"-XEVENT_TEST_MODE={mode}"], test,
                diagnostic if mechanism in ("compiler", "linker") else None)
            if mechanism in (None, "runtime"):
                run(["timeout", "-k", "5", "30", f"./bin/event_{mode}"], test, diagnostic)
            print(f"PASS: event {mode}: {name}: {mechanism + ' rejection' if mechanism else 'unmodified passed'}",
                  flush=True)
            shutil.rmtree(root)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    qualify("abi", ABI)
    qualify("mock", MOCK)