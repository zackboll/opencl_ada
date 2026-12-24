# SPDX-License-Identifier: Apache-2.0
"""Apply the shard's compiler and process-group budget, without changing oracles."""

import os

JOBS_ENV = "OPENCL_MUTATION_COMPILER_JOBS"


def budgeted(args):
    jobs = os.environ.get(JOBS_ENV)
    if jobs is None:
        return args  # Standalone suites retain the original invocation.
    if args[:3] == ["alr", "-n", "build"]:
        # Alire 2.1.1 prepends -j0. GPRbuild 26.0.1 uses the last -j.
        return [*args, *([] if "--" in args else ["--"]), f"-j{int(jobs)}"]
    if args[0] == "timeout":
        # GNU timeout otherwise creates a new process group. These mocks
        # spawn no subprocesses; keep them in the shard's cancellable group.
        return ["timeout", "--foreground", *args[1:]]
    return args