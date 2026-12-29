#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""OPENCL-025. Only an exact fixture rejection, never a crash, kills a mutant."""

from pathlib import Path
import resource
import shutil
import signal
import subprocess
import tempfile

from mutation_commands import budgeted

ROOT = Path(__file__).resolve().parents[2]
BODY = 'src/opencl-images-mapping.adb'
CASES = [
    ('wrong selector', 'CL.Event_Command_Execution_Status, Capacity', 'CL.Event_Command_Type, Capacity',
     41, 'event selector'),
    ('origin', '[X, Y, 0]', '[Y, X, 0]', 41, 'origin'),
    ('dimensions', '[Width, Height, 1]', '[Height, Width, 1]', 41, 'extent'),
    ('pitch in pixels', 'Y * Region.Row_Pitch', 'Y * Region.Row_Pitch / Region.Element_Size', 42, 'read bytes'),
    ('ignore pitch', 'Y * Region.Row_Pitch', 'Y * 0', 42, 'read bytes'),
    ('packed', 'Y * Region.Row_Pitch', 'Y * Region.Width * Region.Element_Size', 42, 'read bytes'),
    ('pixel size', 'X * Region.Element_Size', 'X * 1', 41, 'pixels or padding'),
    ('wrapped endpoint', 'Start < Bound and then Count <= Bound - Start', 'Start + Count <= Bound',
     41, 'origin'),
    ('address wrap', "SE.Integer_Address'Last - SE.To_Integer (Item.Address)", "SE.Integer_Address'Last",
     42, 'unsafe pitch'),
    ('span cap', 'Span > Limit', 'Span > Limit + 1', 42, 'unsafe pitch'),
    ('padding write', 'View := From (Slice);', '''View := From (Slice);
            declare
               Padding : Byte with Import, Address => Row_Address (Region, Region.Width, Y + J);
            begin
               Padding := 0;
            end;''', 41, 'pixels or padding'),
    ('invalidate read', 'Region.Mode not in Read_Only | Read_Write', 'Region.Mode = Write_Only',
     42, 'read permission'),
    ('write permission', 'else Region.Mode = Read_Only)', 'else False)', 42, 'write permission'),
    ('pending access', 'is (Region.Current = Mapped);', 'is (Region.Current in Mapped | Unmap_Pending);',
     42, 'acceptance'),
    ('lost inaccessible map', 'if Region.Current not in Mapped | Mapped_Inaccessible then',
     'if Region.Current /= Mapped then', 42, 'acceptance'),
    ('duplicate unmap', 'if Region.Current not in Mapped | Mapped_Inaccessible then',
     'if Region.Current not in Mapped | Mapped_Inaccessible | Unmap_Pending then', 41, 'unmap pointer'),
    ('early image release', 'Region.Current := Unmap_Pending;',
     'Region.Current := Unmap_Pending;\n         Code := CL.Release_Mem_Object (Region.Memory);',
     41, 'premature image release'),
    ('early queue release', 'Region.Current := Unmap_Pending;',
     'Region.Current := Unmap_Pending;\n         Code := CL.Release_Command_Queue (Region.Queue);',
     41, 'premature queue release'),
    ('missing image retain', 'CL.Retain_Mem_Object (Borrow (Owner))', 'CL.Success', 41, 'image retain'),
    ('missing queue retain', 'CL.Retain_Command_Queue (Q.Borrow (Queue))', 'CL.Success', 41, 'queue retain'),
    ('lost error', 'Result.State := Map_Failed;', 'Result.State := Inconsistent;', 42, 'map error'),
    ('lost abandonment', 'Result.Memory_Abandoned := True;', 'Result.Memory_Abandoned := False;',
     42, 'unknown abandonment'),
    ('lost debt', 'Result.Result := Result.Event_Release;', 'Result.Result := Result.Queue_Release;',
     42, 'release debt'),
]


def touching(anchor, address, action, condition='True'):
    """Add one volatile byte access after ANCHOR without changing any result."""
    return anchor, f'''{anchor}
            if {condition} then
               declare
                  Stray : Byte with Import, Volatile, Address => {address};
                  Seen : Byte := 0 with Volatile;
               begin
                  {action}
               end;
            end if;'''


