#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""OPENCL-023: only the named oracle diagnostic kills each mutant."""

from pathlib import Path
import resource
import shutil
import signal
import subprocess
from tempfile import TemporaryDirectory

from qualify_abi_mutations import ROOT, run
from qualify_context_mutations import mutate

RAW = "src/opencl-raw.ads"
BODY = "src/opencl-kernels-argument_info.adb"
QUERIES = "src/opencl-queries.adb"
TESTS = Path("tests/kernel_argument_info")
LAYOUT = "argument layouts or constants"

ABI = (
    ("name selector", RAW, "Kernel_Arg_Info := 16#119A#", "Kernel_Arg_Info := 16#1198#", LAYOUT),
    ("address selector", RAW, "Kernel_Arg_Info := 16#1196#", "Kernel_Arg_Info := 16#1197#", LAYOUT),
    ("wrong error", RAW, "Kernel_Arg_Info_Not_Available : constant Int := -19",
     "Kernel_Arg_Info_Not_Available : constant Int := -18", LAYOUT),
    ("narrow bitfield", RAW, "Kernel_Arg_Type_Qualifier is new Interfaces.Unsigned_64",
     "Kernel_Arg_Type_Qualifier is new Interfaces.Unsigned_32", LAYOUT),
    *((f"wide {name}", RAW, f"Kernel_Arg_{name} is new Interfaces.Unsigned_32",
       f"Kernel_Arg_{name} is new Interfaces.Unsigned_64", LAYOUT)
      for name in ("Info", "Address_Qualifier", "Access_Qualifier")),
)
MOCK = (
    ("forward wrong text index", BODY, "Text (Owner, Index, Budget, CL.Kernel_Arg_Name)",
     "Text (Owner, 0, Budget, CL.Kernel_Arg_Name)", "argument index forwarding"),
    ("off by one", BODY, "Index >= Argument_Index", "Index > Argument_Index", "argument index validation"),
    ("omit validation", BODY, "elsif Index >=", "elsif False and then Index >=", "argument index validation"),
    ("swap spaces", BODY, "=> Constant_Space,", "=> Local,", "address decoding"),
    ("erase access", BODY, "=> Read_Write,", "=> No_Access_Qualifier,", "access decoding"),
    ("unknown is none", BODY, "=> Unknown_Access));", "=> No_Access_Qualifier));", "unknown access"),
    ("volatile as restrict", BODY, "Value and CL.Kernel_Arg_Type_Volatile",
     "Value and CL.Kernel_Arg_Type_Restrict", "flag decoding"),
    ("mask future bits", BODY, "Native       => Value,", "Native       => Value and Known,", "complete mask"),
    ("drop high unknown bits", BODY, "Value and not Known", "Value and not Known and 255", "complete mask"),
    ("name instead of type", BODY, "Budget, CL.Kernel_Arg_Type_Name)", "Budget, CL.Kernel_Arg_Name)", "exact type"),
    ("accept embedded NUL", QUERIES, "if Buffer.Data (Index) = C.nul then",
     "if Buffer.Data (Index) = C.nul then Buffer.Data (Index) := C.To_C ('?'); end if;\n"
     "                     if Buffer.Data (Index) = C.nul then", "malformed text 22"),
    ("ignore bytes", BODY, "Query'Access, Budget.Max_Information_Bytes, Budget.Max_Attempts",
     "Query'Access, CL.Size_T'Last, Budget.Max_Attempts", "string budget"),
    ("ignore fixed limit", BODY, "Fetch (Query'Access, Budget.Max_Information_Bytes)",
     "Fetch (Query'Access, CL.Size_T'Last)", "word budget"),
    ("extra attempt", BODY, "Budget.Max_Attempts);", "Budget.Max_Attempts + 1);", "attempt count"),
    ("unwritten accepted", BODY, "Word, Word'Last, Valid", "Word, 0, Valid", "malformed word 6"),
    ("discard native code", BODY, "Output.Failed (Reply.Kind, Reply.Status)",
     "Output.Failed (Reply.Kind)", "unavailable word"),
    ("discard count code", BODY, "return (Count.Kind, Count.Status);",
     "return (Count.Kind, (Present => False));", "count status"),
    ("index means unavailable", BODY, "Status.Code = CL.Kernel_Arg_Info_Not_Available",
     "Status.Code = CL.Invalid_Arg_Index", "unavailable classification"),
    ("retain during observation", BODY, "Count := Read_Count",
     "if CL.Retain_Kernel (Borrow (Owner)) /= CL.Success then raise Program_Error; end if;\n"
     "      Count := Read_Count", "unexpected kernel retain"),
    ("assign during observation", BODY, "Count := Read_Count",
     "if CL.Set_Kernel_Arg (Borrow (Owner), Index, 1, System.Null_Address) /= CL.Success then\n"
     "         raise Program_Error; end if;\n      Count := Read_Count", "unexpected assignment or kernel identity"),
)


