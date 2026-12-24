# OPENCL-CI-CPU-001 — Mutation execution within one runner

The eight hosted mutation shards from [PR #24](https://github.com/zackboll/opencl_ada/pull/24)
are unchanged: four on x86-64 and four on AArch64, with the same 17 suites on
each architecture. Sampler negative controls remain separate on each
architecture. The native, ABI, runtime, documentation, and aggregate job gates
retain their existing requirements. No compiled outputs are cached.

## Compiler and runner budget

Alire 2.1.1, the pinned setup action, and GPRbuild 26.0.1 are not a serial
baseline. With verbose output, a discovery mock build in a fresh staging tree
showed the spawn below (`<project>` abbreviates the staged project path):

```text
gprbuild -v -s -j0 -p -P <project> -f -XDISCOVERY_TEST_MODE=mock
gprbuild -v -s -j0 -p -P <project> -f -XDISCOVERY_TEST_MODE=mock -j2
```

On an affinity mask of four CPUs, 20 ms sampling observed peaks of **28**, **2**,
and **1** compiler frontends for the default, trailing `-j2`, and trailing `-j1`
respectively. The job count must be passed after `alr build --`; appending it
preserves every original GPRbuild argument and the last `-j` wins. Mutation
shards explicitly select GNAT 16.1.0 and GPRbuild 26.0.1, matching the versions
that the baseline resolved on both architectures. Other gates keep their
original setup and compiler invocations.

The coordinator caps the build slots at four and takes the minimum of the CPU
affinity count, the floor of the tightest visible Linux cgroup v2 CPU quota, and
a memory budget of one slot per GiB after reserving 512 MiB. Memory headroom is
the lesser of Linux `MemAvailable` and the remaining capacity under each
visible cgroup v2 memory limit or high watermark. There is a one-slot fallback
on constrained runners. The default uses at most two suite workers and splits
the slots evenly; explicit `--workers` and `--compiler-jobs` cannot exceed
the budget. The runtime does not schedule case-level work inside these workers.

## Isolation and failure accounting

- Every suite runs as a separate Python process. The case loops, mutation
  identities, unmodified controls, compiler switches other than `-j`, exit
  expectations, and diagnostic matchers are unchanged. Cases already copy their
  source and fixtures into disposable directories with local projects and
  relative Alire path pins; none of the 17 suites writes build products back to
  the checkout. ABI cases also stage a private empty ICD directory.
- The shard assigns each suite its own `TMPDIR`, `XDG_RUNTIME_DIR`, Alire
  settings/cache, PoCL cache path, and captured log. The preinstalled GNAT and
  GPRbuild are shared inputs, not shared builds. The worker settings disable
  automatic index installation/refresh and shared dependency builds; the case
  manifests depend only on the staged local package. No Alire settings are
  written outside the shard's temporary tree during worker execution.
- A suite failure or timeout still allows the other scheduled suites to run
  and fails the shard. A cancellation stops new dispatches, terminates active
  process groups, reaps the suite processes, and removes the temporary tree.
  The GNU `timeout` wrappers for these mocks stay in their suite process group
  without changing the mock timeout or diagnostic checks. Results and logs are
  emitted once, in inventory order. Cancelled and unstarted suites cannot pass.
- The regression tests check serial/parallel case identity and order, duplicate
  and missing work, worker and launch failure, timeout, cancellation and
  descendant cleanup, worker and compiler budgets, isolated temporary state,
  and shard status/summary accounting.

## Reproducing the comparison

Run on a four-CPU affinity mask with sufficient RAM, using the same crate and
installed tools for each trial. `--workers 1` is the serial-suite reference; it
does not mean a serial compiler.

```sh
python3 tools/tests/qualify_ci_inventory.py --run-shard 2 --workers 1 --compiler-jobs 4
python3 tools/tests/qualify_ci_inventory.py --run-shard 2 --workers 2 --compiler-jobs 2
python3 tools/tests/qualify_ci_inventory.py --run-shard 2 --workers 4 --compiler-jobs 1
```

The `Mutation metrics` line and GitHub job summary report elapsed wall time,
user and system CPU time, the fraction of effective CPU capacity used, and
sampled peaks for aggregate process-tree RSS, temporary disk blocks, and active
compiler frontends. Samples are taken every 0.5 seconds: RSS can double-count
shared pages, and sampling can miss brief peaks. CPU time is the sum of the
coordinator's and reaped children's user and system CPU time. These measurements
exclude shard setup and runner queueing. Compare hosted wall-clock separately
from the sum of job durations and the longest eligible-to-start queue delay.

The local host was x86-64 Linux (Ryzen 9 7945HX, 32 logical CPUs, 86 GiB
RAM). The benchmark restricted each trial to four CPUs using affinity; the
visible cgroups did not impose a CPU quota or memory limit. Each run rebuilt
the same mutation inputs with Alire 2.1.1, GNAT 16.1.0 and GPRbuild 26.0.1.
The host was shared and the benchmark was not a simulation of GitHub's
scheduler; compare within the same workload and report hosted results separately.

The image-operation suite determines much of shard 2's critical path, and
the sampler suite is a separate job. Both are candidates for a future
case-level benchmark. A long suite tail is not itself evidence that adding
case workers under the same compiler budget improves wall time. This change
keeps a single scheduling layer and leaves both case loops serial.

Do not consolidate shards on the basis of suite timings alone. Fewer jobs may
reduce repeated setup and runner queueing, but may also lengthen the critical
shard. Use the measured hosted queue and per-suite costs on both architectures
to model that trade-off before changing the matrix or aggregate requirements.