READ_ROW = 'Into (Slice) := View;'
PEEK = 'Seen := Stray;'
# Protected-memory profile. SURVIVES marks an access that the sentinel mock must
# accept, so only the guard pages can be what rejects the mutant.
SURVIVES = True
GUARD_CASES = [
    ('padding read', *touching(READ_ROW, 'Row_Address (Region, Region.Width, Y + J)', PEEK),
     'read in padding', SURVIVES),
    ('padding read before next row',
     *touching(READ_ROW, 'SE."-" (Row_Address (Region, 0, Y + J), 1)', PEEK, 'Y + J > 0'),
     'read in padding', SURVIVES),
    ('read past final row', *touching(READ_ROW, 'Row_Address (Region, Region.Width, Region.Height - 1)', PEEK),
     'read outside region', SURVIVES),
    ('read before first row', *touching(READ_ROW, 'SE."-" (Region.Address, 1)', PEEK),
     'read outside region', SURVIVES),
    ('read after unmap acceptance',
     'Region.Address := System.Null_Address;\n         Region.Current := Unmap_Pending;',
     touching('', 'Region.Address', PEEK, 'Region.Current = Mapped')[1] +
     '\n         Region.Address := System.Null_Address;\n         Region.Current := Unmap_Pending;',
     'read after unmap', SURVIVES),
    ('guarded padding write', *touching('View := From (Slice);', 'Row_Address (Region, Region.Width, Y + J)',
                                        'Stray := Seen;'),
     'write in padding', not SURVIVES),
]


def verify(run, code, diagnostic):
    if (run.returncode, run.stdout, run.stderr) != (code, diagnostic + '\n', ''):
        raise RuntimeError(f'expected {code}: {diagnostic}, got {run}')


def launch(directory, mode, *args):
    # Direct exec, no shell or timeout wrapper. Launcher errors, timeout and
    # negative signal dispositions cannot satisfy any explicit exit code.
    return subprocess.run([f'./bin/image_mapping_{mode}', *args], cwd=directory, timeout=30,
                          capture_output=True, text=True, check=False)


def execute(directory, mode, code, diagnostic):
    # Always relink: the modes share one library with second-granular timestamps.
    (directory / f'bin/image_mapping_{mode}').unlink(missing_ok=True)
    build = budgeted(['alr', '-n', 'build', '--', '-XIMAGE_MAPPING_TEST_MODE=' + mode])
    subprocess.run(build, cwd=directory, check=True, timeout=180)
    verify(launch(directory, mode), code, diagnostic)


def reject_plain_crash(directory):
    """A fault outside every registered mapping keeps its signal and is no evidence."""
    crash = launch(directory, 'guard', 'trailing', 'foreign_fault')
    if (crash.returncode, crash.stdout) != (-signal.SIGSEGV, ''):
        raise RuntimeError(f'expected an unhandled SIGSEGV, got {crash}')
    try:
        verify(crash, 43, 'GUARD: read in padding')
    except RuntimeError:
        print('PASS: an unexplained SIGSEGV is not a guard rejection', flush=True)
    else:
        raise RuntimeError('a plain crash was accepted as a guard rejection')


def qualify(tree):
    for name in ('alire.toml', 'opencl_ada.gpr', 'LICENSE'):
        shutil.copy(ROOT / name, tree)
    for name in ('src', 'tests/image_mapping', 'upstream/khronos/headers'):
        shutil.copytree(ROOT / name, tree / name, ignore=shutil.ignore_patterns('alire', 'config', 'bin', 'obj'))
    directory = tree / 'tests/image_mapping'
    accepted = {'abi': 'ABI', 'mock': 'mock', 'guard': 'guard'}
    for mode, name in accepted.items():
        execute(directory, mode, 0, 'PASS: image mapping ' + name)
    reject_plain_crash(directory)
    source = (tree / BODY).read_text()

    def mutate(label, original, replacement):
        if source.count(original) != 1:
            raise ValueError(f'{label}: not a unique edit')
        (tree / BODY).write_text(source.replace(original, replacement))
        # GPRbuild timestamps have second granularity. Never reuse a previous mutant.
        (tree / 'obj/opencl-images-mapping.o').unlink()
        (tree / 'lib/libopencl_ada.a').unlink()

    for label, original, replacement, code, message in CASES:
        mutate(label, original, replacement)
        execute(directory, 'mock', code, 'ORACLE: ' + message)
        print(f'PASS: rejected {label}: {message}', flush=True)
    for label, original, replacement, message, survives in GUARD_CASES:
        mutate(label, original, replacement)
        if survives:
            execute(directory, 'mock', 0, 'PASS: image mapping mock')
        execute(directory, 'guard', 43, 'GUARD: ' + message)
        print(f'PASS: rejected {label}: {message}' + (' (accepted by the sentinel mock)' if survives else ''),
              flush=True)
    print(f'PASS: {len(CASES) + len(GUARD_CASES)} image mapping mutations')


if __name__ == '__main__':
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with tempfile.TemporaryDirectory(prefix='image-mapping-') as temp:
        qualify(Path(temp))
