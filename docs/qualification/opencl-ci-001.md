# OPENCL-CI-001 — PR qualification architecture

## Required checks

[CI](../../.github/workflows/ci.yml) runs the following checks on PRs, pushes
to `main`, and manual dispatches. The native and sampler jobs run in parallel
with the generator and inventory; only mutation shards wait for the inventory.

| CI job | Qualification |
| --- | --- |
| Generator / Python 3.10 | Pinned inputs, generator tests and committed output, managed compatibility, compatibility inventory and its negative controls. |
| Mutation qualification inventory | Check the assignment and both runner mappings, run inventory negative controls, and emit the validated eight-cell matrix. |
| Ada 2022 / PoCL (two native runners) | Generator checks on each architecture; eleven loader export checks; runner identity and toolchain versions; Ada library build, C ABI, mocks and live PoCL; 14 repetition steps (16 mock invocations, each repeated 20 times); 19 independent Alire consumers; isolated OpenCL 1.2 simulator; public GNATdoc; empty ICD; historical Raw API baseline; integrated whitespace. The queue test still runs the resolver negative controls inside `alr test`. |
| Sampler negative controls (two native runners) | Independent unmodified library build, then the sampler, image argument and command lifetime controls. |
| Mutation shards (four per native runner) | All 17 mutation suites formerly in each native job and the later OPENCL-020 `user_event` suite, once per architecture. Suites still stage isolated source copies, run the original controls and require the original rejection diagnostics. |
| Qualification complete | Runs with `always()`. Requires success from each direct dependency and a separate success marker from each of the 12 native, sampler and shard matrix cells. Failure, cancellation, or a missing/skipped cell cannot pass. |

The native matrices use `ubuntu-24.04` (x86-64) and `ubuntu-24.04-arm`
(AArch64). Each runner has its own checkout and environment.
[Shared setup](../../.github/actions/setup-opencl-ada/action.yml) installs the
same loader, headers and PoCL packages, checks the real architecture, and uses
the existing setup action pin and Alire 2.1.1 with caching disabled. Only the
native jobs opt in to the loader export checks, in their original order before
Alire setup. No compiled output is cached or shared. A shard runs every
assigned suite even if one fails, but the job fails if any suite fails.

[Documentation / GitHub Pages](../../.github/workflows/pages.yml) is a
separate, unchanged qualification workflow. Require both `Qualification
complete` and `Build and qualify documentation` when configuring required PR
checks. PRs never upload or deploy a Pages artifact; publication is restricted
to `main` in `zackboll/opencl_ada`. CI cancellation groups are keyed by PR
number, so a newer run cancels only a prior CI run of that PR. Non-PR CI groups
use the unique run ID to avoid displacing even a pending `main` run. Pages
concurrency and publication rules are unchanged.

## Shard allocation and baseline

