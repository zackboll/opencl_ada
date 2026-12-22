#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""OPENCL-018 negative controls: each defect must reach its intended diagnostic.

Edits are applied to disposable copies, never the checkout. ABI defects are
judged by the independent pinned-header C oracle (image_oracle.c) or the
linker; behavior defects by the strict image operation fixture
(image_ops_fixture.c, with call ledgers and byte effects) and
image_ops_mock.adb. Each mode starts with one unmodified control, which must
pass. A build failure counts only for the deliberate linker cases; a timeout or
any other diagnostic does not count as detection.
"""

from collections import Counter
from pathlib import Path
import resource
import shutil
from tempfile import TemporaryDirectory

from qualify_abi_mutations import ROOT, run
from qualify_context_mutations import mutate

RAW = "src/opencl-raw.ads"
SPEC = "src/opencl-images-operations.ads"
BODY = "src/opencl-images-operations.adb"
ABI = "tests/images/abi/image_abi.adb"


def swap(path, first, second):
    """Exchange two adjacent declaration lines."""
    return (path, ((first + second, second + first),))


def formal(name, kind):
    return f"      {name:<23} : {kind};\n"


POINTER = "access constant Size_T"

# (category, label, edits, diagnostic, linker rejection)
ABI_CASES = (
    *(("incorrect imported native symbol", f"{symbol} renamed",
       [(RAW, ((f'External_Name => "{symbol}"', f'External_Name => "{symbol}Wrong"'),))],
       f"undefined reference.*{symbol}Wrong", True)
      for symbol in ("clEnqueueCopyImage", "clEnqueueCopyImageToBuffer",
                     "clEnqueueCopyBufferToImage", "clEnqueueFillImage")),
    ("source/destination handle reversal", "Raw copy image handle order",
     [swap(RAW, formal("Src_Image", "Mem"), formal("Dst_Image", "Mem"))],
     "copy image source/destination handles", False),
    ("incorrect origin or region forwarding", "Raw copy image origin order",
     [(RAW, ((formal("Dst_Image", "Mem") + formal("Src_Origin", POINTER) + formal("Dst_Origin", POINTER),
              formal("Dst_Image", "Mem") + formal("Dst_Origin", POINTER) + formal("Src_Origin", POINTER)),))],
     "origin/region pointer forwarding", False),
    ("incorrect origin or region forwarding", "Raw fill origin/region order",
     [(RAW, ((formal("Fill_Color", "System.Address") + formal("Origin", POINTER) + formal("Region", POINTER),
              formal("Fill_Color", "System.Address") + formal("Region", POINTER) + formal("Origin", POINTER)),))],
     "origin/region pointer forwarding", False),
    ("incorrect buffer offset", "image-to-buffer offset narrowed",
     [(RAW, ((formal("Region", POINTER) + formal("Dst_Offset", "Size_T"),
              formal("Region", POINTER) + formal("Dst_Offset", "UInt")),)),
      (BODY, (("CL.Size_T (Destination_Offset), 0, null, null)",
               "CL.UInt'Mod (Destination_Offset), 0, null, null)"),)),
      (ABI, (("Dst_Offset => Large + 61,", "Dst_Offset => CL.UInt'Mod (Large + 61),"),))],
     "copy image to buffer byte offset ABI", False),
    ("incorrect buffer offset", "buffer-to-image offset narrowed",
     [(RAW, ((formal("Src_Offset", "Size_T") + formal("Dst_Origin", POINTER),
              formal("Src_Offset", "UInt") + formal("Dst_Origin", POINTER)),)),
      (BODY, (("CL.Size_T (Source_Offset), Origin (1)'Access", "CL.UInt'Mod (Source_Offset), Origin (1)'Access"),)),
      (ABI, (("Src_Offset => Large + 62,", "Src_Offset => CL.UInt'Mod (Large + 62),"),))],
     "copy buffer to image byte offset ABI", False),
    ("incorrect fill-color component representation", "unsigned color under-aligned",
     [(SPEC, (("of Raw.UInt\n     with Component_Size => 32, Alignment => 16",
               "of Raw.UInt\n     with Component_Size => 32, Alignment => 4"),))],
     "unsigned fill color layout", False),
    ("incorrect fill-color component representation", "float color under-aligned",
     [(SPEC, (("of Raw.Float\n     with Component_Size => 32, Alignment => 16",
               "of Raw.Float\n     with Component_Size => 32, Alignment => 4"),))],
     "float fill color layout", False),
    ("incorrect constants", "fill command type value",
     [(RAW, (("Command_Fill_Image : constant Command_Type := 16#1208#;",
              "Command_Fill_Image : constant Command_Type := 16#1207#;"),))],
     "image operation command types", False),
    ("incorrect constants", "format mismatch status value",
     [(RAW, (("Image_Format_Mismatch : constant Int := -9;", "Image_Format_Mismatch : constant Int := -8;"),))],
     "image operation status values", False),
)

COPY_GEOMETRY = ("From   : aliased constant Geometry := [Source_X, Source_Y, 0];\n"
                 "            To     : aliased constant Geometry := [Destination_X, Destination_Y, 0];\n"
                 "            Region : aliased constant Geometry := [Width, Height, 1];")
UNSIGNED = "Native : aliased constant Unsigned_Color := Color;"
FLOAT = "Native : aliased constant Float_Color := Color;"
IMAGE_CONTEXT = ("Actual : constant Context_Identities.Result := Associated_Context (Owner, Budget);\n"
                 "   begin\n      if Actual.Kind /= R.Success then\n"
                 "         return Reject (Step, Actual.Kind, Actual.Status);\n"
                 "      elsif Actual.Value /= Expected then")
BUFFER_CONTEXT = "Buffers.Context_Identities.Result := Buffers.Associated_Context (Owner, Budget);\n" \
    "   begin\n      if Actual.Kind /= R.Success then\n" \
    "         return Reject (Step, Actual.Kind, Actual.Status);\n" \
    "      elsif Actual.Value /= Expected then"
FILL_CALL = ("            Complete (Queue, CL.Enqueue_Fill_Image\n"
             "                        (Q.Borrow (Queue), Owner.ID, Color, Origin (1)'Access, Region (1)'Access,\n"
             "                         0, null, null),\n")
HOST_WRITE = ("            Complete (Queue, CL.Enqueue_Write_Image\n"
              "                        (Q.Borrow (Queue), Owner.ID, CL.True_Value, Origin (1)'Access,\n"
              "                         Region (1)'Access, 0, 0, Color, 0, null, null),\n")


def body(category, label, old, new, diagnostic):
    return (category, label, [(BODY, ((old, new),))], diagnostic, False)


COPY_CALL = ("            Complete (Queue, CL.Enqueue_Copy_Image\n"
             "                        (Q.Borrow (Queue), Source.ID, Destination.ID, From (1)'Access, To (1)'Access,\n"
             "                         Region (1)'Access, 0, null, null),\n"
             "                      Result);\n")
UNSIGNED_FILL = ("      Fill_Region (Queue, Owner, Native'Address, Unsigned_Components, X, Y, Width, Height, Result,\n"
                 "                   Max_Transfer_Bytes, Budget);\n")
LEASE_ANCHOR = "   type Color_Class is (Unsigned_Components, Float_Components);\n"

# One argument object shared by every caller, without a data race: only a
# caller that finds it unused writes it, inside a protected action, and an
# overlapping caller borrows the same address without writing. Sequential calls
# therefore pass correct values and reach the concurrent scenario unchanged.
LEASE = """
   Cache : aliased {kind};

   protected Lease is
      procedure Take (Value : {kind});
      procedure Give;
   private
      Users : Natural := 0;
   end Lease;

   protected body Lease is
      procedure Take (Value : {kind}) is
      begin
         if Users = 0 then
            Cache := Value;
         end if;
         Users := Users + 1;
      end Take;

      procedure Give is
      begin
         Users := Users - 1;
      end Give;
   end Lease;
