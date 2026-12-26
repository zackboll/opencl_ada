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
oracle line and exit code (41 for C, 42 for Ada). The shared native shard
inventory applies to Linux x86-64 and AArch64.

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
