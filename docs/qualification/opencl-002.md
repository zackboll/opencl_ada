# OPENCL-002 qualification

## Identities

| Input | Identity |
| --- | --- |
| Fetched and incorporated `origin/main` baseline | commit `a4c1f9e28bacd45f67e7446e34d7bc3be9f76d82`; tree `f971839156c69abcedd23052e572bd88ce030d28` |
| Clean-checkout implementation payload | commit `8bd9af7860e83e0d32f8945b81930bad3e39f333`; tree `c88481036a546a666626ff3e25fc6b8c53132de0` |
| Khronos registry | OpenCL-Docs `v3.1.2`, commit `219be24fc8947c68ee45b4d25b55a92b8f799f29` |
| Khronos C headers | OpenCL-Headers `v2026.05.29`, commit `6fe718c31a45fe25151362a72ef041c3a1047cbd` |

The delivery commit adds this record to the tested payload. Its own HEAD and
tree are recorded externally in the PR, since embedding them here would
change both. See [provenance](../provenance.md) and the
[manifest](../../upstream/khronos/manifest.json) for exact file hashes and
file-specific licenses. Verified by peeling annotated tags with `git ls-remote`,
fetching official files by immutable commit, reading their notices, and
checking vendored bytes with `cmp` and the verifier.

## Environment and commands

Debian GNU/Linux 13.8 x86-64; Python 3.13.5; Alire 2.1.1; Alire-selected
GNAT and GCC (GNAT-FSF-builds) 16.1.0 and GPRbuild 26.0.0. The system GNAT/GCC
14.2.0 packages were present but were not the Alire-selected compilers.
Linux ocl-icd loader and development package: 2.3.3-1. PoCL CPU ICD and
library packages: Debian `6.0-6` (runtime reported `OpenCL 3.0 PoCL 6.0+debian`,
LLVM 18.1.8). PoCL was extracted from Debian packages into a temporary prefix;
the loader was pointed only at that ICD using `OCL_ICD_VENDORS`, with the
prefix's libraries on `LD_LIBRARY_PATH` and data at `POCL_INSTALL_PRIVATE_DATADIR`.
`clinfo -l` confirmed the PoCL CPU device, not the system AMD ICD.

Before implementation, `git fetch origin main`, `alr build`, `alr test` and
the existing empty-ICD test passed. Baseline `alr test` also passed with PoCL
after the isolated installation, while the Ada and ABI sources were still
unchanged. Hosted baseline: [Ubuntu CI passed](https://github.com/zackboll/opencl_ada/actions/runs/49971078969).

In a clean clone of the implementation payload, the following passed:

```sh
alr build
(cd tests && alr -n build)
# Select the PoCL ICD before this command (using the environment above
# or OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd for a system install).
alr test
empty=$(mktemp -d)
OCL_ICD_VENDORS="$empty" ./tests/bin/opencl_smoke --expect-no-platform
rmdir "$empty"
python3 tools/generate_bindings.py --verify-inputs
PYTHONPATH=tools python3 -m unittest discover -s tools/tests -v
python3 tools/generate_bindings.py --check
python3 tools/tests/qualify_abi_mutations.py
git diff --check a4c1f9e28bacd45f67e7446e34d7bc3be9f76d82...HEAD
```

The library also built from an archive containing only the manifests needed
for the library, its GPR project, Ada source and license (no `tools`,
`generated` reports or `upstream`). The separate Alire consumer linked and
ran both imports with PoCL, found one CPU device, and obtained the expected
`CL_PLATFORM_NOT_FOUND_KHR` in an empty ICD directory. Its C and Ada checks
passed for scalar/handle sizes and alignments, integer signedness, null
handles, constants, prototypes, call argument order and symbol linkage.
The generated declaration tokens and named formals preserve the baseline
API. Relative documentation links and the pinned upstream links resolved;
the tracked file list contains no build/cache files or unlisted upstream
files. `LICENSE` matches the upstream headers' Apache-2.0 text byte-for-byte.

## Determinism and negative tests

31 Python tests passed. The subprocess test regenerated all three outputs
three times using `PYTHONHASHSEED` 0, 7 and 8675309, from three working
directories, and matched the committed bytes and `--check` on each run.

| Artifact | SHA-256 |
| --- | --- |
| Ada specification | `95703f6ce289230b9c4fd8b2a1636790fe119fc80968d96049f5bab64d7a0459` |
| Machine-readable inventory | `4652506cd427dbeac1ba840ba443015e16d6731d1c7682f54c3a36b14bcf94de` |
| Markdown summary | `eae1f0563e9bc6a283f27393e73dbdef1c33287c0a0fd453132939e353a9fa41` |

`--check` rejected all six controlled source edits (width, signedness,
formal order, symbol, constant and handle mapping), as well as altered and
missing generated outputs. The verifier rejected changed and missing XML
and header inputs and an unexpected header. Parser and lowering tests
rejected unresolved/cyclic dependencies, duplicate definitions, bad aliases,
invalid type declarations, out-of-range constants and duplicate handle tags.

Independent ABI mutations (not `--check`) in a disposable copy:

| Mutation | Observed rejection |
| --- | --- |
| Narrow `Device_Type` to 32 bits | GNAT rejects the 64-bit probe actual as out of range |
| Make `Device_Type` signed at the same width | Runtime C representation check |
| Swap `clGetPlatformIDs` formals | Runtime C call probe, despite named calls compiling |
| Rename imported platform symbol | Linker reports undefined reference |
| Change `Platform_Not_Found_KHR` to -1002 | Runtime C constant comparison |
| Shrink `Device_ID` to 32 bits (with a well-typed null) | Runtime C representation check |

## Coverage and limits

252 commands, 249 type definitions (including base types and includes),
1,334 constants and 156 extensions parsed. Generated: two commands, five
public types, four registry constants and two synthesized null-handle
constants. The per-version breakdown and omission reasons are in
[coverage](../../generated/coverage.md) and [JSON](../../generated/coverage.json).
Only the bootstrap ABI is independently tested. The registry/header releases
are not assumed equivalent, no device feature support is inferred, and
only Linux x86-64 is qualified. Hosted PR qualification and independent
technical review are tracked on the PR. OPENCL-003 should broaden independent
declaration-level layout and signature checks before increasing API coverage.