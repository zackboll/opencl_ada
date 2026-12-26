# Public documentation policy

OPENCL-DOC-002 establishes the standard for the enhanced API reference. Adoption
is blocked by [enhancer issue #56](https://github.com/zackboll/ada-gnatdoc-enhancer/issues/56);
the [qualification record](../qualification/opencl-doc-002.md) explains why the
existing site remains unchanged. OPENCL-COMPAT-001 and OPENCL-015 are deferred
until the documentation upgrade is complete.

## Required pipeline

- Use a qualified official `ada-gnatdoc-enhancer` release. Pin its wheel URL,
  exact version and SHA-256, GNATdoc 26.0.0, and the documentation-only tools
  and dependencies. Install the enhancer in an isolated Python environment;
  it is not an Alire dependency. Do not use a branch, release preparation
  build, or locally patched installation.
- Generate pristine public GNATdoc HTML from the exact Git revision. Keep the
  native GNATdoc and contract gates. Use the released inventory, enhancement
  and independent verification commands. Do not feed rewritten HTML into the
  enhancer or duplicate its renderer, router, search or source browser.
- Provide Ada syntax highlighting, light and dark presentation, package,
  operation and overload navigation, verified API and type cross-references,
  and full documentation search (`[search]` schema 1, `mode = "documentation"`).
  A package navigation filter alone is not full search. Core navigation must
  work with JavaScript disabled; search must be local, without a CDN or service.
- Use schema-2 source browsing (`mode = "public-specifications-and-bodies"`),
  with approved source/native evidence. Provide verified specification and
  implementation links, line anchors and supported return links. Do not invent
  anchors, overload destinations or Ada bodies for imported declarations.
- Preserve the Pages hostname and `/opencl_ada/` prefix, landing and getting
  started pages, twelve runnable examples, generated binding coverage,
  architecture and lifetime contracts, roadmap, licensing and revision
  provenance. Use released enhancer features for any example highlighting or
  API linking, and qualify what is actually rendered.

## Updating source authorization

When Ada declarations, implementations or pristine native output change, make
source authorization an explicit part of the PR review:

1. Generate pristine GNATdoc HTML with the unchanged native checks and pinned
   toolchain, in a clean export of the proposed revision. Keep the pristine
   `api/` tree separate from the publication candidate.
2. Use `scripts/pin_source_view.py` from the matching, checksum-verified
   official source distribution. Pass `--schema-version 2`, the project root,
   a project-relative copy of the enhancer config **without** `[source_view]`,
   the pristine site root (containing `api/`), and a **new** output path inside
   the project but outside the site. Follow the selected release's
   [source-view contract](https://github.com/zackboll/ada-gnatdoc-enhancer/blob/v0.1.10/docs/source-view.md).
3. Review every complete eligible file before authorizing it, including private
   parts in public specifications and internal helpers and comments in public
   package bodies. Compare the generated evidence with the committed source and
   actual pristine output. Verify that private library units, dependencies and
   unrelated files do not enter the inventory. Commit the reviewed JSON and
   its matching `native_manifest` and `native_manifest_sha256` settings.
4. An ordinary build verifies the committed pins. If source or native bytes
   drift, fail the build; never regenerate evidence to make it pass. Keep the
   publication file allowlist and internal links/provenance checks. Record
   native API coverage separately from eligible files, published source pages,
   verified specification/implementation destinations and each omission with
   its reason. Verify that destinations match the committed Ada and native
   profiles, not merely that a target with the right name exists.

## Qualification and delivery

Build twice from clean inputs and compare the complete site by path and bytes.
Test under `/opencl_ada/` in Chromium on desktop and mobile, in light and dark
modes. Exercise search (qualified, unqualified, partial and overloaded names),
type and operation navigation, direct URLs and browser history, source links
and line anchors, local/offline source browsing, and core navigation with
JavaScript disabled. Preserve landing, example and coverage journeys. Retain
screenshots, file hashes, exact commit/tree and verification results outside
the publishable directory. Reject missing API/source files, broken links,
incorrect source revision or line anchors, swapped declaration destinations,
forged search results and unapproved publication assets.

Deploy only the exact qualified artifact, without regeneration, from `main`
through the existing Pages environment. After a separately authorized merge,
verify the hosted site and revision publicly over HTTPS.

Future OpenCL API development must preserve these features. If a declaration
exposes an enhancer limitation, reproduce and report it upstream. Resolve it
through a separately reviewed, officially released enhancer change before
cutting over or publishing the affected update. Do not drop public declarations,
relax verification, or switch an enhanced site back to plain GNATdoc to get a
passing build.
