#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""OPENCL-015 negative controls: each defect must reach its intended diagnostic.

Edits are applied to disposable copies, never the checkout. ABI defects are
judged by the independent pinned-header C oracle (region_oracle.c) or the
linker; behavior defects by the deterministic fixture (buffer_fixture.c and
device_commands.adb). Every runner starts with one unmodified control.
"""

import resource

from qualify_buffer_mutations import qualify

RAW = "src/opencl-raw.ads"
BODY = "src/opencl-buffers.adb"
ABI = "tests/buffers/abi/region_abi.adb"
COPY_TAIL = ("      Num_Events_In_Wait_List : UInt;\n      Event_Wait_List         : access constant Event;\n"
             "      Event_Ret               : access Event) return Int\n"
             '     with Import, Convention => C, External_Name => "clEnqueueCopyBuffer";')
READ_RECT = ("      Blocking_Read           : Bool;\n      Buffer_Origin           : access constant Size_T;\n"
             "      Host_Origin             : access constant Size_T;\n      Region                  : access constant Size_T;\n")
WRITE_RECT_CALL = ("(Queue, Memory (0), CL.False_Value, First (1)'Access, Second (1)'Access, Extent (1)'Access,\n"
                   "                     Large + 11, Large + 12, Large + 13, Large + 14,")
READ_RECT_TAIL = "Num_Events_In_Wait_List => 2, Event_Wait_List => Waits (1)'Access,\n                     Event_Ret => Output'Access) = CL.Success"
REGION = "      Origin : Size_T;\n      Size   : Size_T;"

LAYOUT_CASES = (
    ("buffer region field order", [(RAW, ((REGION, "      Size   : Size_T;\n      Origin : Size_T;"),))],
     "buffer region field offsets", False),
    ("buffer region field width", [(RAW, ((REGION, "      Origin : UInt;\n      Size   : Size_T;"),)),
                                   (ABI, (("(Origin => Large + 64, Size => Large + 96)",
                                           "(Origin => CL.UInt'Last, Size => Large + 96)"),))],
     "buffer region field widths", False),
    ("buffer region padding", [(RAW, (("      Size   : Size_T;\n   end record with Convention => C;",
                                       "      Size   : Size_T;\n      Pad    : Size_T;\n"
                                       "   end record with Convention => C;"),)),
                               (ABI, (("(Origin => Large + 64, Size => Large + 96)",
                                       "(Origin => Large + 64, Size => Large + 96, Pad => 0)"),))],
     "buffer region layout", False),
    ("create type width", [(RAW, (("type Buffer_Create_Type is new Interfaces.Unsigned_32;",
                                   "type Buffer_Create_Type is new Interfaces.Unsigned_64;"),))],
     "create type layout", False),
    ("create type region value", [(RAW, (("Buffer_Create_Type_Region : constant Buffer_Create_Type := 16#1220#;",
                                          "Buffer_Create_Type_Region : constant Buffer_Create_Type := 16#1221#;"),))],
     "create type region value", False),
    ("copy overlap status value", [(RAW, (("Mem_Copy_Overlap : constant Int := -8;",
                                           "Mem_Copy_Overlap : constant Int := -13;"),))],
     "copy overlap status", False),
    ("sub-buffer region pointer", [(ABI, (("CL.Buffer_Create_Type_Region, Region'Address,",
                                           "CL.Buffer_Create_Type_Region, Region.Size'Address,"),))],
     "sub-buffer region fields", False),
)

FORWARDING_CASES = (
    ("copy source/destination swap", [(ABI, (("Src_Buffer => Memory (0), Dst_Buffer => Memory (2)",
                                              "Src_Buffer => Memory (2), Dst_Buffer => Memory (0)"),))],
     "copy source/destination order", False),
    ("copy offset forwarding", [(ABI, (("Src_Offset => Large + 21, Dst_Offset => Large + 22",
                                        "Src_Offset => Large + 22, Dst_Offset => Large + 21"),))],
     "copy offset/length ABI", False),
    ("copy formal order", [(RAW, ((
        "      Src_Offset              : Size_T;\n      Dst_Offset              : Size_T;\n"
        "      Size                    : Size_T;\n" + COPY_TAIL,
        "      Dst_Offset              : Size_T;\n      Src_Offset              : Size_T;\n"
        "      Size                    : Size_T;\n" + COPY_TAIL),))],
     "copy offset/length ABI", False),
    ("fill pattern pointer", [(ABI, (("Pattern => Pattern (7)'Address,",
                                      "Pattern => Pattern (8)'Address,"),))],
     "fill pattern pointer/size", False),
    ("fill pattern size", [(ABI, (("Pattern_Size => Pattern'Length,",
                                   "Pattern_Size => Pattern'Length / 2,"),))],
     "fill pattern pointer/size", False),
    ("fill pattern/offset formal order", [(RAW, ((
        "      Pattern                 : System.Address;\n      Pattern_Size            : Size_T;\n"
        "      Offset                  : Size_T;",
        "      Pattern                 : System.Address;\n      Offset                  : Size_T;\n"
        "      Pattern_Size            : Size_T;"),))],
     "fill pattern pointer/size", False),
    ("rect row/slice pitch formal swap", [(RAW, ((
        READ_RECT + "      Buffer_Row_Pitch        : Size_T;\n      Buffer_Slice_Pitch      : Size_T;",
        READ_RECT + "      Buffer_Slice_Pitch      : Size_T;\n      Buffer_Row_Pitch        : Size_T;"),))],
     "rect pitch forwarding", False),
    ("rect host pitch forwarding", [(ABI, ((WRITE_RECT_CALL, WRITE_RECT_CALL.replace(
        "Large + 13, Large + 14,", "Large + 14, Large + 13,")),))],
     "rect pitch forwarding", False),
    ("rect origin/region pointer", [(ABI, ((
        "(Queue, Memory (1), Memory (2), First (1)'Access, Second (1)'Access, Extent (1)'Access,",
        "(Queue, Memory (1), Memory (2), Second (1)'Access, First (1)'Access, Extent (1)'Access,"),))],
     "origin/region pointer forwarding", False),
    ("rect event pointer forwarding", [(ABI, ((READ_RECT_TAIL, READ_RECT_TAIL.replace(
        "Waits (1)'Access", "Waits (2)'Access")),))],
     "event pointer forwarding", False),
    ("copy external symbol", [(RAW, (('"clEnqueueCopyBuffer"', '"clEnqueueCopyBufferWrong"'),))],
     "undefined reference.*clEnqueueCopyBufferWrong", True),
    ("fill external symbol", [(RAW, (('"clEnqueueFillBuffer"', '"clEnqueueFillBufer"'),))],
     "undefined reference.*clEnqueueFillBufer", True),
    ("sub-buffer external symbol", [(RAW, (('"clCreateSubBuffer"', '"clCreateSubBuffers"'),))],
     "undefined reference.*clCreateSubBuffers", True),
    ("rect write bound to read symbol", [(RAW, (('External_Name => "clEnqueueWriteBufferRect"',
                                                 'External_Name => "clEnqueueReadBufferRect"'),))],
     "read rect symbol/queue/buffer", False),
)

COPY_CALL = "(Q.Borrow (Queue), Source.ID, Destination.ID, From, To, Count, 0, null, null),"
FILL_CALL = ("(Q.Borrow (Queue), Owner.ID, Pattern (Pattern'First)'Address, CL.Size_T (Width),\n"
             "                            Start, Count, 0, null, null),")
BEHAVIOR = (
    # Incorrect argument forwarding and wrong source or destination.
    ("copy source/destination swapped", COPY_CALL, COPY_CALL.replace("Source.ID, Destination.ID", "Destination.ID, Source.ID"),
     "wrong copy source/destination"),
    ("copy source used as destination", COPY_CALL, COPY_CALL.replace("Destination.ID, From", "Source.ID, From"),
     "wrong copy source/destination"),
    ("copy offsets swapped", COPY_CALL, COPY_CALL.replace("From, To", "To, From"), "wrong copy offset/length"),
    ("copy length off by one", COPY_CALL, COPY_CALL.replace("Count, 0", "Count - 1, 0"), "wrong copy offset/length"),
    # Wrong pattern size or pointer.
    ("fill pattern size halved", FILL_CALL, FILL_CALL.replace("CL.Size_T (Width)", "CL.Size_T (Width / 2 + 1)"),
     "wrong fill pattern size/pointer"),
    ("fill pattern pointer offset", FILL_CALL,
     FILL_CALL.replace("Pattern (Pattern'First)'Address", "Pattern (Pattern'Last)'Address"),
     "wrong fill pattern size/pointer"),
    ("fill offset/length swapped", FILL_CALL, FILL_CALL.replace("Start, Count", "Count, Start"), "wrong fill offset/length"),
    # Missing range validation.
    ("missing source range check", "Result := Check_Range (Source, From, Count, Source_Range, Budget);",
     "Result := Validated;", "copy range reached native call|unexpected enqueue"),
    ("missing destination range check", "Result := Check_Range (Destination, To, Count, Destination_Range, Budget);",
     "null;", "copy range reached native call|unexpected enqueue"),
    ("unchecked range sum", "elsif Offset > Extent.Value or else Length > Extent.Value - Offset then",
     "elsif Offset + Length > Extent.Value then", "copy range reached native call|unexpected enqueue"),
    ("missing fill alignment check", "elsif Offset mod Width /= 0 or else Length mod Width /= 0 then",
     "elsif False then", "fill range/alignment reached native call|unexpected enqueue"),
    ("missing pattern size check", "elsif Width not in 1 | 2 | 4 | 8 | 16 | 32 | 64 | 128 then",
     "elsif Width = 0 then", "unexpected enqueue|wrong fill pattern|fill range/alignment"),
    ("missing overlap check", "elsif Source.ID = Destination.ID and then Overlaps (Source_Offset, Destination_Offset, Length) then",
     "elsif False then", "overlapping copy reached native call|unexpected enqueue"),
    ("missing zero length check", "      elsif Length = 0 then\n         Result := Reject (Zero_Length);\n      elsif not Fits_Native (Source_Offset)",
     "      elsif not Fits_Native (Source_Offset)", "unexpected enqueue|rejection step"),
    # Missing context validation.
    ("missing source context check", "         Result := Check_Context (Source, Parent.Value, Source_Context, Budget);",
     "         Result := Validated;", "copy context mismatch reached native call|unexpected enqueue|rejection step"),
    ("missing destination context check",
     "      return Check_Context (Destination, Parent.Value, Destination_Context, Budget);",
     "      return Validated;", "context mismatch reached native call|wrong fill buffer/context|unexpected enqueue|rejection step"),
    # Incorrect completion sequencing.
    ("Finish after rejected enqueue", "         Result.State := Enqueue_Failed;\n         return;",
     "         Result.State := Enqueue_Failed;\n         Result.Finish_Status := (True, CL.Finish (Q.Borrow (Queue)));\n"
     "         return;", "unexpected finish"),
    ("missing Finish after acceptance", "Completion : constant CL.Int := CL.Finish (Q.Borrow (Queue));",
     "Completion : constant CL.Int := CL.Success;", "accepted command never synchronized"),
    ("Finish on null queue", "Completion : constant CL.Int := CL.Finish (Q.Borrow (Queue));",
     "Completion : constant CL.Int := CL.Finish (CL.Null_Command_Queue);", "finish on a different queue"),
    ("automatic resubmission", "         Result.State := Enqueue_Failed;\n         return;",
     "         Result.State := Enqueue_Failed;\n         Result.Enqueue_Status := (True, CL.Enqueue_Copy_Buffer\n"
     "           (Q.Borrow (Queue), CL.Null_Mem, CL.Null_Mem, 0, 0, 1, 0, null, null));\n         return;",
     "unexpected enqueue|wrong device command|wrong copy"),
    # Fabricated success after failed synchronization.
    ("fabricated completion", "Result.State := (if Completion = CL.Success then Completed else Completion_Unknown);",
     "Result.State := Completed;", "command state COMPLETED expected COMPLETION_UNKNOWN"),
    ("dropped Finish status", "Result.Finish_Status := (True, Completion);", "null;", "finish status"),
    ("translated enqueue status", "      Result.Enqueue_Status := (True, Code);",
     "      Result.Enqueue_Status := (True, CL.Out_Of_Resources);", "enqueue status"),
    ("enqueue failure reported as success", "         Result.State := Enqueue_Failed;\n         return;",
     "         Result.State := Completed;\n         return;", "command state COMPLETED expected ENQUEUE_FAILED"),
)
EVENT_OUTPUT = ("copy event output forwarded", [(BODY, (
    ("   procedure Copy\n     (Queue : Q.Command_Queue; Source, Destination : Buffer;",
     "   Spurious : aliased CL.Event := CL.Null_Event;\n\n"
     "   procedure Copy\n     (Queue : Q.Command_Queue; Source, Destination : Buffer;"),
    (COPY_CALL, COPY_CALL.replace("0, null, null", "0, null, Spurious'Access")),
))], "non-null event arguments", False)


if __name__ == "__main__":
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    qualify("abi", (*LAYOUT_CASES, *FORWARDING_CASES))
    qualify("mock", [(label, [(BODY, ((old, new),))], diagnostic, False) for label, old, new, diagnostic in BEHAVIOR]
            + [EVENT_OUTPUT])
