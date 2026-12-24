#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Require specific program ABI and behavior failures in disposable copies."""

from pathlib import Path
import resource
import shutil
from tempfile import TemporaryDirectory

from qualify_abi_mutations import ROOT, run
from qualify_context_mutations import mutate

RAW = "src/opencl-raw.ads"
BODY = "src/opencl-programs.adb"
SPEC = "src/opencl-programs.ads"
DRIVER = "tests/programs/abi/program_abi.adb"
CALLBACK = "tests/programs/abi/program_callback"


def edit(path, old, new):
    return path, ((old, new),)


ABI = (
    ("program handle layout", [edit(RAW, "type Program is new System.Address;",
                                    "type Program is new Interfaces.Unsigned_32;"),
                               edit(RAW, "Program (System.Null_Address)", "0")], "program handle layout"),
    ("unsigned build status", [(RAW, (("type Build_Status is new Interfaces.Integer_32;",
                                       "type Build_Status is new Interfaces.Unsigned_32;"),
                                      *((f": constant Build_Status := {n};",
                                         f": constant Build_Status := Build_Status'Mod ({n});")
                                        for n in (-1, -2, -3))))], "signed build status range"),
    ("narrow source length", [edit(RAW, "Lengths     : access constant Size_T;", "Lengths     : access constant UInt;"),
                              edit(BODY, "Length : aliased constant CL.Size_T := CL.Size_T (Source'Length);",
                                   "Length : constant CL.Size_T := CL.Size_T (Source'Length);\n"
                                   "            Narrow : aliased constant CL.UInt := CL.UInt (Length);"),
                              edit(BODY, "Lengths => Length'Access", "Lengths => Narrow'Access"),
                              edit(DRIVER, "of aliased CL.Size_T with Convention", "of aliased CL.UInt with Convention"),
                              edit(DRIVER, "[Large + 3, Large + 7]", "[3, 0, 7, 0]")], "source length width/stride"),
    ("source pointer array forwarding", [edit(DRIVER, "Strings => Pointers (1)'Access",
                                              "Strings => Pointers (2)'Access")], "source pointer array forwarding"),
    ("source count forwarding", [edit(DRIVER, "Count => 2, Strings", "Count => 1, Strings")], "source count forwarding"),
    ("device list forwarding", [edit(DRIVER, "Device_List => Devices (1)'Access",
                                     "Device_List => Devices (2)'Access")], "device list forwarding"),
    ("callback argument order", [edit(RAW, "(Item      : Program;\n      User_Data : System.Address)",
                                      "(User_Data : System.Address;\n      Item      : Program)"),
                                 *(edit(CALLBACK + ext, "(Item : OpenCL.Raw.Program; Data : System.Address)",
                                        "(Data : System.Address; Item : OpenCL.Raw.Program)")
                                   for ext in (".ads", ".adb"))], "callback argument order/convention"),
    ("external symbol", [edit(RAW, '"clGetProgramBuildInfo"', '"clGetProgramBuildInfoWrong"')],
     "undefined reference.*clGetProgramBuildInfoWrong"),
    ("build information selector", [edit(RAW, "Program_Build_Log : constant Program_Build_Info := 16#1183#;",
                                         "Program_Build_Log : constant Program_Build_Info := 16#1182#;")],
     "build information selector"),
)

SUCCESS = "               Owner.ID := ID;"
BUILD_CALL = ("Code := CL.Build_Program (Owner.ID, CL.UInt (Length), IDs.Data (1)'Access,\n"
              "                                   null, null, System.Null_Address);")
CALL_RETURN = "      return (Kind => (if Code = CL.Success then R.Success else R.Runtime_Failure), Status => (True, Code));"
OPTION_CHECK = "Fits (Interfaces.Unsigned_64 (Option_Bytes), Budget.Max_Option_Bytes, Extra => 1)"

