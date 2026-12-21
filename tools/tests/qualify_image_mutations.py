#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""OPENCL-017 negative controls: each defect must reach its intended diagnostic.

Edits are applied to disposable copies, never the checkout. ABI defects are
judged by the independent pinned-header C oracle (image_oracle.c) or the
linker; behavior defects by the deterministic image fixture (image_fixture.c
with reference and byte accounting, and image_mock.adb). Each mode starts
with one unmodified control, which must pass. A build failure, timeout or any
other diagnostic does not count as detection.
"""

from pathlib import Path
import resource
import shutil
from tempfile import TemporaryDirectory

from qualify_abi_mutations import ROOT, run
from qualify_context_mutations import mutate

RAW = "src/opencl-raw.ads"
BODY = "src/opencl-images.adb"
ABI = "tests/images/abi/image_abi.adb"

READ_FORMALS = ("      Origin                  : access constant Size_T;\n"
                "      Region                  : access constant Size_T;\n"
                "      Row_Pitch               : Size_T;\n")
DESC_SIZES = ("      Image_Type        : Mem_Object_Type;\n      Image_Width       : Size_T;\n"
              "      Image_Height      : Size_T;\n      Image_Depth       : Size_T;\n")

ABI_CASES = (
    ("image format field order", [(RAW, (("      Image_Channel_Order     : Channel_Order;\n"
                                          "      Image_Channel_Data_Type : Channel_Type;\n",
                                          "      Image_Channel_Data_Type : Channel_Type;\n"
                                          "      Image_Channel_Order     : Channel_Order;\n"),))],
     "image format field offsets", False),
    ("channel order width", [(RAW, (("type Channel_Order is new Interfaces.Unsigned_32;",
                                     "type Channel_Order is new Interfaces.Unsigned_16;"),)),
        # Keep the driver buildable; the oracle must reject the narrowed layout.
        (ABI, (("Listed (N).Image_Channel_Order = 16#8000_0000# + CL.Channel_Order (N)",
                "Listed (N).Image_Channel_Order = CL.Channel_Order (N)"),))],
     "image format layout|image format field|image scalar layout", False),
    ("descriptor width/height field order", [(RAW, ((DESC_SIZES, DESC_SIZES.replace(
        "Image_Width       : Size_T;\n      Image_Height ", "Image_Height      : Size_T;\n      Image_Width  ")),))],
     "image descriptor field offsets", False),
    ("descriptor native size_t narrowed", [(RAW, ((DESC_SIZES, DESC_SIZES.replace(
        "Image_Depth       : Size_T;", "Image_Depth       : UInt;")),)),
        (ABI, (("Image_Depth => Large + 3,", "Image_Depth => 3,"),
               ("others => 0);", "Image_Depth => 0, others => 0);")))],
     "image descriptor layout|image descriptor field", False),
    ("descriptor memory member dropped", [(RAW, (("      Num_Samples       : UInt;\n      Mem_Object        : Mem;\n",
                                                   "      Num_Samples       : UInt;\n"),)),
        ("src/opencl-images.adb", ((", Mem_Object => CL.Null_Mem);", ");"),)),
        (ABI, (("Mem_Object => CL.Null_Mem, ", ""), (",\n         Mem_Object => Object (1));", ");"),
               (", C.unsigned (Sample.Mem_Object'Position)]", ", 0]"),
               (", C.unsigned (Sample.Mem_Object'Size)]", ", 0]")))],
     "image descriptor layout", False),
    ("wrong channel order value", [(RAW, (("Order_RGBA : constant Channel_Order := 16#10B5#;",
                                           "Order_RGBA : constant Channel_Order := 16#10B6#;"),))],
     "channel order values", False),
    ("wrong channel data type value", [(RAW, (("Float_Channel : constant Channel_Type := 16#10DE#;",
                                               "Float_Channel : constant Channel_Type := 16#10DD#;"),))],
     "channel data type values", False),
    ("legacy 2D width/height substitution", [(ABI, (("Image_Width => Large + 11, Image_Height => Large + 12,",
                                                     "Image_Width => Large + 12, Image_Height => Large + 11,"),))],
     "legacy 2D width/height/pitch ABI", False),
    ("truncated native pitch", [(RAW, ((READ_FORMALS, READ_FORMALS.replace("Row_Pitch               : Size_T;",
                                                                            "Row_Pitch               : UInt;")),)),
        (BODY, (("                     when From_Image => CL.Enqueue_Read_Image\n"
                 "                       (Q.Borrow (Queue), Owner.ID, CL.True_Value, Origin (1)'Access, Region (1)'Access,\n"
                 "                        Row, 0,",
                 "                     when From_Image => CL.Enqueue_Read_Image\n"
                 "                       (Q.Borrow (Queue), Owner.ID, CL.True_Value, Origin (1)'Access, Region (1)'Access,\n"
                 "                        CL.UInt'Mod (Row), 0,"),)),
        (ABI, (("Row_Pitch => Large + 47,", "Row_Pitch => CL.UInt'Mod (Large + 47),"),))],
     "read image pitch ABI", False),
    ("origin/region pointers swapped", [(ABI, (("Origin => Origin (1)'Access, Region => Region (1)'Access,\n"
                                                "                                         Row_Pitch",
                                                "Origin => Region (1)'Access, Region => Origin (1)'Access,\n"
                                                "                                         Row_Pitch"),))],
     "origin/region pointer forwarding", False),
    ("event output not forwarded", [(ABI, (("Event_Wait_List => Waits (1)'Access, Event_Ret => Output'Access) =\n"
                                            "                  CL.Exec_Status_Error_For_Events_In_Wait_List",
                                            "Event_Wait_List => Waits (1)'Access, Event_Ret => null) =\n"
                                            "                  CL.Exec_Status_Error_For_Events_In_Wait_List"),))],
     "event pointer forwarding", False),
    ("incorrect native symbol", [(RAW, (('External_Name => "clCreateImage"', 'External_Name => "clCreateImages"'),))],
     "undefined reference.*clCreateImages", True),
)

TRANSFER = ("                       (Q.Borrow (Queue), Owner.ID, CL.True_Value, Origin (1)'Access, Region (1)'Access,\n"
            "                        Row, 0, Data, 0, null, null),\n")
BEHAVIOR = (
    ("width/height substitution", (("Image_Width => Width, Image_Height => Height,",
                                    "Image_Width => Height, Image_Height => Width,"),),
     "wrong image width/height"),
    ("wrong channel data type", (("when RGBA_Float32       => (Order => CL.Order_RGBA, Data_Type => CL.Float_Channel)",
                                  "when RGBA_Float32       => (Order => CL.Order_RGBA, Data_Type => CL.Half_Float)"),),
     "managed format policy differs from cl.h"),
    ("wrong channel order", (("when R_Unsigned_Int8    => (Order => CL.Order_R, Data_Type => CL.Unsigned_Int8)",
                              "when R_Unsigned_Int8    => (Order => CL.Order_A, Data_Type => CL.Unsigned_Int8)"),),
     "managed format policy differs from cl.h"),
    ("wrong origin", (("Origin : aliased constant Origin_Region := [X, Y, 0];",
                       "Origin : aliased constant Origin_Region := [Y, X, 0];"),),
     "wrong transfer origin"),
    ("wrong region depth", (("Region : aliased constant Origin_Region := [Width, Height, 1];",
                             "Region : aliased constant Origin_Region := [Width, Height, 0];"),),
     "wrong transfer region"),
    ("missing capability validation", (("elsif Value.Value /= CL.False_Value and then Value.Value /= CL.True_Value then",
                                        "elsif False then"),),
     "ASSERTION: malformed cl_bool rejected"),
    ("format count overflow", (("         elsif Interfaces.Unsigned_64 (Count) > Interfaces.Unsigned_64 (Limit)\n"
                                "         then (Kind => R.Resource_Limit, Status => No_Status)\n", ""),),
     "unbounded format allocation reached native fill"),
    ("missing bounds check", (("elsif X > Image_W.Value or else Width > Image_W.Value - X",
                               "elsif X > Image_W.Value"),),
     "out-of-bounds region reached native transfer|unexpected transfer"),
    ("unchecked bounds sum", (("elsif X > Image_W.Value or else Width > Image_W.Value - X",
                               "elsif X + Width > Image_W.Value"),),
     "unexpected transfer|out-of-bounds region reached native transfer"),
    ("incorrect element-size calculation", (("when RGBA_Float32 => 16);", "when RGBA_Float32 => 4);"),),
     "managed element size differs from the independent layout"),
    ("missing native element-size reconciliation", (("elsif Element.Value /= Expected then", "elsif False then"),),
     "transfer after a native element-size mismatch"),
    ("incorrect host byte-count validation", (("elsif Bytes /= CL.Size_T (Length) then",
                                               "elsif Bytes < CL.Size_T (Length) then"),),
     "unexpected transfer \\(local rejection bypassed\\)"),
    ("unchecked byte-count product", (("if Width > CL.Size_T'Last / Expected\n", "if False\n"),),
     "ASSERTION: rejected at BYTE_COUNT, got IMAGE_BOUNDS"),
    ("missing context validation", (("elsif Actual.Value /= Parent.Value then", "elsif False then"),),
     "context mismatch reached native transfer"),
    ("premature release on creation", (("         Owner.ID := ID;\n         Result := Report (Code);",
                                        "         Owner.ID := ID;\n         Result := Report (CL.Release_Mem_Object (ID));"),),
     "ASSERTION: exactly one adopted reference|released too often"),
    ("owner not cleared on release", (("            Owner.ID := CL.Null_Mem;", "            null;"),),
     "ASSERTION: owner cleared"),
    ("reference dropped after failed release", (("         if Result.Kind = R.Success then\n            Owner.ID := CL.Null_Mem;",
                                                 "         if True then\n            Owner.ID := CL.Null_Mem;"),),
     "ASSERTION: failed release preserves the reference"),
    ("contradictory creation adopted", (("      elsif (ID = CL.Null_Mem) = (Code = CL.Success) then",
                                         "      elsif False then"),),
     "ASSERTION: (contradictory|success with null|failure with handle)"),
    ("fabricated success after native failure", (("State => (if Code = CL.Success then Completed else Transfer_Failed)",
                                                  "State => Completed"),),
     "ASSERTION: failed (write|read) status preserved"),
    ("failed native creation reported as success", (("      else\n         Result := Report (Code);\n      end if;\n   end Create_2D;",
                                                     "      else\n         Result := Report (CL.Success);\n      end if;\n   end Create_2D;"),),
     "ASSERTION: native creation failure"),
    ("finalization does not release", (("   begin\n      Close (Owner, Ignored);\n   exception",
                                        "   begin\n      null;\n   exception"),),
     "ASSERTION: scope finalization released"),
    ("silent legacy constructor fallback", (("      if Code = Unwritten then\n         Result := (Kind => R.Inconsistent_Response, Status => <>);",
                                             "      if Code /= CL.Success then\n         ID := CL.Create_Image_2D (Parent, Mask (Mode), "
                                             "Native_Format'Access, Width, Height, 0, System.Null_Address, Code'Access);\n"
                                             "      end if;\n      if Code = Unwritten then\n"
                                             "         Result := (Kind => R.Inconsistent_Response, Status => <>);"),),
     "legacy 2D constructor used"),
)


def qualify(mode, cases):
    with TemporaryDirectory(prefix=f"opencl-image-{mode}-") as directory:
        for i, (label, edits, diagnostic, link) in enumerate((("unmodified", (), None, False), *cases)):
            root = Path(directory) / str(i)
            root.mkdir()
            for name in ("alire.toml", "opencl_ada.gpr"):
                shutil.copy2(ROOT / name, root)
            shutil.copytree(ROOT / "src", root / "src")
            shutil.copytree(ROOT / "upstream/khronos/headers", root / "upstream/khronos/headers")
            test = root / "tests/images"
            test.mkdir(parents=True)
            for name in ("alire.toml", "image_tests.gpr"):
                shutil.copy2(ROOT / "tests/images" / name, test)
            shutil.copytree(ROOT / "tests/images" / mode, test / mode)
            for path, changes in edits:
                mutate(root, path, changes)
            run(["alr", "-n", "build", "--", f"-XIMAGE_TEST_MODE={mode}"], test, diagnostic if link else None)
            if not link:
                run(["timeout", "60", f"./bin/image_{mode}"], test, diagnostic)
            print(f"PASS: image {mode}: {label}: " +
                  ("linker rejection" if link else "intended runtime rejection" if diagnostic else "unmodified passed"),
                  flush=True)
            shutil.rmtree(root)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    qualify("abi", ABI_CASES)
    qualify("mock", [(label, [(BODY, changes)], diagnostic, False) for label, changes, diagnostic in BEHAVIOR])