C_CHECKS = {"argument index forwarding", "argument index validation",
            "unexpected kernel retain", "unexpected assignment or kernel identity"}


def run_oracle(command, root, mode, diagnostic, timeout=30):
    # Run the binary directly: a timeout or failed launch raises, and signal
    # deaths cannot be confused with a program exiting with 128 + signal.
    result = subprocess.run(command, cwd=root, capture_output=True, text=True, timeout=timeout)
    code = result.returncode
    lines = [line for line in result.stderr.splitlines() if line]
    if diagnostic is None:
        accepted = code == 0
    elif diagnostic in C_CHECKS:
        # The C fixture aborts. GNAT can intercept SIGABRT and raise instead.
        message = f"argument mock: {diagnostic}"
        accepted = mode == "mock" and (
            (code == -signal.SIGABRT and lines == [message]) or
            (code == 1 and lines == [message, "raised PROGRAM_ERROR : unhandled signal"]))
    else:
        # Only the mock prints the label before raising Program_Error.
        expected = [diagnostic] if mode == "mock" else []
        accepted = code == 1 and lines == [*expected, f"raised PROGRAM_ERROR : {diagnostic}"]
    if not accepted or (diagnostic is not None and result.stdout):
        raise RuntimeError(f"{command}: unexpected oracle exit {code}; expected {diagnostic!r}\n"
                           f"{result.stdout}{result.stderr}")


def qualify(mode, cases):
    with TemporaryDirectory(prefix=f"opencl-arg-info-{mode}-") as directory:
        for index, (label, path, old, new, diagnostic) in enumerate((("control", None, None, None, None), *cases)):
            root = Path(directory) / str(index)
            test = root / TESTS
            test.mkdir(parents=True)
            for name in ("alire.toml", "opencl_ada.gpr", TESTS / "alire.toml", TESTS / "kernel_argument_info_tests.gpr"):
                shutil.copy2(ROOT / name, root / name)
            for tree in ("src", "upstream/khronos/headers", TESTS / mode):
                shutil.copytree(ROOT / tree, root / tree)
            if mode == "mock":
                fixture = Path("tests/arguments/mock/argument_fixture.c")
                (root / fixture.parent).mkdir(parents=True)
                shutil.copy2(ROOT / fixture, root / fixture)
            if path:
                mutate(root, path, ((old, new),))
            run(["alr", "-n", "build", "--", f"-XKERNEL_ARGUMENT_INFO_TEST_MODE={mode}"], test)
            run_oracle([f"./bin/kernel_argument_info_{mode}"], test, mode, diagnostic)
            print(f"PASS: kernel argument info {mode}: {label}: {diagnostic or 'unmodified passed'}", flush=True)
            shutil.rmtree(root)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    qualify("abi", ABI)
    qualify("mock", MOCK)
    print(f"PASS: {len(ABI) + len(MOCK)} mutations and 2 controls")