BEHAVIOR = (
    ("missing release", [edit(BODY, "CL.Release_Program (Owner.ID)", "CL.Success")],
     "outcome SUCCESS expected RUNTIME_FAILURE"),
    ("duplicate release", [edit(BODY, "            Owner.ID := CL.Null_Program;",
                                "            if CL.Release_Program (Owner.ID) = CL.Success then null; end if;\n"
                                "            Owner.ID := CL.Null_Program;")], "unexpected program identity/lifetime"),
    ("premature release", [edit(BODY, SUCCESS, SUCCESS +
                                "\n               if CL.Release_Program (ID) = CL.Success then null; end if;")],
     "implicit build or extra attachment"),
    ("forgotten owner clear", [edit(BODY, "Owner.ID := CL.Null_Program;", "null;")], "owner not cleared"),
    ("publication after failed creation", [edit(BODY, "--  Contradictory results do not establish ownership.",
                                               "Owner.ID := ID;")], "published ownership after failed creation"),
    ("wrong program identity", [edit(BODY, "CL.Get_Program_Info (Owner.ID, Selector,",
                                     "CL.Get_Program_Info (CL.Null_Program, Selector,")],
     "unexpected program identity/lifetime"),
    ("unnecessary parent retain", [edit(BODY, SUCCESS, SUCCESS + "\n               if CL.Retain_Context "
                                         "(Contexts.Borrow (On_Context)) = CL.Success then null; end if;")],
     "unnecessary parent retain"),
    ("close on compilation failure", [edit(SPEC, "(Owner : Program; Devices :", "(Owner : in out Program; Devices :"),
                                      edit(BODY, "(Owner : Program; Devices :", "(Owner : in out Program; Devices :"),
                                      edit(BODY, CALL_RETURN, "      if Code /= CL.Success then\n"
                                           "         declare\n            Ignored : R.Outcome;\n         begin\n"
                                           "            Close (Owner, Ignored);\n         end;\n      end if;\n" + CALL_RETURN)],
     "owner closed on failed compilation"),
    ("incorrect source length", [edit(BODY, "Lengths => Length'Access", "Lengths => null")], "exact source length"),
    ("wrong source identity", [edit(BODY, "Slot := Bytes.Data (0)'Unchecked_Access;",
                                    "Bytes.Data (0) := C.To_C ('?');\n            Slot := Bytes.Data (0)'Unchecked_Access;")],
     "exact source bytes"),
    ("incorrect build device count", [edit(BODY, BUILD_CALL, BUILD_CALL.replace("CL.UInt (Length)", "0"))],
     "build device count"),
    ("wrong build device identity", [edit(BODY, "new Native_Devices'[for Item of Devices => Views.Borrow (Item)]",
                                          "new Native_Devices'[1 .. Length => CL.Null_Device]")],
     "build device identity/order"),
    ("reversed build device order", [edit(BODY, "for Item of Devices => Views.Borrow (Item)",
                                          "for Index in 1 .. Length => "
                                          "Views.Borrow (Devices (Devices'Last - (Index - 1)))")],
     "build device identity/order"),
    ("missing membership check", [edit(BODY, "if Member.Kind /= R.Success then", "if False then")],
     "unexpected build call"),
    # OPENCL-021: the sub-device ancestry path of the membership check.
    ("any sub-device treated as a member", [edit(BODY, "elsif Origin.Value.Is_Root then\n"
                                                 "               return (Kind => R.Invalid_Argument,",
                                                 "elsif Origin.Value.Is_Root then\n"
                                                 "               return (Kind => R.Success,")],
     "outcome SUCCESS expected INVALID_ARGUMENT|unexpected build call"),
    ("only the immediate device compared", [edit(BODY, "Current := Origin.Value.Parent;", "null;")],
     "outcome INCONSISTENT_RESPONSE expected INVALID_ARGUMENT"),
    ("failed parent query status dropped", [edit(BODY, "return (Origin.Kind, Origin.Status);",
                                                 "return (Kind => Origin.Kind, Status => <>);")],
     "native outcome status"),
    ("missing options terminator", [edit(BODY, "Bytes.Data (CL.Size_T (Option_Bytes)) := C.nul;",
                                          "Bytes.Data (CL.Size_T (Option_Bytes)) := C.To_C ('?');")],
     "exact build options and NUL"),
    ("missing source budget", [edit(BODY, "Fits (Interfaces.Unsigned_64 (Source'Length), Max_Source_Bytes)",
                                     "Fits (Interfaces.Unsigned_64 (Source'Length), CL.Size_T'Last)")],
     "unexpected source creation"),
    ("missing options budget", [edit(BODY, OPTION_CHECK, OPTION_CHECK.replace("Budget.Max_Option_Bytes", "CL.Size_T'Last"))],
     "unexpected build call"),
    ("non-null managed callback", [edit(BODY, "   function Build\n", "   procedure Notify (Item : CL.Program; "
                                        "Data : System.Address) with Convention => C;\n"
                                        "   procedure Notify (Item : CL.Program; Data : System.Address) is null;\n\n"
                                        "   function Build\n"),
                                  edit(BODY, "null, null, System.Null_Address);", "null, Notify'Access, System.Null_Address);")],
     "managed callback/user_data must be null"),
    ("wrong diagnostic device", [edit(BODY, "CL.Get_Program_Build_Info (Owner.ID, ID, Selector,",
                                      "CL.Get_Program_Build_Info (Owner.ID, CL.Null_Device, Selector,")],
     "outcome RUNTIME_FAILURE expected SUCCESS"),
    ("wrong diagnostic selector", [edit(BODY, "Device, CL.Program_Build_Log, Budget", "Device, CL.Program_Build_Options, Budget")],
     "diagnostic text"),
    ("loss of negative build status", [edit(BODY, "Code => Reply.Value, State =>", "Code => abs Reply.Value, State =>")],
     "signed compilation status"),
    ("missing diagnostic byte limit", [edit(BODY, "Queries.Read_String (Query'Access, Budget.Max_Information_Bytes,",
                                           "Queries.Read_String (Query'Access, CL.Size_T'Last,")],
     "outcome SUCCESS expected RESOURCE_LIMIT"),
    ("accept malformed diagnostic termination", [edit("src/opencl-queries.adb",
        "               if Written = 0 or else Buffer.Data (Written - 1) /= C.nul then",
        "               if Written > 0 then Buffer.Data (Written - 1) := C.nul; end if;\n"
        "               if Written = 0 or else Buffer.Data (Written - 1) /= C.nul then")],
     "outcome SUCCESS expected INCONSISTENT_RESPONSE"),
)


