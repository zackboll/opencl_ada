# OPENCL-DOC-002 — Released enhancer qualification (blocked)

## Publication baseline

[PR #14](https://github.com/zackboll/opencl_ada/pull/14) is merged.
`origin/main` and [live Pages provenance](https://zackboll.github.io/opencl_ada/provenance.json)
both identified commit `610728ca84865e96f92fa5420e7414cd34aecffd`, tree
`b8807d02127f6c72e5adf111c29d42036ee45ef4`, version `0.1.0-dev` and prefix
`/opencl_ada/`. The [baseline Pages build and deploy](https://github.com/zackboll/opencl_ada/actions/runs/50572399487)
and [baseline native CI](https://github.com/zackboll/opencl_ada/actions/runs/50572399469)
succeeded at that revision. HTTPS is enforced and the Pages environment allows
the `main` branch only.

- The landing page has getting-started instructions, managed and Raw API links,
  source revision, Apache-2.0 license, architecture and roadmap links. The
  examples and generated coverage pages respond over HTTPS.
- The current API reference is a responsive grouped package index and
  standalone native declaration content wrapped in the project site shell.
  Entity links use GNATdoc anchors. The inspected API index and package pages
  have no search, token highlighting or source-line navigation. The site shell
  has light/dark CSS and a Git revision link; that is not source browsing.
- Two local clean builds of the unchanged baseline matched byte-for-byte
  (`PYTHONHASHSEED` varied), and 26/26 served files matched the local baseline
  over HTTPS (excluding the generator marker `.nojekyll`). The existing six
  website negative controls passed. Chromium 149.0.7827.55 passed the existing
  `/opencl_ada/` desktop/light (1440×960) and mobile/dark (390×844) tests with
  JavaScript disabled. These results do **not** qualify an enhanced site.

## Official release under test

[v0.1.10](https://github.com/zackboll/ada-gnatdoc-enhancer/releases/tag/v0.1.10)
was officially published on 2026-12-19. Its tag and published provenance
identify commit `9dbc8bc91a0f916d033c62a5f2e106bf44036e2a`, tree
`75b4918e6a66670fd7ce1181ed208ca6f93043b9`. This matches the merged
[release PR #52](https://github.com/zackboll/ada-gnatdoc-enhancer/pull/52),
[independent review](https://github.com/zackboll/ada-gnatdoc-enhancer/pull/52#issuecomment-7856828517)
and [merged-main release qualification](https://github.com/zackboll/ada-gnatdoc-enhancer/actions/runs/50414520980)
(9/9 jobs succeeded). The release asset digests, downloaded `SHA256SUMS`, and
release provenance agree. The downloaded assets verified as follows:

| Asset | SHA-256 |
| --- | --- |
| `ada_gnatdoc_enhancer-0.1.10-py3-none-any.whl` | `a330ad5f13ebef89032af80ea6ce170caf4ce78ea0e845e32d4659807ec1c553` |
| `ada_gnatdoc_enhancer-0.1.10.tar.gz` | `136addc931f5124abe8d1ff1bb3fa8647f745bb31b3130c01cbad8e215e0dc42` |
| `release-provenance.json` | `85b317c2d7f08b2a1d5c0b51154550684bf60e43b6a1d714426696ad0d59d28d` |

The official wheel was installed offline with `--no-index --no-deps` in an
isolated Python 3.13.5 venv. There are no core Python dependencies. No optional
guide extras were needed to reproduce the failure. GNATdoc came from the
Alire-pinned `gnatdoc_bin=26.0.0` release (banner `26.0.0 (20260415)`). No
runtime dependency or version change was made to `opencl_ada`.

## Native API and source scope

In a clean export of the baseline commit, `alr -n build` and the existing
`tools/tests/qualify_gnatdoc.sh` passed. The native output contained 19 package
pages, 501 declaration sections (native `h4` anchors), its index and CSS.
There are 17 public library specifications in `src/` with 11 corresponding
implementation files. This is a **candidate source scope from the checkout**,
not an enhancer eligibility or publication claim. The source directory Git
tree is `267d2f23282fef519b165d698d7a60fe5a9ef16a`.

| Native package | Specification filename under `src/` | Standalone body | Native sections |
| --- | --- | --- | ---: |
| `OpenCL` | `opencl.ads` | No | 0 |
| `OpenCL.Buffers` | `opencl-buffers.ads` | Yes | 24 |
| `OpenCL.Command_Queues` | `opencl-command_queues.ads` | Yes | 20 |
| `OpenCL.Contexts` | `opencl-contexts.ads` | Yes | 12 |
| `OpenCL.Discovery` | `opencl-discovery.ads` | No | 7 |
| `OpenCL.Discovery.Borrowing` | `opencl-discovery-borrowing.ads` | No | 3 |
| `OpenCL.Discovery.Devices` | `opencl-discovery-devices.ads` | Yes | 35 |
| `OpenCL.Discovery.Platforms` | `opencl-discovery-platforms.ads` | Yes | 8 |
| `OpenCL.Events` | `opencl-events.ads` | Yes | 32 |
| `OpenCL.Events.Borrowing` | `opencl-events-borrowing.ads` | No | 2 |
| `OpenCL.Events.Execution` | `opencl-events-execution.ads` | Yes | 4 |
| `OpenCL.Events.Transfers` | `opencl-events-transfers.ads` | Yes | 24 |
| `OpenCL.Execution` | `opencl-execution.ads` | Yes | 12 |
| `OpenCL.Kernels` | `opencl-kernels.ads` | Yes | 51 |
| `OpenCL.Programs` | `opencl-programs.ads` | Yes | 22 |
| `OpenCL.Raw` | `opencl-raw.ads` | No | 232 |
| `OpenCL.Results` | `opencl-results.ads` | No | 6 |
| `OpenCL.Results.Scalars` | `opencl-results.ads` (nested generic) | No | 3 |
| `OpenCL.Results.Sequences` | `opencl-results.ads` (nested generic) | No | 4 |

The four private library units (`OpenCL.Buffer_Ranges`, `OpenCL.ND_Ranges`,
`OpenCL.Property_Lists`, `OpenCL.Queries`) and their bodies are outside the
publication scope. All imported Raw operations lack Ada implementations;
they may only get specification destinations. No source files were authorized
or published by this investigation.

## Independent reproduction and test result

[Enhancer issue #56](https://github.com/zackboll/ada-gnatdoc-enhancer/issues/56)
contains a complete independent fixture, commands, and a positive control.
On OpenCL's actual pristine native site, the official `inventory`,
`enhance --dry-run` and source-distribution `pin_source_view.py --schema-version 2`
all fail with `unrecognized or duplicated native package: OpenCL.Results.Sequences`.
The pin utility writes no evidence file. The two Results generics are valid and
public, but declared inside `OpenCL.Results` at lines 48 and 90, not separate
library units. The release's source inventory discovers one library-unit
identity per `.ads`, whereas GNATdoc emits a separate native page and index
entry for each public nested generic.

The seven-line `Probe` fixture compiles and GNATdoc emits `Probe` and
`Probe.Nested`. Released v0.1.10 and v0.1.9 both reject `Probe.Nested` with the
same diagnostic and exit 2, even without search or source-view options. Schema-2
pinning on the fixture fails too. In a separate clean input with only a flat
package and subtype, released v0.1.10 passes inventory, enhancement and
verification. No input HTML was rewritten and no installed file was patched.

## Cutover gates still outstanding

There is no qualified enhanced artifact: no authorized source manifest, source
pages or source-link coverage, search results, enhanced browser screenshots,
or enhanced determinism/negative-control results. The build aborts before
constructing any destinations, so there is no per-declaration omission ledger
yet. Do not infer omissions or matches from native section counts. In
particular `Failed_Needs_Sync` is a literal of `Transfer_State`, not a separate
native declaration section; qualification should require navigation to a
verified native declaration or record the search limitation, never synthesize
a literal anchor. Example highlighting and API links were not qualified.

Resolve the nested-package limitation through an independently reviewed enhancer
change and official release. Then qualify that release on the complete OpenCL
tree and carry out the [documentation policy](../site/policy.md). Do not omit
the Results pages, change Ada ownership to fit the tool, authorize a partial
tree, or adopt a candidate build. This record does not change the active site
pipeline or authorize publication or merge.
