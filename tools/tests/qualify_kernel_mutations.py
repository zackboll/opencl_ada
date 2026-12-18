#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Require targeted kernel ABI and lifecycle failures in disposable copies."""

from pathlib import Path
import resource
import shutil
from tempfile import TemporaryDirectory

from qualify_abi_mutations import ROOT, run
from qualify_context_mutations import mutate

RAW = "src/opencl-raw.ads"
BODY = "src/opencl-kernels.adb"
DRIVER = "tests/kernels/abi/kernel_abi.adb"
PUBLISH = "               Owner.ID := ID;"
CLEAR = "            Owner.ID := CL.Null_Kernel;"
GROUP = "CL.Get_Kernel_Work_Group_Info (Owner.ID, ID, Selector, Capacity, Data, Written)"


def raw(old, new):
    return RAW, ((old, new),)


def body(old, new):
    return BODY, ((old, new),)


def driver(old, new):
    return DRIVER, ((old, new),)


ABI = (
    ("kernel handle representation", [raw("type Kernel is new System.Address;",
                                          "type Kernel is new Interfaces.Unsigned_32;"),
                                      raw("Kernel (System.Null_Address)", "0")], "kernel handle layout"),
    ("kernel name forwarding", [driver("Kernel_Name => Name (0)'Access", "Kernel_Name => Name (1)'Access")],
     "kernel-name pointer and terminator"),
    ("creation status forwarding", [driver("Errcode_Ret => Status'Access", "Errcode_Ret => null")],
     "kernel status pointer forwarding"),
    ("selector identity", [raw("Kernel_Num_Args : constant Kernel_Info := 16#1191#;",
                               "Kernel_Num_Args : constant Kernel_Info := 16#1192#;")], "kernel constant identity"),
    ("external symbol", [raw('"clGetKernelInfo"', '"clGetKernelInfoWrong"')],
     "undefined reference.*clGetKernelInfoWrong"),
    ("native capacity width", [raw("      Param_Value_Size     : Size_T;\n"
                                    "      Param_Value          : System.Address;\n"
                                    "      Param_Value_Size_Ret : access Size_T) return Int\n"
                                    '     with Import, Convention => C, External_Name => "clGetKernelWorkGroupInfo";',
                                    "      Param_Value_Size     : UInt;\n"
                                    "      Param_Value          : System.Address;\n"
                                    "      Param_Value_Size_Ret : access Size_T) return Int\n"
                                    '     with Import, Convention => C, External_Name => "clGetKernelWorkGroupInfo";'),
                               body(GROUP, GROUP.replace("Capacity", "CL.UInt (Capacity)")),
                               driver("Large + 37, Size'Address", "CL.UInt'Mod (Large + 37), Size'Address"),
                               driver("CL.Kernel_Private_Mem_Size, Memory'Size / Unit",
                                      "CL.Kernel_Private_Mem_Size, CL.UInt (Memory'Size / Unit)"),
                               driver("CL.Kernel_Local_Mem_Size, Memory'Size / Unit",
                                      "CL.Kernel_Local_Mem_Size, CL.UInt (Memory'Size / Unit)"),
                               driver("CL.Kernel_Compile_Work_Group_Size, Dims'Size / Unit",
                                      "CL.Kernel_Compile_Work_Group_Size, CL.UInt (Dims'Size / Unit)")],
     "full-width native capacity"),
    ("native memory width", [raw("type ULong is new Interfaces.Unsigned_64;",
                                 "type ULong is new Interfaces.Unsigned_32;")], "cl_ulong width/alignment"),
    ("dimension array ordering", [driver("Dims = [Large + 1, 31, CL.Size_T'Last - 2]",
                                          "[Dims (3), Dims (2), Dims (1)] = "
                                          "K.Work_Group_Dimensions'[Large + 1, 31, CL.Size_T'Last - 2]")],
     "dimension order"),
    ("dimension array length", [driver("CL.Kernel_Compile_Work_Group_Size, Dims'Size / Unit",
                                        "CL.Kernel_Compile_Work_Group_Size, 2 * CL.Size_T'Object_Size / Unit")],
     "dimension array buffer layout"),
    ("native device forwarding", [driver("(ID, Device, CL.Kernel_Work_Group_Size",
                                          "(ID, CL.Null_Device, CL.Kernel_Work_Group_Size")],
     "kernel work-group device forwarding"),
)

