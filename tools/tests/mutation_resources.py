# SPDX-License-Identifier: Apache-2.0
"""Linux runner limits and sampled resource use for mutation qualification."""

from dataclasses import asdict, dataclass
import os
from pathlib import Path
import resource

MIB = 1024 ** 2
CGROUP = Path("/sys/fs/cgroup")
PROC = Path("/proc")


def read(path):
    try:
        return path.read_text().strip()
    except OSError:
        return ""


def cgroups():
    # Check inherited limits too: the leaf can say "max" while its parent
    # (e.g. a systemd user slice) imposes a quota. A container namespace can
    # expose its current group at the mount root.
    path = next((line[3:] for line in read(PROC / "self/cgroup").splitlines()
                 if line.startswith("0::")), "/")
    group = CGROUP / path.lstrip("/")
    while True:
        yield group
        if group == CGROUP:
            break
        group = group.parent


@dataclass(frozen=True)
class Limits:
    online_cpus: int
    affinity: tuple
    cpu_quota: float | None
    memory_limit_bytes: int | None
    memory_available_bytes: int

    @property
    def cpus(self):
        return min(len(self.affinity), self.cpu_quota or len(self.affinity))

    @property
    def budget(self):
        # Don't extrapolate beyond the four-slot benchmark. Leave at least
        # 512 MiB for the coordinator/OS and budget 1 GiB per build slot.
        memory_slots = (self.memory_available_bytes - 512 * MIB) // (1024 * MIB)
        return max(1, min(4, int(self.cpus), memory_slots))


def runner_limits():
    meminfo = dict(line.split(":", 1) for line in read(PROC / "meminfo").splitlines())
    total = int(meminfo["MemTotal"].split()[0]) * 1024
    available = int(meminfo["MemAvailable"].split()[0]) * 1024
    quotas, memory_caps = [], []
    for group in cgroups():
        quota = read(group / "cpu.max").split()
        if quota and quota[0] != "max":
            quotas.append(int(quota[0]) / int(quota[1]))
        for key in ("memory.max", "memory.high"):
            cap = read(group / key)
            if cap.isdecimal():
                memory_caps.append(int(cap))
                available = min(available, int(cap) - int(read(group / "memory.current") or 0))
    return Limits(os.cpu_count() or 1, tuple(sorted(os.sched_getaffinity(0))), min(quotas, default=None),
                  min(memory_caps, default=total), max(0, available))


def process_tree_usage(pids):
    """Sample sum of RSS (can double count shared pages), and compiler frontends."""
    rss, compilers = 0, 0
    pending, seen = list(pids), set()
    while pending:
        pid = pending.pop()
        if pid in seen:
            continue
        seen.add(pid)
        path = PROC / str(pid)
        stat = read(path / "stat").rpartition(") ")[2].split()
        if len(stat) < 22:
            continue  # Exited during sampling.
        rss += int(stat[21]) * os.sysconf("SC_PAGE_SIZE")
        compilers += read(path / "comm") in {"gnat1", "cc1", "cc1plus"}
        for task in (path / "task").glob("[0-9]*"):
            pending.extend(map(int, read(task / "children").split()))
    return rss, compilers


def disk_usage(path):
    blocks = 0
    for parent, dirs, files in os.walk(path):
        for name in (*dirs, *files):
            try:
                blocks += (Path(parent) / name).lstat().st_blocks
            except FileNotFoundError:
                pass  # Cases remove their build trees as they finish.
    return blocks * 512


class Usage:
    def __init__(self, limits, scratch):
        self.limits = limits
        self.scratch = scratch
        self.before = resource.getrusage(resource.RUSAGE_CHILDREN)
        self.parent_before = resource.getrusage(resource.RUSAGE_SELF)
        self.rss = self.disk = self.compilers = 0

    def sample(self, pids):
        rss, compilers = process_tree_usage([os.getpid(), *pids])
        self.rss = max(self.rss, rss)
        self.compilers = max(self.compilers, compilers)
        self.disk = max(self.disk, disk_usage(self.scratch))

    def result(self, elapsed):
        child = resource.getrusage(resource.RUSAGE_CHILDREN)
        parent = resource.getrusage(resource.RUSAGE_SELF)
        user = child.ru_utime - self.before.ru_utime + parent.ru_utime - self.parent_before.ru_utime
        system = child.ru_stime - self.before.ru_stime + parent.ru_stime - self.parent_before.ru_stime
        return {**asdict(self.limits), "wall_seconds": round(elapsed, 3),
                "cpu_user_seconds": round(user, 3), "cpu_system_seconds": round(system, 3),
                "cpu_capacity_percent": round(100 * (user + system) / max(0.001, elapsed) / self.limits.cpus, 1),
                "peak_sampled_tree_rss_bytes": self.rss, "peak_sampled_temp_bytes": self.disk,
                "peak_sampled_compiler_frontends": self.compilers}