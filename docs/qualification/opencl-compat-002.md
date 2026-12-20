# OPENCL-COMPAT-002 — structured capability discovery

## Selector and consistency contract

The sources are pinned OpenCL-Docs v3.1.2 (platform and architecture chapters)
and `cl_khr_extended_versioning` revision 1.0.0. Neither Khronos pin changed.
The C ABI oracle uses the pinned OpenCL-Headers, not the system headers.

| Observation | Native source and gate |
| --- | --- |
| Platform/device runtime | Parse the corresponding `OpenCL M.m ...` text. On 3.0 or newer use the core `*_NUMERIC_VERSION`. Before 3.0 use the numerically identical KHR selector only if the exact extension token is reported at that scope. Otherwise return text provenance. |
| Platform/device extensions | Read the legacy space-separated names. Use `*_EXTENSIONS_WITH_VERSION` on 3.0 or newer, or its KHR equivalent when advertised at the same scope. Compare name sets, ignoring order. Otherwise return the unversioned names. |
| Compiler availability | `CL_DEVICE_COMPILER_AVAILABLE` (1.0). Accept only `CL_TRUE` or `CL_FALSE`. This flag is not a list of supported language revisions. |
| Backwards-compatible OpenCL C version | `CL_DEVICE_OPENCL_C_VERSION` starts at 1.1. On core 3.x use the matching revision in `CL_DEVICE_OPENCL_C_ALL_VERSIONS` for the patch, not the maximum supported revision. Before 3.0 use `CL_DEVICE_OPENCL_C_NUMERIC_VERSION_KHR` only when advertised on the device. On 1.0 the KHR selector reports 1.0 and the legacy language selector is not called. Without KHR, 1.0 has no reported language version. |
| OpenCL C revision and optional feature inventories | `CL_DEVICE_OPENCL_C_ALL_VERSIONS` and `CL_DEVICE_OPENCL_C_FEATURES` are core 3.0 selectors with no KHR equivalents. Before 3.0 the inventories are unavailable. No capability is filled in from version tables. |

Legacy numeric fields are decimal; vendor suffixes, including digits and dots,
are not version components. A numeric runtime or language revision must agree
with the corresponding text where one is reported. Legacy text has no patch;
a native numeric patch of zero is preserved. An empty OpenCL C string means
no language version was reported; the core revision inventory must then be
empty. The compiler flag covers source or IL compilation, so it does not turn
an empty source-language observation into an error. An empty core feature
inventory is a successful observation, not a claim about other capabilities.

Names are exact and case-sensitive. The first NUL ends a fixed-size native
name; any bytes after it are ignored. Legacy extension lists permit repeated,
leading, and trailing spaces, not duplicate names. Versioned extension and
feature arrays reject duplicate names, even with conflicting versions. An
extension may report `0.0.0`; no version is invented for a legacy extension.
Language records must use `OpenCL C` and supply unique major/minor revisions.
A duplicated revision with different patches is ambiguous and rejected.

A version or extension indication permits the selector, not the capability.
An advertised/core selector failure is never treated as absence. Original
native errors are retained; `CL_INVALID_VALUE` on fill causes a retry only if
a successful probe independently confirms growth. Versioned arrays check
alignment, stride, explicit byte counts, bounds and complete names. A short
successful fill is re-probed rather than published immediately. Scratch
storage is per call, and query limits and borrowed-handle ownership follow
existing discovery. The static crate adds no native entry point or C source.

## Qualification gates

- Registry integrity, deterministic regeneration, Python tests and exact Raw
  baseline. Coverage: 42 commands, 48 registry types, 155 constants, 12
  synthesized declarations. The archive audit requires the unchanged 37
  core-1.x direct imports.
- Pinned C headers test core/KHR scalar and record layouts, offsets, stride,
  selector values and version bit boundaries. Controls require the intended
  ABI or discovery diagnostic rather than a build failure or timeout.
- Strict mocks reject extra and mis-scoped calls. They exercise legacy/KHR/core
  paths, failure status, malformed replies, bounds, retries and independent
  concurrent fills. CI repeats the binary 20 times on each native architecture.
- Independent live queries compare runtime versions, extensions, compiler flag,
  language revisions and feature macros using the system loader.
- The capabilities example is the 13th Alire consumer, tested in a checkout
  and an Ada-only stage. GNATdoc documents `OpenCL.Discovery.Versions`, also
  available as `OpenCL.Versions`. The API stays in the existing discovery
  group and the consumer is listed in the existing examples catalog. The
  enhancer and Pages workflow are unchanged.

