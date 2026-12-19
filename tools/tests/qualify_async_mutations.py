#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Require async production and independent fixture faults to reach named runtime checks."""

from pathlib import Path
import resource
import shutil
from tempfile import TemporaryDirectory

from qualify_abi_mutations import ROOT, run
from qualify_context_mutations import mutate

ASYNC = "src/opencl-events-execution.adb"
EVENTS = "src/opencl-events.adb"
RANGE = "src/opencl-nd_ranges.adb"
FIXTURE = "tests/execution/mock/execution_fixture.c"
CALL = "ND_Ranges.Enqueue (Queue, Item, Global_Size, Global_Offset, Local_Size, Count, First, Output)"
ASSIGN = "         Acquire (Owner, Call'Access, Outcome);"
CALL_REPORT = "      Result.Acquisition := Outcome;"
DISPATCH = "      Dispatch (CL.UInt (Count), Native.Data (1)'Access, Result);"


def edit(path, old, new):
    return path, ((old, new),)


PRODUCTION = (
    ("argument readiness", "unexpected native phase q", (
        edit(RANGE, "elsif not Ready.Value then", "elsif False then"),)),
    ("pending cleanup", "unexpected native phase a", (
        edit(RANGE, "elsif K.Has_Pending_Cleanup (Item) then", "elsif False then"),)),
    ("queue/kernel context", "unexpected native phase d", (
        edit(RANGE, "elsif Queue_ID.Value /= Kernel_ID.Value then", "elsif False then"),)),
    ("dependency context", "unexpected native phase e", (
        edit(EVENTS, "elsif Expected /= Context.Value then", "elsif False then"),)),
    ("device executable", "unexpected native phase t", (
        edit(RANGE, "elsif Status.Value /= CL.Build_Success then", "elsif False then"),)),
    ("geometry forwarding", "native geometry values and ordering", (
        edit(RANGE, "for V of Global_Size => CL.Size_T (V)", "for V of Global_Size => CL.Size_T (V + 1)"),)),
    ("reversed dependencies", "async dependency identities/order", (
        edit(EVENTS, "Native.Data (Index) := Item.ID;", "Native.Data (Count + 1 - Index) := Item.ID;"),)),
    ("duplicated dependencies", "async dependency identities/order", (
        edit(EVENTS, "Native.Data (Index) := Item.ID;", "Native.Data (Index) := Items (Items'First).ID;"),)),
    ("incorrect event count", "async dependency count and pointer", (
        edit(ASYNC, CALL, CALL.replace("Count, First", "CL.UInt'Succ (Count), First")),)),
    ("missing completion output", "writable null-initialized completion output", (
        edit(ASYNC, CALL, CALL.replace("First, Output", "First, null")),)),
    ("accept null event", "async submission ACCEPTED_WITHOUT_EVENT", (
        edit(EVENTS, "if (ID = CL.Null_Event) = (Code = CL.Success) then",
             "if ID /= CL.Null_Event and then Code /= CL.Success then"),)),
    ("release unowned failure output", "unowned or unexpected event release", (
        edit(EVENTS, "         Result := (R.Inconsistent_Response, (True, Code));",
             "         if ID /= CL.Null_Event then Result := Report (CL.Release_Event (ID)); end if;\n"
             "         Result := (R.Inconsistent_Response, (True, Code));"),)),
    ("enqueue after rejection", "unexpected native phase e", (
        edit(ASYNC, "         Reject (Outcome);\n         return;\n      end if;\n\n      Result.Phase := Launch;",
             "         Dispatch (0, null, Outcome);\n         Reject (Outcome);\n         return;\n      end if;\n\n"
             "      Result.Phase := Launch;"),)),
    ("duplicate native enqueue", "unexpected native phase e", (
        edit(ASYNC, ASSIGN, "         declare\n            Tmp : aliased CL.Event := CL.Null_Event;\n"
             "            Ignored : constant CL.Int := Call (Tmp'Access);\n         begin null; end;\n" + ASSIGN),)),
    ("implicit Finish", "unexpected native phase f", (
        edit(ASYNC, ASSIGN, ASSIGN + "\n         if Outcome.Kind = R.Success then\n"
             "            declare\n               Ignored : constant CL.Int := CL.Finish (Q.Borrow (Queue));\n"
             "            begin null; end;\n         end if;"),)),
    ("implicit Flush", "unexpected Flush", (
        edit(ASYNC, ASSIGN, ASSIGN + "\n         if Outcome.Kind = R.Success then\n"
             "            declare\n               Ignored : constant CL.Int := CL.Flush (Q.Borrow (Queue));\n"
             "            begin null; end;\n         end if;"),)),
    ("implicit Wait", "unexpected implicit Wait", (
        edit(ASYNC, ASSIGN, ASSIGN + "\n         if Outcome.Kind = R.Success then\n"
             "            declare\n               ID : aliased constant CL.Event := Owner.ID;\n"
             "               Ignored : constant CL.Int := CL.Wait_For_Events (1, ID'Access);\n"
             "            begin null; end;\n         end if;"),)),
    ("enqueue status substitution", "exact async enqueue status", (
        edit(ASYNC, CALL_REPORT, CALL_REPORT + "\n      Result.Acquisition.Status := (True, CL.Success);"),)),
    ("accepted work marked complete", "async submission ACCEPTED", (
        edit("src/opencl-events-execution.ads", "     (Validation_Rejected, Metadata_Failed, Enqueue_Failed, Accepted,",
             "     (Completed, Validation_Rejected, Metadata_Failed, Enqueue_Failed, Accepted,"),
        edit(ASYNC, "when R.Success => Accepted,", "when R.Success => Completed,"),)),
    ("shared geometry storage", "disjoint async native storage", (
        edit(RANGE, "   function Enqueue\n", "   Shared : array (1 .. 3) of aliased CL.Size_T := [4, 6, 2];\n\n   function Enqueue\n"),
        edit(RANGE, "Global_Native (1)'Access,",
             "(if CL.UInt'Pos (Count) > 1 then Shared (1)'Access else Global_Native (1)'Access),"),)),
    ("shared dependency storage", "disjoint async native storage", (
        edit(EVENTS, "   package Storage is new Queries.Scratch (Native_List);",
             "   package Storage is new Queries.Scratch (Native_List);\n   Shared : Native_List (1 .. Event_Limit'Last);"),
        edit(EVENTS, DISPATCH, "      if Count > 1 then\n"
             "         Dispatch (CL.UInt (Count), Shared (1)'Access, Result);\n      else\n" + DISPATCH + "\n      end if;"),)),
    ("shared completion output", "disjoint async native storage", (
        edit(ASYNC, "   procedure Enqueue\n", "   Shared : aliased CL.Event := CL.Null_Event;\n\n   procedure Enqueue\n"),
        edit(ASYNC, "         function Call (Output : access CL.Event) return CL.Int is\n           (" + CALL + ");",
             "         function Call (Output : access CL.Event) return CL.Int is\n"
             "            Code : constant CL.Int := ND_Ranges.Enqueue\n"
             "              (Queue, Item, Global_Size, Global_Offset, Local_Size, Count, First,\n"
             "               (if CL.UInt'Pos (Count) > 1 then Shared'Access else Output));\n"
             "         begin\n            if CL.UInt'Pos (Count) > 1 then Output.all := Shared; end if;\n"
             "            return Code;\n         end Call;"),)),
)