"""


def shared(category, label, kind, value, call, borrowed, diagnostic):
    """Replace the per-caller argument `value` of `call` with the leased one."""
    edits = ((LEASE_ANCHOR, LEASE_ANCHOR + LEASE.format(kind=kind)),
             (call, f"      Lease.Take ({value});\n" + call.replace(*borrowed) + "      Lease.Give;\n"))
    return (category, label, [(BODY, edits)], diagnostic, False)


BEHAVIOR = (
    body("source/destination handle reversal", "copy handles reversed",
         "(Q.Borrow (Queue), Source.ID, Destination.ID, From (1)'Access",
         "(Q.Borrow (Queue), Destination.ID, Source.ID, From (1)'Access", "wrong source/destination handles"),
    body("incorrect origin or region forwarding", "copy source origin transposed",
         COPY_GEOMETRY, COPY_GEOMETRY.replace("[Source_X, Source_Y, 0]", "[Source_Y, Source_X, 0]"),
         "wrong source origin"),
    body("incorrect origin or region forwarding", "copy destination uses source origin",
         COPY_GEOMETRY, COPY_GEOMETRY.replace("[Destination_X, Destination_Y, 0]", "[Source_X, Source_Y, 0]"),
         "wrong destination origin"),
    body("incorrect origin or region forwarding", "copy region height truncated",
         COPY_GEOMETRY, COPY_GEOMETRY.replace("[Width, Height, 1]", "[Width, Height - 1, 1]"), "wrong region"),
    body("incorrect origin or region forwarding", "fill origin/region exchanged",
         "Owner.ID, Color, Origin (1)'Access, Region (1)'Access",
         "Owner.ID, Color, Region (1)'Access, Origin (1)'Access", "wrong destination origin"),
    body("incorrect origin or region forwarding", "image-to-buffer origin/region exchanged",
         "Buffers.Borrow (Destination), Origin (1)'Access,\n                         Region (1)'Access",
         "Buffers.Borrow (Destination), Region (1)'Access,\n                         Origin (1)'Access",
         "wrong source origin"),
    body("missing context validation", "image context unchecked",
         IMAGE_CONTEXT, IMAGE_CONTEXT.replace("elsif Actual.Value /= Expected then", "elsif False then"),
         "context mismatch reached native command"),
    body("missing context validation", "buffer context unchecked",
         BUFFER_CONTEXT, BUFFER_CONTEXT.replace("elsif Actual.Value /= Expected then", "elsif False then"),
         "context mismatch reached native command"),
    body("incorrect buffer offset", "destination offset dropped",
         "CL.Size_T (Destination_Offset), 0, null, null)", "0, 0, null, null)", "wrong buffer offset"),
    body("incorrect buffer offset", "source offset dropped",
         "CL.Size_T (Source_Offset), Origin (1)'Access", "0, Origin (1)'Access", "wrong buffer offset"),
    body("missing overflow protection", "byte-count products unchecked",
         "if Width > CL.Size_T'Last / Element or else Height > CL.Size_T'Last / (Width * Element) then",
         "if False then", "rejected at BYTE_COUNT, got"),
    body("missing overflow protection", "region bounds use a wrapping sum",
         "elsif X > Image_W.Value or else Columns > Image_W.Value - X",
         "elsif X + Columns > Image_W.Value", "out-of-bounds region reached native command"),
    body("missing overflow protection", "buffer range uses a wrapping sum",
         "elsif Offset > D.Byte_Count (Extent.Value)\n        or else D.Byte_Count (Bytes) > D.Byte_Count (Extent.Value) - Offset\n",
         "elsif Offset + D.Byte_Count (Bytes) > D.Byte_Count (Extent.Value)\n",
         "buffer range out of bounds reached native command"),
    # The queries still run, so only the verdict is lost.
    body("missing bounds validation", "copy destination bounds ignored",
         "         Result := Check_Region\n           (Destination, Destination_X, Destination_Y, Width, Height, "
         "Destination_Range, Budget);\n",
         "         declare\n            Ignored : constant Command_Result := Check_Region\n              "
         "(Destination, Destination_X, Destination_Y, Width, Height, Destination_Range, Budget);\n"
         "         begin\n            null;\n         end;\n", "out-of-bounds region reached native command"),
    body("missing bounds validation", "destination buffer size ignored",
         "Result := Check_Bytes (Destination, Destination_Offset, Bytes, Destination_Range, Budget);",
         "declare\n            Ignored : constant Command_Result :=\n              "
         "Check_Bytes (Destination, Destination_Offset, Bytes, Destination_Range, Budget);\n"
         "         begin\n            null;\n         end;", "buffer range out of bounds reached native command"),
    body("incorrect packed byte count", "element size omitted from buffer footprint",
         "Bytes := Width * Element * Height;", "Bytes := Width * Height;",
         "buffer range out of bounds reached native command"),
    body("incorrect packed byte count", "element size omitted from transfer budget",
         "elsif Width * Element * Height > Maximum then", "elsif Width * Height > Maximum then",
         "unexpected command \\(local rejection bypassed\\)"),
    body("missing format matching", "formats not compared",
         "elsif From_Format /= To_Format then", "elsif False then", "format mismatch reached native command"),
    body("missing format matching", "formats matched by element size only",
         "elsif From_Format /= To_Format then", "elsif From_Element /= To_Element then",
         "format mismatch reached native command"),
    body("missing format matching", "native element size not reconciled",
         "elsif Actual.Value /= Element then", "elsif False then", "command after a native element-size mismatch"),
    body("incorrect overlap detection", "overlap ignored",
         "and then Overlaps (Source_X, Source_Y, Destination_X, Destination_Y, Width, Height)", "and then False",
         "overlapping copy reached native command"),
    body("incorrect overlap detection", "adjacency treated as overlap",
         "(if X1 <= X2 then X2 - X1 < Columns else X1 - X2 < Columns)",
         "(if X1 <= X2 then X2 - X1 <= Columns else X1 - X2 <= Columns)", "ASSERTION: disjoint same-image copy"),
    body("incorrect overlap detection", "one shared axis treated as overlap",
         "and then (if Y1 <= Y2", "or else (if Y1 <= Y2", "ASSERTION: disjoint same-image copy"),
    body("incorrect fill-color component representation", "unsigned color converted to float",
         UNSIGNED, "Native : aliased constant Float_Color := [for K in Color_Channel => Raw.Float (Color (K))];",
         "wrong fill color representation"),
    body("incorrect fill-color component representation", "float color converted to integers",
         FLOAT, "Native : aliased constant Unsigned_Color := "
         "[for K in Color_Channel => Raw.UInt'Mod (Integer (Color (K)))];", "wrong fill color representation"),
    body("incorrect fill-color component representation", "UNORM treated as an unsigned integer",
         "(if Native.Data_Type = CL.Unsigned_Int8 then", "(if Native.Data_Type /= CL.Float_Channel then",
         "ASSERTION: partial fill"),
    body("incorrect fill-color component representation", "color class unchecked",
         "elsif Class /= (if Native.Data_Type = CL.Unsigned_Int8 then Unsigned_Components else Float_Components)",
         "elsif False and then Class = Float_Components", "unexpected command \\(local rejection bypassed\\)"),
    body("incorrect fill-color component ordering", "unsigned red/blue exchanged",
         UNSIGNED, "Native : aliased constant Unsigned_Color := [Color (Blue), Color (Green), Color (Red), Color (Alpha)];",
         "wrong fill color component order"),
    body("incorrect fill-color component ordering", "float components reversed",
         FLOAT, "Native : aliased constant Float_Color := [Color (Alpha), Color (Blue), Color (Green), Color (Red)];",
         "wrong fill color component order"),
    body("native fill replaced by a host write", "clEnqueueWriteImage instead of clEnqueueFillImage",
         FILL_CALL, HOST_WRITE, "unexpected native call: clEnqueueWriteImage"),
    body("hidden host allocation", "allocation inside an operation",
         "      Result.Enqueue_Status := (True, Code);\n",
         "      declare\n         Staging : constant access CL.Int := new CL.Int'(Code);\n      begin\n"
         "         Result.Enqueue_Status := (True, Staging.all);\n      end;\n",
         "host allocation inside an image operation"),
    body("Finish after failed enqueue", "failed enqueue synchronizes",
         "         Result.State := Enqueue_Failed;\n",
         "         Result.State := Enqueue_Failed;\n         Result.Finish_Status := (True, CL.Finish (Q.Borrow (Queue)));\n",
         "finish without an accepted command"),
    body("missing Finish after accepted enqueue", "completion assumed",
         "Completion : constant CL.Int := CL.Finish (Q.Borrow (Queue));", "Completion : constant CL.Int := CL.Success;",
         "ASSERTION: partial copy: native call ledger"),
    body("fabricated success after failed Finish", "Finish status ignored",
         "Result.State := (if Completion = CL.Success then Completed else Completion_Unknown);",
         "Result.State := Completed;", "ASSERTION: failed finish is completion unknown"),
    # Both fill regions are 2x2: no value check can tell the callers apart.
    shared("shared native geometry storage", "fill region shared between callers", "Geometry", "Region",
           FILL_CALL + "                      Result);\n", ("Region (1)'Access", "Cache (1)'Access"),
           "concurrent fill callers share native geometry storage"),
    # The copy regions differ, so the address check must precede the value check.
    shared("shared native geometry storage", "copy region shared between callers", "Geometry", "Region",
           COPY_CALL, ("Region (1)'Access", "Cache (1)'Access"),
           "concurrent copy callers share native geometry storage"),
    # Both copy source origins are (0, 0, 0): only the addresses differ.
    shared("shared native geometry storage", "copy source origin shared between callers", "Geometry", "From",
           COPY_CALL, ("From (1)'Access", "Cache (1)'Access"),
           "concurrent copy callers share native geometry storage"),
    shared("shared fill-color storage", "unsigned fill color shared between callers", "Unsigned_Color", "Native",
           UNSIGNED_FILL, ("Native'Address", "Cache'Address"),
           "concurrent fill callers share fill color storage"),
)


def qualify(mode, directory_name, main, cases, detected):
    with TemporaryDirectory(prefix=f"opencl-image-operation-{mode}-") as directory:
        for i, (category, label, edits, diagnostic, link) in enumerate(
                ((None, "unmodified", (), None, False), *cases)):
            root = Path(directory) / str(i)
            root.mkdir()
            for name in ("alire.toml", "opencl_ada.gpr"):
                shutil.copy2(ROOT / name, root)
            shutil.copytree(ROOT / "src", root / "src")
            shutil.copytree(ROOT / "upstream/khronos/headers", root / "upstream/khronos/headers")
            test = root / "tests" / directory_name
            test.mkdir(parents=True)
            for source in (ROOT / "tests" / directory_name).glob("*.gpr"):
                shutil.copy2(source, test)
            shutil.copy2(ROOT / "tests" / directory_name / "alire.toml", test)
            shutil.copytree(ROOT / "tests" / directory_name / mode, test / mode)
            for path, changes in edits:
                mutate(root, path, changes)
            selector = "IMAGE_TEST_MODE" if directory_name == "images" else "IMAGE_OPERATION_TEST_MODE"
            run(["alr", "-n", "build", "--", f"-X{selector}={mode}"], test, diagnostic if link else None)
            if not link:
                run(["timeout", "60", f"./bin/{main}"], test, diagnostic)
            print(f"PASS: image operation {mode}: {label}: " +
                  ("linker rejection" if link else "intended runtime rejection" if diagnostic else "unmodified passed"),
                  flush=True)
            detected[category or "unmodified control"] += 1
            shutil.rmtree(root)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    counts = Counter()
    qualify("abi", "images", "image_abi", ABI_CASES, counts)
    qualify("mock", "image_operations", "image_ops_mock", BEHAVIOR, counts)
    for category, count in sorted(counts.items()):
        print(f"  {count:3} {category}")
    print(f"PASS: {sum(counts.values())} image operation mutation/control cases")
