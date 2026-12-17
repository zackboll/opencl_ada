# SPDX-License-Identifier: Apache-2.0
"""Verify the exact allowlisted upstream files before using them."""

import hashlib
import json
import re

from .model import RegistryError

INPUTS = {
    "registry": ("OpenCL-Docs", {"xml/cl.xml"}),
    "headers": ("OpenCL-Headers", {"CL/cl.h", "CL/cl_ext.h", "CL/cl_platform.h", "CL/cl_version.h"}),
}


def verify(directory):
    try:
        manifest_path = directory / "manifest.json"
        if directory.is_symlink() or manifest_path.is_symlink():
            raise RegistryError("the Khronos input directory and manifest must not be symlinks")
        manifest = json.loads(manifest_path.read_bytes(), object_pairs_hook=unique_keys)
    except (OSError, ValueError) as exc:
        raise RegistryError(f"cannot read Khronos manifest: {exc}") from exc
    if not isinstance(manifest, dict) or set(manifest) != set(INPUTS):
        raise RegistryError("Khronos manifest must pin registry and headers")
    expected = {"manifest.json"}
    content = {}
    for key, (repo, paths) in INPUTS.items():
        entry = manifest[key]
        if (not isinstance(entry, dict) or set(entry) != {"repository", "release", "commit", "files"}
                or entry["repository"] != f"https://github.com/KhronosGroup/{repo}"
                or not matches(r"v[0-9]+(?:\.[0-9]+)+", entry["release"])
                or not matches(r"[0-9a-f]{40}", entry["commit"])
                or not isinstance(entry["files"], dict) or set(entry["files"]) != paths):
            raise RegistryError(f"invalid Khronos manifest entry: {key}")
        for filename, checksum in sorted(entry["files"].items()):
            relative = f"{key}/{filename}"
            expected.add(relative)
            path = directory / relative
            try:
                if path.is_symlink() or any(parent.is_symlink() for parent in path.parents
                                            if parent.is_relative_to(directory)):
                    raise RegistryError(f"unexpected symlink in upstream input: {relative}")
                data = path.read_bytes()
            except OSError as exc:
                raise RegistryError(f"cannot read upstream input {relative}; restore the pinned file") from exc
            actual = hashlib.sha256(data).hexdigest()
            if actual != checksum:
                raise RegistryError(f"SHA-256 mismatch for {relative}: expected {checksum}, got {actual}; "
                                    "restore the pinned file or follow the upstream update procedure")
            content[relative] = data
    extra = sorted(p.relative_to(directory).as_posix() for p in directory.rglob("*")
                   if p.is_symlink() or (not p.is_dir() and p.relative_to(directory).as_posix() not in expected))
    if extra:
        raise RegistryError(f"unexpected Khronos inputs: {', '.join(extra)}; remove or review them")
    return manifest, content["registry/xml/cl.xml"]


def matches(pattern, value):
    return isinstance(value, str) and re.fullmatch(pattern, value) is not None


def unique_keys(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise RegistryError(f"duplicate manifest key: {key}")
        result[key] = value
    return result