MOCK = (
    ("missing release", [body("CL.Release_Kernel (Owner.ID)", "CL.Success")],
     "exact 4096-byte storage boundary"),
    ("duplicate release", [body(CLEAR, "            if CL.Release_Kernel (Owner.ID) = CL.Success then null; end if;\n"
                                + CLEAR)], "unexpected kernel identity/lifetime"),
    ("premature release", [body(PUBLISH, PUBLISH +
                                "\n               if CL.Release_Kernel (ID) = CL.Success then null; end if;")],
     "creation must keep its native kernel reference"),
    ("forgotten owner clear", [body(CLEAR, "            null;")], "kernel owner not cleared"),
    ("publication after failed creation", [body("--  An ambiguous reply establishes no reference to release.",
                                                "Owner.ID := ID;")], "published ownership after failed creation"),
    ("wrong kernel identity", [body("CL.Get_Kernel_Info (Owner.ID, Selector, Capacity, Data, Written));\n"
                                    "   begin\n      if not Is_Open (Owner) then\n         return R.Strings.Failed",
                                    "CL.Get_Kernel_Info (CL.Null_Kernel, Selector, Capacity, Data, Written));\n"
                                    "   begin\n      if not Is_Open (Owner) then\n         return R.Strings.Failed")],
     "unexpected kernel identity/lifetime"),
    ("unnecessary program retain", [body(PUBLISH, PUBLISH +
         "\n               if CL.Retain_Program (Programs.Borrow (On_Program)) = CL.Success then null; end if;")],
     "unnecessary program retain"),
    ("unnecessary context retain", [body(PUBLISH, PUBLISH +
         "\n               if CL.Retain_Context (Programs.Associated_Context (On_Program).Value) = CL.Success then null; end if;")],
     "unnecessary context retain"),
    ("releasing program during cleanup", [body("            Code : constant CL.Int := CL.Release_Kernel (Owner.ID);",
         "            Parent : constant CL.Program := Associated_Program (Owner).Value;\n"
         "            Code : constant CL.Int := CL.Release_Kernel (Owner.ID);\n"
         "            Extra : constant CL.Int := CL.Release_Program (Parent);\n"
         "            pragma Unreferenced (Extra);")], "kernel cleanup released the owner's program reference"),
    ("missing name termination", [body("Bytes.Data (Index) := C.nul;", "Bytes.Data (Index) := C.To_C ('?');")],
     "exact kernel name and NUL"),
    ("incorrect managed name forwarding", [body("Bytes.Data (0)'Access, Code'Access",
                                                 "Bytes.Data (1)'Access, Code'Access")],
     "unexpected kernel creation or name forwarding"),
    ("missing name budget", [body("Length >= Interfaces.Unsigned_64 (Max_Name_Bytes)", "False")],
     "name budget includes NUL"),
    ("accept null associated program", [body("function Live_Program (ID : CL.Program) return Boolean is (ID /= CL.Null_Program);",
                                             "function Live_Program (ID : CL.Program) return Boolean is (ID = ID);")],
     "null associated program"),
    ("wrong program identity", [body("Live_Program, Program_Identities, CL.Kernel_Program",
                                      "Live_Program, Program_Identities, CL.Kernel_Context")],
     "exact borrowed program identity"),
    ("wrong work-group selector", [body("Valid_Size, Sizes, CL.Kernel_Work_Group_Size)",
                                          "Valid_Size, Sizes, CL.Kernel_Preferred_Work_Group_Size_Multiple)")],
     "exact device and full-width group size"),
    ("wrong managed device identity", [body(GROUP, GROUP.replace("Owner.ID, ID", "Owner.ID, CL.Null_Device"))],
     "exact device and full-width group size"),
    ("narrowing local memory", [body("return Memory_Sizes.Result renames Fetch_Local;",
         "return Memory_Sizes.Result is\n"
         "      use type D.Byte_Count;\n"
         "      Reply : constant Memory_Sizes.Result := Fetch_Local (Owner, Device, Budget);\n"
         "   begin\n"
         "      if Reply.Kind /= R.Success then return Reply; end if;\n"
         "      return (Kind => R.Success, Status => <>, Value => Reply.Value mod 2 ** 32);\n"
         "   end Local_Memory_Size;")], "full-width local memory"),
    ("malformed dimensions accepted", [("src/opencl-queries.adb", (("elsif Written /= Width or else not Valid (Data) then",
         "elsif (Width /= 3 * CL.Size_T'Object_Size / System.Storage_Unit and then Written /= Width)\n"
         "        or else not Valid (Data) then"),))], "truncated compile dimensions"),
)


def qualify(mode, cases):
    with TemporaryDirectory(prefix=f"opencl-kernel-{mode}-") as directory:
        for index, (label, edits, diagnostic) in enumerate((("unmodified", (), None), *cases)):
            root = Path(directory) / str(index)
            root.mkdir()
            for path in ("alire.toml", "opencl_ada.gpr"):
                shutil.copy2(ROOT / path, root)
            for path in ("src", "upstream/khronos/headers", f"tests/kernels/{mode}"):
                shutil.copytree(ROOT / path, root / path)
            test = root / "tests/kernels"
            for path in ("alire.toml", "kernel_tests.gpr"):
                shutil.copy2(ROOT / "tests/kernels" / path, test)
            for path, changes in edits:
                mutate(root, path, changes)
            link = label == "external symbol"
            run(["alr", "-n", "build", "--", f"-XKERNEL_TEST_MODE={mode}"], test, diagnostic if link else None)
            if not link:
                run(["timeout", "30", f"./bin/kernel_{mode}"], test, diagnostic)
            print(f"PASS: kernel {mode}: {label}: " +
                  ("linker rejection" if link else "intended runtime rejection" if diagnostic else "unmodified passed"),
                  flush=True)
            shutil.rmtree(root)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    qualify("abi", ABI)
    qualify("mock", MOCK)