#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""OPENCL-020 negative controls: each defect must reach its intended diagnostic.

Edits are applied to disposable copies, never the checkout. ABI defects are
judged by the independent pinned-header C oracle (user_event_oracle.c) or the
linker; behavior defects by the strict native model (user_event_fixture.c) and
its exact ledgers. Each mode starts with an unmodified control, which must
pass. A build failure counts only for the deliberate linker and compiler cases;
a timeout or any other diagnostic does not count as detection.
"""

from collections import Counter
import re
import resource
import shutil
from pathlib import Path
from tempfile import TemporaryDirectory

from qualify_abi_mutations import ROOT, run
from qualify_context_mutations import mutate

RAW = "src/opencl-raw.ads"
BODY = "src/opencl-events-user_events.adb"
DRIVER = "tests/user_events/mock/user_event_mock.adb"

USES = "   use type CL.Context, CL.Event, R.Outcome_Kind;\n"
UNWRITTEN = "      if Code = Unwritten then\n"
CONTRADICTION = "      elsif (ID = CL.Null_Event) = (Code = CL.Success) then\n"
CONTRADICTED = "         Result := (R.Inconsistent_Response, (True, Code));\n"
ACQUIRE = "         Owner.Item := (ID => ID);\n"
CREATE_FAILURE = "      else\n         Result := Failure (Code);\n      end if;\n   end Create;"
CODE_DECL = "      Code : aliased CL.Int := Unwritten;\n"
CREATE_BEGIN = "   begin\n      if Is_Open (Owner) or else Parent = CL.Null_Context then\n"
ONCE = "      if Owner.Current /= Unsignaled then\n"
SIGNAL = "      Code := CL.Set_User_Event_Status (Owner.Item.ID, Status);\n"
ACCEPTED = "         Owner.Current := Resolved;\n         Result := (R.Success, (True, Code));\n"
SIGNAL_FAILURE = "      else\n         Result := Failure (Code);\n      end if;\n   end Signal;"
COMPLETE = "      Signal (Owner, CL.Complete, Completed, Result);\n"
NEGATIVE = "      if Status >= 0 then\n"
FAIL = "      Signal (Owner, Status, Failed, Result);\n"
NONTERMINAL = ("               when others =>\n                  Result := (R.Invalid_Argument, No_Status);\n"
               "                  return;\n")
TERMINAL = "               when Execution_State'(Complete) => Owner.Current := Completed;\n"
QUERY_FAILURE = "               Result := (Status.Kind, Status.Status);\n"
RELEASE = "      Code := CL.Release_Event (Owner.Item.ID);\n      if Code = CL.Success then\n"
RELEASE_FAILURE = "         Result := Failure (Code);\n      end if;\n   end Close;"
FINAL_SIGNAL = "         Fail (Owner, Finalization_Status, Ignored);\n"
FINAL_CLOSE = "      Close (Owner, Ignored);\n   exception"
BORROW = "   function Borrow (Owner : User_Event) return Identity is (Owner.Item);\n"

LATEST = (USES, USES + "   Latest : Identity;\n")
REMEMBER = (ACQUIRE, ACQUIRE + "         Latest := (ID => ID);\n")


def case(category, label, diagnostic, *changes, link=False, path=BODY):
    return category, label, diagnostic if link else re.escape(diagnostic), ((path, changes),), link


ABI_CASES = (
    *(case("incorrect native symbol", f"{symbol} renamed", f"undefined reference.*{symbol}Wrong",
           (f'External_Name => "{symbol}"', f'External_Name => "{symbol}Wrong"'), link=True, path=RAW)
      for symbol in ("clCreateUserEvent", "clSetUserEventStatus")),
    case("incorrect ABI representation", "user command type value", "pinned user event constant 0",
         ("Command_User : constant Command_Type := 16#1204#;",
          "Command_User : constant Command_Type := 16#1205#;"), path=RAW),
    case("incorrect ABI representation", "signed command type", "command type representation",
         ("type Command_Type is new Interfaces.Unsigned_32;",
          "type Command_Type is new Interfaces.Integer_32;"), path=RAW),
)

MOCK_CASES = (
    case("incorrect status forwarding", "constant failure status", "full-width native status",
         (FAIL, FAIL.replace("Status, Failed", "-1, Failed"))),
    case("incorrect status forwarding", "narrowed failure status", "full-width native status",
         (FAIL, FAIL.replace("Status, Failed", "Status rem 32_768, Failed"))),
    case("incorrect status forwarding", "completion sends a nonterminal status",
         "complete: classification RUNTIME_FAILURE",
         (COMPLETE, COMPLETE.replace("CL.Complete", "CL.Submitted"))),
    case("incorrect status forwarding", "zero accepted as failure",
         "Fail never signals success: classification SUCCESS", (NEGATIVE, "      if Status > 0 then\n")),
    case("incorrect status forwarding", "positive status forwarded",
         "positive status 1: classification RUNTIME_FAILURE", (NEGATIVE, "      if False then\n")),

    case("premature release", "release after signaling", "release of a released or unowned event",
         (ACCEPTED, "         Code := CL.Release_Event (Owner.Item.ID);\n" + ACCEPTED)),
    case("premature release", "pending close releases", "pending close: classification SUCCESS",
         (NONTERMINAL, "               when others => null;\n")),
    case("premature release", "submitted treated as terminal", "pending close: classification SUCCESS",
         (TERMINAL, TERMINAL.replace("(Complete)", "(Complete) | Submitted"))),
    case("premature release", "finalization releases without signaling",
         "native ledger: finalization fails the event, then releases once",
         (FINAL_SIGNAL, "         Ignored.Kind := R.Success;\n"
                        "         Owner.Current := Completed;\n")),
    case("premature release", "refused finalization signal still releases",
         "native ledger: refused signal abandons the reference",
         (FINAL_SIGNAL, FINAL_SIGNAL + "         Owner.Current := Failed;\n")),

    case("repeated signaling", "resolved event signaled again", "second completion: classification RUNTIME_FAILURE",
         (ONCE, "      if Owner.Current = Closed then\n")),
    case("repeated signaling", "two native signals", "native ledger: complete then release",
         (SIGNAL, SIGNAL + "      Code := CL.Set_User_Event_Status (Owner.Item.ID, Status);\n"
                           "      Code := CL.Success;\n")),

    case("implicit success", "finalization completes", "native ledger: finalization fails the event",
         (FINAL_SIGNAL, "         Complete (Owner, Ignored);\n")),
    case("implicit success", "close completes", "pending close: classification SUCCESS",
         (NONTERMINAL, "               when others => Complete (Owner, Result);\n")),
    case("implicit success", "refused signal resolves the owner", "no fabricated success",
         (SIGNAL, SIGNAL + "      Owner.Current := Resolved;\n")),
    case("implicit success", "refused signal reports success", "refused completion: classification SUCCESS",
         (SIGNAL_FAILURE, SIGNAL_FAILURE.replace("Failure (Code)", "(R.Success, (True, Code))"))),
    case("implicit success", "null success accepted", "success with a null event: classification SUCCESS",
         (CONTRADICTION, "      elsif ID /= CL.Null_Event and then Code /= CL.Success then\n")),
    case("implicit success", "unwritten status ignored", "status never written: no native status",
         (UNWRITTEN, "      if False then\n")),

    case("wrong identity", "borrow returns the latest event", "native ledger: exact borrowed identities in order",
         LATEST, REMEMBER,
         (BORROW, "   function Borrow (Owner : User_Event) return Identity is\n"
                  "     (if Owner.Current = Closed then Owner.Item else Latest);\n")),
    case("wrong identity", "signal targets the latest event", "independent gates",
         LATEST, REMEMBER, (SIGNAL, SIGNAL.replace("Owner.Item.ID", "Latest.ID"))),
    case("wrong identity", "shared creation status storage", "concurrent callers share storage or identity",
         (USES, USES + "   Shared_Code : aliased CL.Int;\n"),
         (CODE_DECL, "      Code : CL.Int renames Shared_Code;\n"),
         (CREATE_BEGIN, CREATE_BEGIN.replace("   begin\n", "   begin\n      Shared_Code := Unwritten;\n"))),

    case("lost native status", "creation status dropped", "failed creation: exact native status",
         (CREATE_FAILURE, CREATE_FAILURE.replace("Failure (Code)", "(R.Runtime_Failure, No_Status)"))),
    case("lost native status", "signal status replaced", "refused completion: exact native status",
         (SIGNAL_FAILURE, SIGNAL_FAILURE.replace("Failure (Code)", "Failure (CL.Invalid_Operation)"))),
    case("lost native status", "successful signal status dropped", "complete: exact native status",
         (ACCEPTED, ACCEPTED.replace("(True, Code)", "No_Status"))),
    case("lost native status", "close query status dropped", "close query failure: exact native status",
         (QUERY_FAILURE, QUERY_FAILURE.replace("Status.Status)", "No_Status)"))),
    case("lost native status", "release failure hidden", "refused release 1: classification SUCCESS",
         (RELEASE_FAILURE, RELEASE_FAILURE.replace("Failure (Code)", "(R.Success, No_Status)"))),

    case("incorrect reference accounting", "release skipped", "native ledger: complete then release",
         (RELEASE, RELEASE.replace("CL.Release_Event (Owner.Item.ID)", "CL.Success"))),
    case("incorrect reference accounting", "refused release forgets ownership", "refused release keeps ownership",
         (RELEASE_FAILURE, RELEASE_FAILURE.replace("         Result :=", "         Owner.Current := Closed;\n         Result :="))),
    case("incorrect reference accounting", "extra creation retain", "native ledger: one creation, nothing else",
         (ACQUIRE, ACQUIRE + "         Code := CL.Retain_Event (ID);\n")),
    case("incorrect reference accounting", "unowned creation reply released",
         "release of a released or unowned event",
         (CONTRADICTED, CONTRADICTED + "         if ID /= CL.Null_Event then\n"
                                       "            Code := CL.Release_Event (ID);\n         end if;\n")),
    case("incorrect reference accounting", "finalization retries the release",
         "native ledger: one finalization release attempt",
         (FINAL_CLOSE, "      Close (Owner, Ignored);\n      if Owner.Current /= Unsignaled then\n"
                       "         Close (Owner, Ignored);\n      end if;\n   exception")),
)


TRANSFERS = "src/opencl-events-transfers.adb"
PENDING_RELEASE = "queue released while a waited-on user event is pending"
DEFER = "            if On_Rejection = Defer_Release then\n"
DEFERRED = "               Result.Rollback_Deferred := True;\n"
DEBT = DEFERRED + "               Owner.Current := Cleanup_Debt;\n"
FINAL_DEBT = "      if Owner.Current = Cleanup_Debt and then Owner.Submission.Rollback_Deferred then\n"
WAIT_GUARD = "Failed_Needs_Sync then\n         return;\n      end if;\n      List := Owner.Completion.ID;\n"


def transfer(category, label, diagnostic, *changes):
    return case(category, label, diagnostic, *changes, path=TRANSFERS)


# OPENCL-020-R1: rejected nonblocking transfers while user events are pending.
ROLLBACK_CASES = (
    transfer("prohibited pending release", "deferred policy releases at once", PENDING_RELEASE,
             (DEFER, "            if False then\n")),
    transfer("prohibited pending release", "safety inferred from the dependency list", PENDING_RELEASE,
             (DEFER, DEFER.replace("Defer_Release then", "Defer_Release and then After'Length > 0 then"))),
    transfer("premature cleanup", "finalization releases deferred debt", PENDING_RELEASE,
             (FINAL_DEBT, "      if False then\n")),
    transfer("premature cleanup", "wait releases deferred debt", PENDING_RELEASE,
             (WAIT_GUARD, WAIT_GUARD.replace(
                 "Failed_Needs_Sync then\n",
                 "Failed_Needs_Sync then\n"
                 "         if Owner.Current = Cleanup_Debt then\n"
                 "            declare\n"
                 "               Early : Cleanup_Result;\n"
                 "            begin\n"
                 "               Close (Owner, Early);\n"
                 "            end;\n"
                 "         end if;\n", 1))),
    transfer("premature cleanup", "deferred owner reported empty", "deferred reference retained as cleanup debt",
             (DEBT, DEBT.replace("Cleanup_Debt", "Empty"))),
    transfer("premature cleanup", "deferred reference forgotten", "deferred reference retained as cleanup debt",
             (DEBT, DEBT + "               Owner.Queue := CL.Null_Command_Queue;\n")),
    transfer("premature cleanup", "refused deferred release forgets ownership",
             "refused deferred release keeps ownership",
             ("         if Result.Queue_Release.Kind = R.Success then\n", "         if True then\n")),
    transfer("lost native status", "deferred rejection replaces the enqueue status",
             "original native enqueue status",
             (DEFERRED, DEFERRED + "               Result.Acquisition := Native (CL.Out_Of_Resources);\n")),
    transfer("lost native status", "deferral not reported", "no rollback release called",
             (DEFERRED, "               null;\n")),
    transfer("changed default policy", "every rejection defers", "ordinary rejection releases at once",
             (DEFER, "            if True then\n")),
)


BUILD_CASES = (
    case("ownership copying", "assignment of a user event owner",
         "(left hand of assignment must not be limited|assignment.*limited type)",
         ("         New_Gate (Other, Parent);\n         Forget;\n",
          "         New_Gate (Other, Parent);\n         Other := Gate;\n         Forget;\n"),
         link=True, path=DRIVER),
)


def qualify(mode, cases, totals):
    main = f"user_event_{mode}"
    with TemporaryDirectory(prefix=f"opencl-user-event-{mode}-") as temp:
        for index, (category, label, diagnostic, edits, link) in enumerate(
                (("control", "unmodified", None, (), False), *cases)):
            root = Path(temp) / str(index)
            root.mkdir()
            for name in ("alire.toml", "opencl_ada.gpr"):
                shutil.copy2(ROOT / name, root)
            shutil.copytree(ROOT / "src", root / "src")
            shutil.copytree(ROOT / "upstream/khronos/headers", root / "upstream/khronos/headers")
            test = root / "tests/user_events"
            test.mkdir(parents=True)
            for name in ("alire.toml", "user_event_tests.gpr"):
                shutil.copy2(ROOT / "tests/user_events" / name, test)
            shutil.copytree(ROOT / "tests/user_events" / mode, test / mode)
            for path, changes in edits:
                mutate(root, path, changes)
            run(["alr", "-n", "build", "--", f"-XUSER_EVENT_TEST_MODE={mode}"], test, diagnostic if link else None)
            if not link:
                run(["timeout", "60", f"./bin/{main}"], test, diagnostic)
            print(f"PASS: user event {mode}: {label}: " +
                  ("build rejection" if link else "intended runtime rejection" if diagnostic else "unmodified passed"),
                  flush=True)
            totals[category] += 1
            shutil.rmtree(root)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    totals = Counter()
    qualify("abi", ABI_CASES, totals)
    qualify("mock", (*MOCK_CASES, *ROLLBACK_CASES, *BUILD_CASES), totals)
    for name, count in sorted(totals.items()):
        print(f"  {count:3} {name}")
    print(f"PASS: {sum(totals.values())} user event mutation/control cases")
