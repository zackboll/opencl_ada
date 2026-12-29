# OPENCL-025 — blocking image mapping

## Scope and inputs

Development started from `b315db9dea9e9ffbb6bee89af503f8dcf3c974a4`, tree
`cfcc58adad5c38f8176edf7a74c0124e4d67eca8`. The [pins](../../upstream/khronos/manifest.json)
identify registry `219be24f` and headers `6fe718c3`. The runtime-layer
specification at the registry revision requires writable row pitch in bytes;
ordinary 2D mappings omit the optional slice pitch. See the [ABI audit](../abi.md#image-mapping).

* Raw: one core 1.0 command and one command-type constant. Relative to this
  base: 68 → 69 commands (67 → 68 of the 89 through 1.2), 257 → 258 registry
  constants, unchanged 60 types and 14 helpers. Direct managed imports: 57 → 58.
* Managed: 224 → 240 inventoried operations/paths, including both `Map`
  overloads and finalization. The image constructor still needs OpenCL 1.2.
  The [contract](../architecture.md#managed-image-mapping) is for managed 2D
  images only. Historical COMPAT-003 observations remain `NOT_EXECUTED` for
  this profile. Neither declarations nor a version imply runtime support.

## Independent checks

Run `sh tests/image_mapping/run.sh` for the high-bit C11/Ada ABI transport
probe and deterministic fixture. The fixture checks exact call traces, object
identities and balances. Its 9×6 storage has seven extra bytes per row, guards
on either side and per-image pixel values. The Ada caller checks full and
partial mappings for each format/mode, byte access at both extremes of the
Integer index range, geometry and independent limits. Controls must reject
padding corruption, a wrong unmap pointer and early image/queue releases.

A normal map acquires one image and queue reference, then one unmap event;
a successful Finish and complete event precede all three releases. Scripted
errors distinguish retryable rejection, pending completion, rollback and
failed release debt. Inaccessible pitch still owes one unmap. Contradictory
map responses and unprovable completion deliberately leave one image reference;
finalization with rejected unmap or failed synchronization leaves all outstanding
references, including an owned event if present. These counts are checked per
scenario, not inferred from `CL_MEM_MAP_COUNT`.

`python3 tools/tests/qualify_image_mapping_mutations.py` requires unmodified
ABI and mock success and rejects builds, launches, timeouts, signals and
unrelated exits as evidence. Each mutation needs its designated complete
oracle line and exit code (41 for C, 42 for Ada, 43 for a guard page). The
shared native shard inventory applies to Linux x86-64 and AArch64.

### Protected memory (OPENCL-025-R1)

Independent review of `a91c180c7b5d1ac5a87492aabcbdebe4da797828` found that
the sentinel fixture detects padding writes but accepts padding reads: a
volatile read of a padding byte followed by its pixel check succeeded, while
the padding-write control exited 41. The finding was reproduced on that exact
fixture. It was a gap in the evidence; no production defect was found and no
production source changed.

The [guard profile](../../tests/image_mapping/guard/guard_fixture.c) includes
the unmodified sentinel fixture for call, identity and balance checks and
returns a pointer into separate `mmap` storage. Every mapped row has its own
page between `PROT_NONE` pages, so the pitch is two pages. Rows shorter than a
page end at the following guard in one run and start after the preceding guard
in the other. Each padding byte is therefore inaccessible in at least one
placement; the rest of a row's page holds canaries, which detect writes only.
Read maps are write-protected. Accepted unmaps make all rows inaccessible,
pixels reach the image only when `clFinish` succeeds, and the pages remain
reserved until the last image reference is released.

The `SIGSEGV` handler exits 43 with a `GUARD:` line only for a permission
fault inside a registered mapping, naming the access and location. Any other
fault is raised again with its default action. `run.sh` runs each control as
its own process in both placements:

| Control | Required result |
| --- | --- |
| Read and rewrite every mapped pixel | exit 0 |
| Volatile padding read / padding write | exit 43, `read in padding` / `write in padding` |
| Read / write outside the first or last row | exit 43, `read outside region` / `write outside region` |
| Write to a read-only map | exit 43, `write to read-only mapping` |
| Read after unmap acceptance | exit 43, `read after unmap` |
| Write to the accessible remainder of a row's page | exit 41, `padding canary` |
| Fault outside every mapping | `SIGSEGV`, no diagnostic; not a detection |

Six further production mutants run against this profile. Five add a volatile
read that changes no result: padding after a row, padding before a row, past
the final row, before the first row and after unmap acceptance. Each must first
pass the sentinel mock, then exit 43 with its own diagnostic here. The sixth
writes padding. The mutation runner also requires that the unrelated fault
above is not accepted as a rejection. The page-sized pitch does not replace
the odd-pitch fixture, which is unchanged.

## Live observations

The [standalone consumer](../../examples/image_mapping/src/opencl_image_mapping.adb)
checks every output byte after explicit and scope-based cleanup. It also
reads through a retained mapping after closing the original image and queue.
Local x86-64 development probes on PoCL and Oclgrind returned these strides:

| Listed 2D READ_WRITE format | 6-pixel logical bytes | Native row pitch (bytes) |
| --- | ---: | ---: |
| R unsigned 8 | 6 | 11 |
| RGBA unsigned 8 | 24 | 44 |
| RGBA normalized unsigned 8 | 24 | 44 |
| RGBA float32 | 96 | 176 |

These match tightly packed **11-pixel image** rows, not independent native
padding evidence. `sh tools/tests/qualify_consumer.sh` requires all four
profiles in both checkout and Ada-only staging. `sh tools/tests/qualify_opencl12.sh`
repeats the consumers under the pinned Oclgrind 21.10 profile. A missing
capability is not execution. See the PR for candidate-specific identities,
logs, hosted architecture results and Pages checks; require all before merge.
No complete OpenCL conformance, conflict tracking or zero-copy claim is made.