[PR #23](https://github.com/zackboll/opencl_ada/pull/23), head
`686b32130e734c7071d4a96dd302cb97c07e04aa`, is the qualification baseline.
Hosted [CI run 51106288416](https://github.com/zackboll/opencl_ada/actions/runs/51106288416)
passed with the following elapsed job times:

| Job | Baseline elapsed |
| --- | ---: |
| Generator / Python 3.10 | 0m 17s |
| Ada 2022 / PoCL | 39m 39s |
| Ada 2022 / PoCL (AArch64) | 26m 36s |
| Sampler negative controls (x86-64) | 3m 16s |
| Sampler negative controls (AArch64) | 2m 22s |
| Qualification complete | 0m 02s |
| Documentation build and qualification ([separate run](https://github.com/zackboll/opencl_ada/actions/runs/51106288356)) | 4m 21s |

**CI wall-clock:** 39m 49s (workflow creation to completion).
**Aggregate CI runner time:** 72m 12s (sum of job durations, excluding Pages).
The x86-64 mutation steps accounted for about 33 minutes of the native job.
The following sums of baseline suite step times guided the allocation. They do
not include new shard setup, inventory latency, or runner queueing.

| Shard | Suites (in execution order) | x86-64 | AArch64 |
| --- | --- | ---: | ---: |
| 1 | `buffer_mapping`, `image`, `async`, `context`, `abi` | 8m 16s | 5m 42s |
| 2 | `image_operation`, `argument`, `event`, `queue` | 8m 02s | 5m 33s |
| 3 | `transfer`, `execution`, `kernel`, `discovery` | 8m 19s | 5m 41s |
| 4 | `buffer_operation`, `program`, `buffer`, `capability_r1` | 8m 27s | 5m 31s |

The **10–14 minute** target is for hosted CI wall-clock, not the sum of job
times. Independent runner setup can increase aggregate runner time even when
the longest path is shorter. The candidate's hosted comparison is pending:
publication is gated on PR #23 merging. Use a successful PR attempt, record the
run ID and head, and record the duration of each job (including each shard) plus
the step-summary suite times, separately from the critical path. Use:

```sh
gh run view RUN_ID -R zackboll/opencl_ada \
  --json headSha,attempt,conclusion,createdAt,startedAt,updatedAt,jobs
```

On a completed first attempt, calculate wall-clock as `updatedAt - createdAt`
(includes queueing), and runner time as the sum of `completedAt - startedAt`
for all CI jobs. Compare the separate documentation build job duration to
4m 21s, and confirm that its deploy job was skipped on the PR.

The counts in the table above describe the current workflow; the measurements
and shard table below are the 17-suite CI-001 baseline. OPENCL-020 added
`user_event` to shard 2.

## Local gate equivalence

The minimum-Python job and Pages workflow are unchanged. Expanding the shared
setup reproduces all 26 retained native steps and all four retained sampler
steps from PR #23; the native architecture check moved to shared setup and
now also runs in the sampler and shard jobs. Comparing the old native script
invocations to the emitted matrix found exactly 17 suites per architecture,
with no changes to their code or expected diagnostics. The aggregate shell
gate accepted full success and rejected 68 controls substituting a failure,
cancellation, skip or missing result for each dependency or matrix cell.

Local qualification passed on Debian x86-64 with Alire 2.1.1, GNAT 16.1.0,
PoCL 6.0 and the pinned Oclgrind 21.10 simulator. The generator and inventory
tests passed on Python 3.10.19 and 3.13.5. All original native gates passed,
including the resolver controls via `alr test`, all 20-iteration steps,
loader export and empty ICD checks, all 18 consumers on both local runtimes,
GNATdoc, and the Raw and whitespace commands from a fresh shallow clone.
Both workflows passed actionlint 1.7.12. The unchanged Pages workflow was
qualified locally with two identical builds, negative controls, and desktop
and mobile browser journeys under the repository prefix.

| Local x86-64 check | Elapsed |
| --- | ---: |
| Generator and compatibility (Python 3.10) | 22.2 s |
| Ada build and `alr test` | 63.2 s |
| Repetition gates and empty ICD | 6.5 s |
| PoCL consumers | 63.7 s |
| Isolated simulator, including its consumers | 80.4 s |
| Loader checks, Raw baseline and GNATdoc | 4.3 s |
| Sampler controls | 168.1 s |
| Mutation shard 1 | 423.8 s |
| Mutation shard 2 | 406.7 s |
| Mutation shard 3 | 400.7 s |
| Mutation shard 4 | 420.3 s |
| Pages qualification | 24.9 s |

All four shards passed. Their suite totals were measured concurrently on one
development host; they exclude runner setup. These measurements are not
hosted job or critical-path times, and do not substitute for the AArch64 run.

## Adding or moving suites

1. Add a `tools/tests/qualify_<suite>_mutations.py` runner with an unmodified
   control and explicit rejection diagnostics. Run it standalone with the
   native setup before adding it to CI.
2. Add its name to the independent `REQUIRED_SUITES` set in
   [`qualify_ci_inventory.py`](../../tools/tests/qualify_ci_inventory.py) and to
   exactly one shard in [the manifest](../../.github/qualification-shards.json).
   Use the per-suite timings to balance the work on both architectures. Moving
   a suite between shards only changes the manifest.
3. Run the checks below. The inventory rejects omitted/duplicate assignments,
   a missing architecture or wrong runner, and duplicate manifest keys.
4. If changing the number of shards or architectures, update the inventory's
   required matrix, the per-cell success markers and the aggregate assertions
   together. Validate the matrix and review the hosted run before relying on it.

```sh
actionlint
python3 -m unittest discover -s tools/tests -p test_ci_inventory.py -v
python3 tools/tests/qualify_ci_inventory.py --matrix
python3 tools/tests/qualify_ci_inventory.py --run-shard 1
```