def qualify(mode, cases):
    with TemporaryDirectory(prefix=f"opencl-program-{mode}-") as directory:
        for i, (label, edits, diagnostic) in enumerate((("unmodified", (), None), *cases)):
            root = Path(directory) / str(i)
            root.mkdir()
            for name in ("alire.toml", "opencl_ada.gpr"):
                shutil.copy2(ROOT / name, root)
            shutil.copytree(ROOT / "src", root / "src")
            shutil.copytree(ROOT / "upstream/khronos/headers", root / "upstream/khronos/headers")
            test = root / "tests/programs"
            test.mkdir(parents=True)
            for name in ("alire.toml", "program_tests.gpr"):
                shutil.copy2(ROOT / "tests/programs" / name, test)
            shutil.copytree(ROOT / "tests/programs" / mode, test / mode)
            for path, changes in edits:
                mutate(root, path, changes)
            link = label == "external symbol"
            run(["alr", "-n", "build", "--", f"-XPROGRAM_TEST_MODE={mode}"], test, diagnostic if link else None)
            if not link:
                run(["timeout", "30", f"./bin/program_{mode}"], test, diagnostic)
            print(f"PASS: program {mode}: {label}: " +
                  ("linker rejection" if link else "intended runtime rejection" if diagnostic else "unmodified passed"),
                  flush=True)
            shutil.rmtree(root)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    qualify("abi", ABI)
    qualify("mock", BEHAVIOR)