## Local execution record

The generator suite contains 89 Python tests. The deterministic discovery
binary covers 98 existing discovery scenarios and 43 capability scenarios;
20 repeated passes are required per native architecture. The two new ABI
controls and ten new discovery controls extend the previous CI campaign from
313 to 325 mutation/control cases per architecture. Each expected diagnostic
is asserted by the corresponding runner. The source revision and merge preview
are recorded in the PR and in workflow provenance rather than self-referenced
in this file.

## Runtime evidence and limits

Local Linux x86-64: isolated Debian 13 PoCL 6.0 reports one OpenCL 3.0 CPU
device. Independent queries matched 5 platform extensions, 24 device
extensions, 4 OpenCL C revisions, and 21 optional feature macros. The
backwards-compatible OpenCL C version is 1.2, independently of runtime 3.0.
The AMD OpenCL 2.1 platform and both OpenCL 2.0 AMD devices matched legacy
queries; the core-only compiler inventories were unavailable. A mock is not
real ICD evidence: real OpenCL 1.x is `NOT_EXECUTED` (no ICD identified), and
pre-3.0 KHR is covered by mocks. Native AArch64 and Ubuntu PoCL are tracked by
hosted PR checks. An inventory is not a claim of OpenCL conformance, supported
execution, or an ABI on untested platforms.

Workflows: [native CI](../../.github/workflows/ci.yml) and
[Pages qualification](../../.github/workflows/pages.yml).

## R1 — independent review corrections

