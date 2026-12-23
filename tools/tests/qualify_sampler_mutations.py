#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""OPENCL-019 negative controls: each defect must reach its intended diagnostic.

Edits are applied to disposable copies, never the checkout. ABI defects are
judged by the independent pinned-header C oracle (sampler_oracle.c) or the
linker; behavior defects by the strict native model (mix_fixture.c) with its
call ledgers. Each mode starts with unmodified controls, which must pass. A
build failure counts only for the deliberate linker cases; a timeout or any
other diagnostic does not count as detection.
"""

from collections import Counter
from pathlib import Path
import resource
import shutil
from tempfile import TemporaryDirectory

from qualify_abi_mutations import ROOT, run
from qualify_context_mutations import mutate

RAW = "src/opencl-raw.ads"
SAMPLERS = "src/opencl-samplers.adb"
KERNELS = "src/opencl-kernels.adb"
SUBMIT = "src/opencl-events-execution.adb"
EVENTS = "src/opencl-events.adb"
RUN = "src/opencl-execution.adb"
RANGES = "src/opencl-nd_ranges.adb"
ABI = "tests/samplers/abi/sampler_abi.adb"

CREATE = "(Parent, (if Normalized then CL.True_Value else CL.False_Value), Native (Mode), Native (Filter),"
CALL = "CL.Set_Kernel_Arg (Owner.ID, Index, Size, Data)"
SEND = "      Code := " + CALL + ";\n"
IMAGE_BIND = "Handle'Size / System.Storage_Unit, Handle'Address,"
SAMPLER_BIND = "Object'Size / System.Storage_Unit, Object'Address,"
MEM_RETAIN = "when Memory_Object  => CL.Retain_Mem_Object (Candidate.Memory),"
SAMPLER_RETAIN = "when Sampler_Object => CL.Retain_Sampler (Candidate.Sampler),"
SAMPLER_RELEASE = "when Sampler_Object => Code := CL.Release_Sampler (Item.Sampler);"
SHARED = ("   procedure Set_Argument\n     (Owner : in out Kernel; Index : Argument_Index; Value : Images.Image;",
          "   Shared : aliased CL.Mem := CL.Null_Mem;\n\n"
          "   protected Guard is\n      procedure Claim (Value : CL.Mem);\n      procedure Release;\n"
          "   private\n      Holders : Natural := 0;\n   end Guard;\n\n"
          "   protected body Guard is\n      procedure Claim (Value : CL.Mem) is\n      begin\n"
          "         if Holders = 0 then\n            Shared := Value;\n         end if;\n"
          "         Holders := Holders + 1;\n      end Claim;\n      procedure Release is\n      begin\n"
          "         Holders := Holders - 1;\n      end Release;\n   end Guard;\n\n"
          "   procedure Set_Argument\n     (Owner : in out Kernel; Index : Argument_Index; Value : Images.Image;")
IMAGE_ASSIGN = ("         Assign (Owner, Index, (Kind => Image), Handle'Size / System.Storage_Unit, Handle'Address,\n"
                "                 (Memory_Object, Handle), Result, Limits);\n")

SAMPLER_ASSIGN = ("         Assign (Owner, Index, (Kind => Sampler), Object'Size / System.Storage_Unit, Object'Address,\n"
                  "                 (Sampler_Object, Object), Result, Limits);\n")


def case(category, label, main, diagnostic, *edits, link=False):
    return category, label, main, diagnostic, edits, link


def body(path, *changes):
    return path, changes


ABI_CASES = (
    *(case("incorrect sampler native symbol", f"{symbol} renamed", "sampler_abi",
           f"undefined reference.*{symbol}Wrong",
           body(RAW, (f'External_Name => "{symbol}"', f'External_Name => "{symbol}Wrong"')), link=True)
      for symbol in ("clCreateSampler", "clRetainSampler", "clReleaseSampler", "clGetSamplerInfo")),
    case("incorrect sampler ABI representation", "64-bit addressing mode", "sampler_abi", "sampler ABI layout 2",
         body(RAW, ("type Addressing_Mode is new Interfaces.Unsigned_32;",
                    "type Addressing_Mode is new Interfaces.Unsigned_64;"))),
    case("incorrect sampler ABI representation", "signed filter mode", "sampler_abi", "integer signedness",
         body(RAW, ("type Filter_Mode is new Interfaces.Unsigned_32;",
                    "type Filter_Mode is new Interfaces.Integer_32;"))),
    case("incorrect sampler ABI representation", "16-bit information selector", "sampler_abi",
         "sampler ABI layout 4",
         body(RAW, ("type Sampler_Info is new Interfaces.Unsigned_32;",
                    "type Sampler_Info is new Interfaces.Unsigned_16;"))),
    case("wrong addressing or filtering constant", "clamp constant", "sampler_abi", "sampler ABI constant 5",
         body(RAW, ("Address_Clamp : constant Addressing_Mode := 16#1132#;",
                    "Address_Clamp : constant Addressing_Mode := 16#1133#;"))),
    case("wrong addressing or filtering constant", "linear constant", "sampler_abi", "sampler ABI constant 9",
         body(RAW, ("Filter_Linear : constant Filter_Mode := 16#1141#;",
                    "Filter_Linear : constant Filter_Mode := 16#1140#;"))),
    case("incorrect image-handle indirection", "image handle passed by value", "sampler_abi",
         "image handle indirection",
         body(ABI, ("Image'Size / 8, Image'Address) = CL.Success",
                    "Image'Size / 8, Indirect'Address) = CL.Success"),
              ("   Null_Image : aliased constant CL.Mem := CL.Null_Mem;\n",
               "   Null_Image : aliased constant CL.Mem := CL.Null_Mem;\n"
               "   Indirect : aliased constant System.Address := Image'Address;\n"))),
    case("incorrect sampler-handle indirection", "sampler handle passed by value", "sampler_abi",
         "sampler handle indirection",
         body(ABI, ("Sampler_Storage'Size / 8, Sampler_Storage'Address) = CL.Success",
                    "Sampler_Storage'Size / 8, Indirect'Address) = CL.Success"),
              ("   Null_Storage : aliased constant CL.Sampler := CL.Null_Sampler;\n",
               "   Null_Storage : aliased constant CL.Sampler := CL.Null_Sampler;\n"
               "   Indirect : aliased constant System.Address := Sampler_Storage'Address;\n"))),
)

OWNER_CASES = (
    case("incorrect native release family", "owner retains instead of releasing", "sampler_mock",
         "failed release preserves ownership",
         body(SAMPLERS, ("Result := Report (CL.Release_Sampler (Owner.ID));",
                         "Result := Report (CL.Retain_Sampler (Owner.ID));"))),
    case("invalid sampler combination accepted", "unnormalized repeat accepted", "sampler_mock",
         "invalid combination accepted",
         body(SAMPLERS, ("or else (not Normalized and then Mode in Repeat | Mirrored_Repeat)", "or else False"))),
    case("incorrect sampler context forwarding", "null context forwarded", "sampler_mock",
         "create sampler context",
         body(SAMPLERS, (CREATE, CREATE.replace("(Parent,", "(CL.Null_Context,")))),
    case("wrong addressing or filtering constant", "clamp modes exchanged", "sampler_mock",
         "forwarded addressing mode",
         body(SAMPLERS, ("when Clamp           => CL.Address_Clamp,",
                         "when Clamp           => CL.Address_Clamp_To_Edge,"))),
    case("wrong addressing or filtering constant", "linear forwarded as nearest", "sampler_mock",
         "forwarded filter mode",
         body(SAMPLERS, ("when Linear => CL.Filter_Linear", "when Linear => CL.Filter_Nearest"))),
    case("wrong metadata selector", "filter selector for addressing", "sampler_mock", "addressing query",
         body(SAMPLERS, ("Native_Addressing, CL.Sampler_Addressing_Mode);",
                         "Native_Addressing, CL.Sampler_Filter_Mode);"))),
    case("incorrect sampler metadata size", "one extra byte requested", "sampler_mock", "sampler information width",
         body(SAMPLERS, ("(CL.Get_Sampler_Info (Owner.ID, Selector, Capacity, Data, Written));",
                         "(CL.Get_Sampler_Info (Owner.ID, Selector, CL.Size_T'Succ (Capacity), Data, Written));"))),
)

ARGUMENT_CASES = (
    case("missing image retain", "memory retain skipped", "mixed_mock", "ledger expected \\[\\+i",
         body(KERNELS, (MEM_RETAIN, "when Memory_Object  => (if State.Kind = Image then CL.Success\n"
                        "                                           "
                        "else CL.Retain_Mem_Object (Candidate.Memory)),"))),
    case("missing sampler retain", "sampler retain skipped", "mixed_mock", "ledger expected \\[qc \\+s",
         body(KERNELS, (SAMPLER_RETAIN, "when Sampler_Object => CL.Success,"))),
    case("incorrect native release family", "sampler released as memory", "mixed_mock",
         "memory release of a non-memory identity",
         body(KERNELS, (SAMPLER_RELEASE,
                        "when Sampler_Object =>\n               declare\n"
                        "                  function Cast is new Ada.Unchecked_Conversion (CL.Sampler, CL.Mem);\n"
                        "               begin\n"
                        "                  Code := CL.Release_Mem_Object (Cast (Item.Sampler));\n"
                        "               end;"),
              ("with Ada.Unchecked_Deallocation;",
               "with Ada.Unchecked_Conversion;\nwith Ada.Unchecked_Deallocation;"))),
    case("candidate released before assignment completes", "candidate released early", "mixed_mock",
         r"ledger expected \[\+b0 =0:b0 \] got \[\+b0 -b0 =0:b0 \]",
         body(KERNELS, (SEND, "      Retry_Cleanup (Owner, Result.Cleanup);\n" + SEND))),
    case("superseded reference released before commit", "old reference released first", "mixed_mock",
         r"ledger expected \[\+b0 =0:b0 -b0 \] got \[\+b0 -b0 =0:b0 \]",
         body(KERNELS, (SEND, "      declare\n         Early : Reference := Node.Held;\n         Ignored : CL.Int;\n"
                        "      begin\n         if Early.Family = Memory_Object then\n"
                        "            Ignored := CL.Release_Mem_Object (Early.Memory);\n"
                        "            Node.Held := (Family => No_Object);\n"
                        "         end if;\n      end;\n" + SEND))),
    case("lost failed-cleanup reference", "refused sampler release forgotten", "mixed_mock",
         "failed rollback kept",
         body(KERNELS, ("         elsif Result.Kind = R.Success then\n",
                        "         elsif Result.Kind = R.Success then\n"
                        "            if Item.Family = Sampler_Object then\n"
                        "               Item := (Family => No_Object);\n"
                        "            end if;\n"))),
    case("wrong cleanup retry family", "pending sampler retried as memory", "mixed_mock",
         "memory release of a non-memory identity",
         body(KERNELS, ("      Release (Owner.Pending);\n",
                        "      if Owner.Pending.Family = Sampler_Object then\n"
                        "         declare\n"
                        "            function Cast is new Ada.Unchecked_Conversion (CL.Sampler, CL.Mem);\n"
                        "         begin\n"
                        "            Owner.Pending := (Memory_Object, Cast (Owner.Pending.Sampler));\n"
                        "         end;\n"
                        "      end if;\n"
                        "      Release (Owner.Pending);\n"),
              ("with Ada.Unchecked_Deallocation;",
               "with Ada.Unchecked_Conversion;\nwith Ada.Unchecked_Deallocation;"))),
    case("premature release after failed kernel close", "bindings released on failed close", "mixed_mock",
         "failed kernel close keeps references",
         body(KERNELS, ("            if Code /= CL.Success then\n               Result := (Kind => R.Runtime_Failure,",
                        "            if Code /= CL.Success then\n"
                        "               Owner.ID := CL.Null_Kernel;\n"
                        "               Retry_Cleanup (Owner, Result);\n"
                        "               Owner.ID := CL.Kernel (Kept);\n"
                        "               Result := (Kind => R.Runtime_Failure,"),
              ("            Code : constant CL.Int := CL.Release_Kernel (Owner.ID);\n",
               "            Kept : constant CL.Kernel := Owner.ID;\n"
               "            Code : constant CL.Int := CL.Release_Kernel (Owner.ID);\n"))),
    case("incorrect image-handle indirection", "image handle passed as value", "mixed_mock",
         "exact object handle indirection",
         body(KERNELS, (IMAGE_BIND, IMAGE_BIND.replace("Handle'Address", "As_Address (Handle)")),
              ("package body OpenCL.Kernels is\n",
               "package body OpenCL.Kernels is\n"
               "   function As_Address is new Ada.Unchecked_Conversion (Raw.Mem, System.Address);\n"),
              ("with Ada.Unchecked_Deallocation;",
               "with Ada.Unchecked_Conversion;\nwith Ada.Unchecked_Deallocation;"))),
    case("incorrect sampler-handle indirection", "sampler handle passed as value", "mixed_mock",
         "exact object handle indirection",
         body(KERNELS, (SAMPLER_BIND, SAMPLER_BIND.replace("Object'Address", "As_Address (Object)")),
              ("package body OpenCL.Kernels is\n",
               "package body OpenCL.Kernels is\n"
               "   function As_Address is new Ada.Unchecked_Conversion (Raw.Sampler, System.Address);\n"),
              ("with Ada.Unchecked_Deallocation;",
               "with Ada.Unchecked_Conversion;\nwith Ada.Unchecked_Deallocation;"))),
    case("incorrect native argument size", "image size quadrupled", "mixed_mock", "exact object argument size",
         body(KERNELS, (IMAGE_BIND, IMAGE_BIND.replace("System.Storage_Unit,", "System.Storage_Unit * 4,")))),
    case("incorrect native argument size", "sampler size doubled", "mixed_mock", "exact object argument size",
         body(KERNELS, (SAMPLER_BIND, SAMPLER_BIND.replace("System.Storage_Unit,", "System.Storage_Unit * 2,")))),
    case("incorrect readiness state", "sampler not counted as assigned", "mixed_mock", "-> A_SAMPLER 1 ready",
         body(KERNELS, ("Scalar | Buffer | Local_Memory | Image | Sampler then",
                        "Scalar | Buffer | Local_Memory | Image then"))),
    case("shared concurrent native handle storage", "image handle shared between callers", "mixed_mock",
         "concurrent callers share native handle storage",
         body(KERNELS, SHARED,
              (IMAGE_ASSIGN, "         Guard.Claim (Handle);\n" +
               IMAGE_ASSIGN.replace("Handle'Address", "Shared'Address") + "         Guard.Release;\n"))),
    case("shared concurrent native handle storage", "sampler handle shared between callers", "mixed_mock",
         "concurrent callers share native handle storage",
         body(KERNELS,
              (SHARED[0], SHARED[1].replace("CL.Mem", "CL.Sampler")
               .replace("CL.Null_Mem", "CL.Null_Sampler")),
              (SAMPLER_ASSIGN, "         Guard.Claim (Object);\n" +
               SAMPLER_ASSIGN.replace("Object'Address", "Shared'Address") + "         Guard.Release;\n"))),
)

LIFETIME_CASES = (
    case("premature destruction of an in-flight resource", "no retention for asynchronous commands",
         "lifetime_mock", "accepted launch holds its samplers",
         body(SUBMIT, ("         Retain_Samplers (Held, Outcome);\n         if Outcome.Kind /= R.Success then",
                       "         Held := null;\n         Outcome := (Kind => R.Success, Status => <>);\n"
                       "         if CL.UInt'Pos (Count) > 1000 then\n"
                       "            Retain_Samplers (Held, Outcome);\n         end if;\n"
                       "         if Outcome.Kind /= R.Success then"))),
    case("premature destruction of an in-flight resource", "pending event releases its samplers",
         "lifetime_mock", "close of a pending command released samplers",
         body(EVENTS, ("elsif Status.Value.State not in Complete | Failed then", "elsif False then"))),
    case("premature destruction of an in-flight resource", "finalization releases a pending sampler",
         "lifetime_mock", "pending event finalization: references",
         body(EVENTS, ("         Abandon_Holds (Owner.Held);\n",
                       "         Release_Holds (Owner.Held, Ignored);\n"))),
    case("premature destruction of an in-flight resource", "untracked command releases its samplers",
         "lifetime_mock", "untracked command keeps its sampler references",
         body(SUBMIT, ("            Abandon_Holds (Held);\n",
                       "            Release_Holds (Held, Result.Sampler_Cleanup);\n"))),
    case("premature destruction of an in-flight resource", "unknown completion keeps nothing",
         "lifetime_mock", "unknown completion: COMPLETION_UNKNOWN",
         body(RUN, ("            Report.Abandoned_Samplers := Retained;\n", "            Release_Retained;\n"))),
    case("premature destruction of an in-flight resource", "contradictory event releases its samplers",
         "lifetime_mock", "contradictory event keeps its sampler references",
         body(SUBMIT, ("elsif Outcome.Kind = R.Inconsistent_Response then",
                       "elsif Outcome.Kind = R.Inconsistent_Response and then Outcome.Status.Code = CL.Success then"))),
    case("premature destruction of an in-flight resource", "synchronous launch retains nothing",
         "lifetime_mock", "completed run: ledger expected",
         body(RUN, ("while Retained < Bound'Length loop", "while Retained > Bound'Length loop"))),
    case("unreported or leaked sampler reference", "asynchronous abandonment not reported",
         "lifetime_mock", "untracked command keeps its sampler references",
         body(SUBMIT, ("Result.Abandoned_Samplers := (if Held = null then 0 else Held'Length);",
                       "Result.Abandoned_Samplers := 0;"))),
    case("unreported or leaked sampler reference", "completed run keeps its references",
         "lifetime_mock", "completed run: ledger expected",
         body(RUN, ("         if Completion = CL.Success then\n            Release_Retained;\n",
                    "         if Completion = CL.Success then\n            null;\n"))),
    case("unreported or leaked sampler reference", "refused synchronous release not counted",
         "lifetime_mock", "rejected run, refused release",
         body(RUN, ("Report.Abandoned_Samplers := Report.Abandoned_Samplers + 1;", "null;"))),
    case("incorrect launch after refused retention", "refused synchronous retain ignored",
         "lifetime_mock", "partial retain",
         body(RUN, ("if Code /= CL.Success then\n               Report.Rejected_At",
                    "if Code /= CL.Success and then Retained > 1000 then\n               Report.Rejected_At"))),
    case("allocation after native acquisition", "argument bookkeeping allocated after retain",
         "lifetime_mock", "image assignment allocates after acquisition",
         body(KERNELS, ("         Owner.Pending := Candidate;\n",
                        "         Owner.Pending := Candidate;\n"
                        "         declare\n"
                        "            Late : constant Entry_Access := new Argument_Entry'(Node.all);\n"
                        "         begin\n"
                        "            pragma Assert (Late /= null);\n"
                        "         end;\n"))),
    case("allocation after native acquisition", "launch bookkeeping allocated after retain",
         "lifetime_mock", "asynchronous launch allocates after acquisition",
         body(SUBMIT, ("         end loop;\n      end Retain_Samplers;\n",
                       "         end loop;\n         Held := new Sampler_Holds'(Held.all);\n      end Retain_Samplers;\n"))),
)


def qualify(mode, cases, counts):
    mains = list(dict.fromkeys(item[2] for item in cases))
    controls = [case("unmodified control", f"{main} unmodified", main, None) for main in mains]
    with TemporaryDirectory(prefix=f"opencl-sampler-{mode}-") as directory:
        for index, (category, label, main, diagnostic, edits, link) in enumerate((*controls, *cases)):
            root = Path(directory) / str(index)
            root.mkdir()
            for name in ("alire.toml", "opencl_ada.gpr"):
                shutil.copy2(ROOT / name, root)
            shutil.copytree(ROOT / "src", root / "src")
            shutil.copytree(ROOT / "upstream/khronos/headers", root / "upstream/khronos/headers")
            test = root / "tests/samplers"
            test.mkdir(parents=True)
            for name in ("alire.toml", "sampler_tests.gpr"):
                shutil.copy2(ROOT / "tests/samplers" / name, test)
            shutil.copytree(ROOT / "tests/samplers" / mode, test / mode)
            for path, changes in edits:
                mutate(root, path, changes)
            run(["alr", "-n", "build", "--", f"-XSAMPLER_TEST_MODE={mode}"], test, diagnostic if link else None)
            if not link:
                run(["timeout", "60", f"./bin/{main}"], test, diagnostic)
            print(f"PASS: sampler {mode}: {label}: " +
                  ("linker rejection" if link else "intended runtime rejection" if diagnostic else "unmodified passed"),
                  flush=True)
            counts[category] += 1
            shutil.rmtree(root)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    totals = Counter()
    qualify("abi", ABI_CASES, totals)
    qualify("mock", (*OWNER_CASES, *ARGUMENT_CASES, *LIFETIME_CASES), totals)
    for name, count in sorted(totals.items()):
        print(f"  {count:3} {name}")
    print(f"PASS: {sum(totals.values())} sampler mutation/control cases")
