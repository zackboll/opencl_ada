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