MODEL = (
    ("missing command buffer attachments", "command buffer attachment missing", (
        edit(FIXTURE, "        if (e->buffer) ++e->buffer->commands;", "        /* missing buffer attachment */"),)),
    ("missing dependency attachments", "dependency attachment missing", (
        edit(FIXTURE, "            ++wait[i]->consumers;", "            /* missing dependency attachment */"),)),
    ("live arguments instead of enqueue snapshot", "independent argument snapshot calculations", (
        edit(FIXTURE, "e->buffer->value = e->scalar +", "e->buffer->value = k->scalar +"),)),
)


def qualify():
    with TemporaryDirectory(prefix="opencl-async-controls-") as temp:
        cases = (("unmodified", None, ()), *PRODUCTION, *MODEL)
        for i, (name, diagnostic, edits) in enumerate(cases):
            root = Path(temp) / str(i)
            root.mkdir()
            for file in ("alire.toml", "opencl_ada.gpr"):
                shutil.copy2(ROOT / file, root)
            for path in ("src", "upstream/khronos/headers", "tests/execution/mock"):
                shutil.copytree(ROOT / path, root / path)
            test = root / "tests/execution"
            for file in ("alire.toml", "execution_tests.gpr"):
                shutil.copy2(ROOT / "tests/execution" / file, test)
            for file, changes in edits:
                mutate(root, file, changes)
            run(["alr", "-n", "build", "--", "-XEXECUTION_TEST_MODE=mock"], test, None)
            run(["timeout", "-k", "5", "30", "./bin/execution_mock", "--async"], test, diagnostic)
            category = "fixture-model" if i > len(PRODUCTION) else "production" if i else "unmodified"
            print(f"PASS: async {category}: {name}: {diagnostic or 'passed'}", flush=True)
            shutil.rmtree(root)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    qualify()