The independent review accepted the selector/loader architecture at
`9dab9063c76e6abfbf1dba3eb07b596ee9237165`, tree
`50fe8fffe28e1deae7c4f5b776f761a37ec39717`, but found three gaps: no public
version comparison API, incomplete 1.x selector-boundary evidence, and
missing comparison, compatibility and resource mutation controls. A disposable
Ada consumer reproduced the missing `Compare` declaration on the reviewed
revision. The reviewed ledger ran 98 general and 43 capability scenarios; it
had no explicit 1.1 scenario or pre-3.0 device numeric/extension array case.
The original [native CI](https://github.com/zackboll/opencl_ada/actions/runs/50589334378)
and [Pages qualification](https://github.com/zackboll/opencl_ada/actions/runs/50589334452)
passed and are retained. `origin/main` remained at
`81d914ed123acb57878750803d8bb1f867b8f182`, already in the PR ancestry.

### Public comparisons

`OpenCL.Discovery.Versions` (also `OpenCL.Versions`) adds overloaded `Compare`
for `Version_Triple` and `Report` and overloaded `Meets_Minimum` for a
major/minor pair or a full triple. Triple comparison uses field comparisons,
not subtraction, encodings, or narrower types. Its equality agrees with
Ada componentwise equality. Report comparison is **semantic**: predefined
Ada `Report` equality still includes provenance. No representation changed.

| Left observation | Right version or requirement | `Compare` | `Meets_Minimum` (major/minor) | `Meets_Minimum` (full triple) |
| --- | --- | --- | --- | --- |
| 1.2 legacy | 2.0.0 numeric | Less | Not_Met | Not_Met |
| 1.2 legacy | 1.1.4095 numeric | Greater | Met | Met |
| 1.2 legacy | 1.2.0 numeric | Indeterminate | Met | Met |
| 1.2 legacy | 1.2.1 through 1.2.4095 numeric | Indeterminate | Met | Indeterminate |
| 1.2 legacy | 1.2 legacy | Indeterminate | — | — |
| 1.2 legacy | 1.1 legacy | Greater | — | — |
| 1.2.0 core | 1.2.0 KHR | Equal | Met | Met |
| 1.2.0 core | 1.2.1 numeric | Less | Met | Not_Met |
| Unavailable | Any numeric version, even 0.0.0 | Indeterminate | Indeterminate | Indeterminate |
| Any report | Unavailable report | Indeterminate | — | — |

An unknown patch can be any value in 0..4095. At an equal revision, the range
establishes a full minimum of patch zero without establishing the observed
patch or full-version equality. If an observation is unavailable, it gives
no version evidence; even two unavailable reports do not compare equal.
The capabilities example prints both kinds of requirements independently of
its optional-feature lookup. No version check establishes feature support.

### Selector boundary and scenarios

The pinned `CL_VERSION_1_1` registry membership establishes where
`CL_DEVICE_OPENCL_C_VERSION` begins. A pre-3.0 KHR selector still requires an
exact extended-versioning advertisement at the scope being queried.

| Scripted runtime without KHR | Runtime version and extensions | Legacy OpenCL C text | Core-only language/feature arrays |
| --- | --- | --- | --- |
| 1.0 | Legacy text and names only | Not queried; no language observation | Not queried; unavailable |
| 1.1 | Legacy text and names only | Queried; 1.1 with unknown patch | Not queried; unavailable |
| 1.2 | Prior legacy discovery and loader computation retained | Queried when requested | Not queried; unavailable |

The strict ledgers exercise both directions of platform/device advertisement
isolation, successful pre-3.0 KHR device numeric and extension-array replies,
original native failures, and different feature decisions against the same
3.0 runtime text. Each ledger checks selector, identity, capacity and call
count. A few negative-control cases provide safe replies to otherwise
forbidden calls so that the mutant reaches a semantic assertion; the clean
path still must consume exactly its expected prefix. General discovery stays
at 98 scenarios. Capability scenarios grow from 43 to 66 (+23), and an
independent Ada consumer adds 52 table-driven comparison/decode checks,
including reversed operands, numeric transitivity and field extremes. CI
repeats the expanded suite twenty times per native architecture.

### Mutation controls and intended diagnostics

| Production defect(s) injected | Cases | Required diagnostic |
| --- | ---: | --- |
| Wrong patch mask; swapped minor and patch extraction | 2 | `decode fields 2` |
| Minor before major; patch before minor; ignore patch | 3 | `triple precedence: major`, `minor`, `patch`, respectively |
| Substitute zero for the unknown patch; equate unavailable observations | 2 | `report ordering 1` or `report ordering 2` |
| Coerce uncertain minimum to `Met` or to `Not_Met` | 2 | `minimum requirement 1` |
| Substring lookup; invented legacy extension version | 2 | `1.1 extension lookup rejects substrings` or `1.1 extension version is not fabricated` |
| Reuse platform KHR advertisement for device query | 1 | `platform-only KHR advertisement does not authorize a device array` |
| Call language text on 1.0; suppress language text on 1.1 | 2 | Expected selector `0x1030`, got `0x103d`, or the inverse, at device-info operation 3 |
| Infer `__opencl_c_fp64` from core runtime | 1 | `3.0 feature decisions follow the inventory: NOT_FOUND` |
| Remove allocation limit; ignore configured retry limit | 2 | `R1 array allocation limit` or `R1 versioned retry limit` |

The R1 runner requires unique anchors, successful builds, and the named
assertion (or the exact selector-ledger diagnostic for the two boundary
controls) within the existing execution bound. A build error, timeout, or
an unrelated fixture abort cannot pass. All edits stay in disposable trees.
The new cases are 17 production negative controls and one unmodified control;
there are no new fixture-model or instrumentation mutations.

| Qualification inventory | Reviewed | R1 |
| --- | ---: | ---: |
| Commands / registry types / registry constants / synthesized | 42 / 48 / 155 / 12 | 42 / 48 / 155 / 12 |
| Direct OpenCL imports / Python tests / independent consumers | 37 / 89 / 13 | 37 / 89 / 13 |
| General discovery / capability / comparison-decode | 98 / 43 / 0 | 98 / 66 / 52 |
| Production negative controls (including ABI/loader) | 295 | 312 |
| Fixture-model controls | 7 | 7 |
| Instrumentation controls | 3 | 3 |
| Unmodified controls | 20 | 21 |
| Total mutation/control cases | 325 | 343 |

### Real versus simulated compatibility

Native Linux x86-64 PoCL 6.0 computation and capability comparisons, empty
ICD behavior, and isolated legacy-loader computation and resolver tests are
separate gates. The earlier AMD OpenCL 2.1 platform / 2.0 device qualification
is retained; the updated capabilities example was also run on the same AMD
ICD and printed `MET` for 1.2 and `INDETERMINATE` for 2.0.1 while the core-only
feature inventory remained unavailable. Neither a mock nor the legacy-loader
computation fixture qualifies a real 1.x ICD. Real 1.x remains `NOT_EXECUTED`;
no complete 1.0 or 1.1 execution support is simulated or claimed. Hosted
Python 3.10, native x86-64/AArch64 PoCL, and Pages results belong to the R1
PR checks. The crate version, managed discovery signatures, Raw declarations,
coverage, licensing, enhancer and deployment workflow are unchanged.