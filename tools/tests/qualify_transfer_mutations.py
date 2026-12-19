#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Require nonblocking-transfer faults to reach their intended named diagnostics.

Three categories are kept separate: production-code mutations, fixture-model
defects, and allocation/lifetime instrumentation checks. Each case runs in a
disposable copy and must fail at its named assertion; any other failure is
rejected as proof.
"""

from pathlib import Path
import resource
import shutil
from tempfile import TemporaryDirectory

from qualify_abi_mutations import ROOT, run
from qualify_context_mutations import mutate

OWNER = "src/opencl-events-transfers.adb"
EVENTS = "src/opencl-events.adb"
RANGES = "src/opencl-buffer_ranges.adb"
FIXTURE = "tests/transfers/mock/transfer_fixture.c"
WRITE_CALL = ("                 (Q.Borrow (Queue), Buffers.Borrow (Memory), CL.False_Value, Check.Offset, Check.Count,\n"
              "                  Storage (Storage'First)'Address, Count, First, Output),\n"
              "               when From_Device")
ACQUIRE = "         Acquire (Owner.Completion, Call'Access, Outcome);"
ACCEPT = "            Result.State := Accepted;\n            Owner.Current := Pending;"
CLOSE_FREE = ("            --  Host synchronization established, or only release debt remains.\n"
              "            Free (Owner.Staging);")


def edit(path, old, new):
    return path, ((old, new),)


PRODUCTION = (
    ("CL_TRUE instead of CL_FALSE", "transfer must be nonblocking", (
        edit(OWNER, WRITE_CALL, WRITE_CALL.replace("CL.False_Value", "CL.True_Value")),)),
    ("caller source address forwarded", "native pointer references caller-owned storage", (
        edit(OWNER, WRITE_CALL, WRITE_CALL.replace("Storage (Storage'First)'Address", "Source (Source'First)'Address")),)),
    ("write staging freed before completion", "premature staging reclamation", (
        edit(OWNER, ACCEPT, ACCEPT + "\n            if Kind = To_Device then Free (Owner.Staging); end if;"),)),
    ("read staging freed before completion", "premature staging reclamation", (
        edit(OWNER, ACCEPT, ACCEPT + "\n            if Kind = From_Device then Free (Owner.Staging); end if;"),)),
    ("read result exposed while pending", "ASSERTION: premature Copy_Result: classification", (
        edit(OWNER, "or else Owner.Current /= Completed or else", "or else Owner.Current = Empty or else"),)),
    ("poll mistaken for host synchronization", "ASSERTION: poll alone cannot publish bytes: classification", (
        edit(OWNER, "when Complete => Needs_Sync,", "when Complete => Completed,"),)),
    ("negative poll authorizes reclamation", "staging reclaimed without host synchronization", (
        edit(OWNER, "      Owner.Current := Observe (Owner, Result.Detail, Budget);",
             "      Owner.Current := Observe (Owner, Result.Detail, Budget);\n"
             "      if Owner.Current = Failed_Needs_Sync then Owner.Current := Failed; end if;"),)),
    ("unrelated wait failure with negative execution authorizes reclamation",
     "staging reclaimed without host synchronization", (
        edit(OWNER, "            Owner.Current := Failed_Needs_Sync;", "            Owner.Current := Failed;"),)),
    ("finalizer treats negative termination as synchronized", "staging reclaimed without host synchronization", (
        edit(OWNER, "      if Owner.Current in Pending | Unknown | Needs_Sync | Failed_Needs_Sync then",
             "      if Owner.Current = Failed_Needs_Sync then Owner.Current := Failed; end if;\n"
             "      if Owner.Current in Pending | Unknown | Needs_Sync | Failed_Needs_Sync then"),)),
    ("unsynchronized failed read exposed", "ASSERTION: negative poll: no result: classification", (
        edit(OWNER, "or else Owner.Current /= Completed or else",
             "or else Owner.Current not in Completed | Failed_Needs_Sync or else"),)),
    ("failed read result exposed", "ASSERTION: failed read not exposed: classification", (
        edit(OWNER, "or else Owner.Current /= Completed or else",
             "or else Owner.Current not in Completed | Failed or else"),)),
    ("incorrect transfer offset", "wrong transfer offset/length", (
        edit(OWNER, WRITE_CALL, WRITE_CALL.replace("Check.Offset", "CL.Size_T'Succ (Check.Offset)")),)),
    ("incorrect transfer length", "wrong transfer offset/length", (
        edit(OWNER, WRITE_CALL, WRITE_CALL.replace("Check.Count,", "CL.Size_T'Pred (Check.Count),")),)),
    ("missing range validation", "local rejection bypassed", (
        edit(RANGES, "         elsif Start > Extent.Value or else Count > Extent.Value - Start then\n"
             "            return Reject (R.Invalid_Argument);\n", ""),)),
    ("missing context compatibility validation", "local rejection bypassed", (
        edit(RANGES, "               elsif Queue_Context.Value /= Memory_Context.Value then\n"
             "                  return Reject (R.Invalid_Argument);\n", ""),)),
    ("wrong dependency order", "dependency identities/order", (
        edit(EVENTS, "Native.Data (Index) := Item.ID;", "Native.Data (Count + 1 - Index) := Item.ID;"),)),
    ("missing completion-event output", "missing writable completion-event output", (
        edit(OWNER, WRITE_CALL, WRITE_CALL.replace("First, Output),", "First, null),")),)),
    ("staging lost on accepted enqueue with null event", "premature staging reclamation", (
        edit(OWNER, "            Owner.Current := Untracked;",
             "            Owner.Current := Untracked;\n            Free (Owner.Staging);"),)),
    ("unexpected failure event adopted", "ASSERTION: unexpected failure event is never adopted", (
        edit(EVENTS, "      if (ID = CL.Null_Event) = (Code = CL.Success) then",
             "      if ID = CL.Null_Event and then Code = CL.Success then"),
        edit(EVENTS, "      elsif Code = CL.Success then\n         Owner.ID := ID;",
             "      elsif ID /= CL.Null_Event then\n         Owner.ID := ID;"),)),
    ("failure with event treated as a clean rejection", "premature staging reclamation", (
        edit(EVENTS, "      if (ID = CL.Null_Event) = (Code = CL.Success) then",
             "      if ID = CL.Null_Event and then Code = CL.Success then"),)),
    ("arbitrary Wait failure treated as completion", "premature staging reclamation", (
        edit(OWNER, "         if Observed = Failed_Needs_Sync and then\n"
             "           Result.Detail.Wait.Status.Code = CL.Exec_Status_Error_For_Events_In_Wait_List\n"
             "         then", "         if True then"),)),
    ("storage reclaimed after failed queue synchronization", "premature staging reclamation", (
        edit(OWNER, "         --  Native access may continue; keep every resource and the state.\n",
             "         Owner.Current := Queue_Finished;\n"),)),
    ("queue recovery ownership lost", "ASSERTION: write snapshot: recovery queue reference retained", (
        edit(OWNER, "      Owner.Queue := Retained;", "      Owner.Queue := CL.Null_Command_Queue;"),)),
    ("ignored event release failure", "ASSERTION: failed event release is kept as retryable debt", (
        edit(OWNER, "         if Result.Event_Release.Kind = R.Success then\n            Owner.Completion.ID",
             "         if True then\n            Owner.Completion.ID"),)),
    ("ignored rollback queue release failure", "ASSERTION: rollback debt", (
        edit(OWNER, "            if Result.Rollback.Kind = R.Success then", "            if True then"),)),
    ("ignored queue release failure", "ASSERTION: failed queue release is kept as retryable debt", (
        edit(OWNER, "         if Result.Queue_Release.Kind = R.Success then", "         if True then"),)),
    ("duplicate native release", "release of an unowned or already released event", (
        edit(OWNER, "         Result.Event_Release := Native (CL.Release_Event (Owner.Completion.ID));",
             "         Result.Event_Release := Native (CL.Release_Event (Owner.Completion.ID));\n"
             "         if CL.Release_Event (Owner.Completion.ID) /= CL.Success then null; end if;"),)),
    ("double free of staging", "double free of staging storage", (
        # Quarantine the first block so even reading Ada bounds again is safe.
        edit(FIXTURE, "    __real___gnat_free(p);", "    (void)p;"),
        edit(OWNER, CLOSE_FREE, "            declare\n               Alias : Staging_Access := Owner.Staging;\n"
             "            begin\n               Free (Alias);\n            end;\n" + CLOSE_FREE),)),
    ("shared host staging storage", "shared staging, dependency or event-output storage", (
        edit(OWNER, "   procedure Free is new",
             "   use type CL.Size_T;\n   Shared : Buffers.Byte_Array (1 .. 12);\n\n   procedure Free is new"),
        edit(OWNER, "Storage (Storage'First)'Address, Count, First, Output),\n               when From_Device",
             "(if Check.Offset = 3 and then Length = 12 "
             "then Shared (1)'Address else Storage (Storage'First)'Address), Count, First, Output),\n               when From_Device"),
        edit(OWNER, "Storage (Storage'First)'Address, Count, First, Output));",
             "(if Check.Offset = 20 and then Length = 5 then Shared (1)'Address "
             "else Storage (Storage'First)'Address), Count, First, Output));"),)),
    ("implicit Finish during dispatch", "unexpected implicit Finish", (
        edit(OWNER, ACQUIRE, ACQUIRE + "\n         if CL.Finish (Q.Borrow (Queue)) /= CL.Success then null; end if;"),)),
    ("duplicate transfer enqueue", "unexpected transfer enqueue", (
        edit(OWNER, ACQUIRE, "         declare\n            Extra : aliased CL.Event := CL.Null_Event;\n"
             "            Ignored : constant CL.Int := Call (Extra'Access);\n         begin\n"
             "            null;\n         end;\n" + ACQUIRE),)),
)

MODEL = (
    ("eager fixture copies write bytes during enqueue", "ASSERTION: no host read during enqueue", (
        edit(FIXTURE, "    last_transfer = e;\n",
             "    last_transfer = e;\n    if (!direction) memcpy(m->bytes + offset, host, size);\n"),)),
    ("fixture ignores dependency failure", "ASSERTION: negative dependency propagates as terminal failure", (
        edit(FIXTURE, "        if (d->state < 0) state = CL_EXEC_STATUS_ERROR_FOR_EVENTS_IN_WAIT_LIST;",
             "        /* dependency failure ignored */"),)),
    ("fixture never finishes deferred read access", "premature staging reclamation", (
        edit(FIXTURE, "        --b->held;\n", "        if (e->kind != CL_COMMAND_READ_BUFFER) --b->held;\n"),)),
)

INSTRUMENTATION = (
    ("lost live record before deferred access", "deferred native access to reclaimed staging storage", (
        # Invalidate only the tracker entry, not the allocation itself.
        edit(FIXTURE, "        struct block *b = staging_of(e);",
             "        staging_of(e)->live = 0;\n        struct block *b = staging_of(e);"),)),
    ("staging allocation not tracked", "host pointer is not fresh binding-owned staging storage", (
        edit(FIXTURE, "    blocks[i] = (struct block){.base = p, .size = size, .live = 1};",
             "    blocks[i] = (struct block){.base = p, .size = size, .live = size < 4};"),)),
    ("allocation failure injection disabled", "queue retain after local rejection", (
        edit(FIXTURE, "    if (fail) return __real___gnat_malloc(SIZE_MAX);", "    (void)fail;"),)),
)


def qualify():
    with TemporaryDirectory(prefix="opencl-transfer-controls-") as temp:
        groups = (("unmodified", (("unmodified", None, ()),)), ("production", PRODUCTION),
                  ("fixture-model", MODEL), ("instrumentation", INSTRUMENTATION))
        index = 0
        for category, cases in groups:
            for name, diagnostic, edits in cases:
                root = Path(temp) / str(index)
                index += 1
                root.mkdir()
                for file in ("alire.toml", "opencl_ada.gpr"):
                    shutil.copy2(ROOT / file, root)
                for path in ("src", "upstream/khronos/headers", "tests/transfers/mock"):
                    shutil.copytree(ROOT / path, root / path)
                test = root / "tests/transfers"
                for file in ("alire.toml", "transfer_tests.gpr"):
                    shutil.copy2(ROOT / "tests/transfers" / file, test)
                for file, changes in edits:
                    mutate(root, file, changes)
                run(["alr", "-n", "build", "--", "-XTRANSFER_TEST_MODE=mock"], test, None)
                run(["timeout", "-k", "5", "60", "./bin/transfer_mock"], test, diagnostic)
                print(f"PASS: transfer {category}: {name}: {diagnostic or 'passed'}", flush=True)
                shutil.rmtree(root)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    qualify()
