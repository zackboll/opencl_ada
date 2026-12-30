# SPDX-License-Identifier: Apache-2.0
"""Report parsed inventory separately from emitted declarations and runtime."""

from collections import Counter
from dataclasses import asdict
import json

from . import commands, policy, target
from .ada_types import resolve
from .c_types import type_references
from .constants import evaluate
from .model import Unsupported

STATUSES = ("generated", "deferred", "unsupported")


def status(kind, name, item, registry, emitted, dependencies):
    if name in emitted[kind]:
        return "generated", None
    try:
        if kind == "type":
            if name in dependencies:
                return "deferred", "used by an emitted mapping; no separate Ada declaration"
            resolve(registry, name)
        elif kind == "enum":
            evaluate(item, registry.constants)
            return "deferred", "integer expression recognized; Ada constant type not selected"
        else:
            commands.dependencies(registry, item)
    except Unsupported as exc:
        return "unsupported", str(exc)
    return "deferred", "outside the declaration selection"


def reports(registry, pins, emitted, dependencies):
    versions = sorted(registry.versions, key=lambda key: tuple(map(int, registry.versions[key].split("."))))
    report = {
        "schema_version": 3,
        "inputs": pins,
        "target": target.PROFILE,
        "scope": "declaration inventory only; not runtime or device-feature coverage",
        "extensions": registry.extensions,
        "external_type_requirements": [
            {"extension": ext, "name": name, "reason": "external header, not a registry type definition"}
            for ext, name in sorted(policy.EXTERNAL_TYPES)
        ],
        "symbols": {},
        "core_versions": [],
        "totals": {},
        "synthesized": [{"ada": f"OpenCL.Raw.{ada}", "kind": "null handle", "for": name}
                        for name, ada in sorted(policy.NULL_HANDLES.items())] +
                       [{"ada": f"OpenCL.Raw.{ada}", "kind": "callback type",
                         "for": [f"{cmd}.{param}" for (cmd, param), name in sorted(policy.CALLBACKS.items())
                                  if name == ada]} for ada in sorted(set(policy.CALLBACKS.values()))] +
                       [{"ada": f"OpenCL.Raw.{ada}", "kind": "property key", "for": name}
                        for name, (ada, _) in sorted(policy.PROPERTY_KEYS.items())] +
                       ([{"ada": f"OpenCL.Raw.{policy.SOURCE_POINTER}", "kind": "source pointer element",
                          "for": [".".join(pair) for pair in policy.SOURCE_PARAMETERS]}]
                        if any(cmd in emitted["command"] for cmd, _ in policy.SOURCE_PARAMETERS) else []) +
                       ([{"ada": f"OpenCL.Raw.{policy.BINARY_POINTER}", "kind": "binary pointer element",
                          "for": ".".join(policy.BINARY_PARAMETER)}]
                        if policy.BINARY_PARAMETER[0] in emitted["command"] else []),
    }
    version_rows = {key: {} for key in versions}
    for kind, section, table in (("command", "commands", registry.commands), ("type", "types", registry.types),
                                 ("enum", "constants", registry.constants)):
        rows = {}
        by_version = {key: Counter() for key in versions}
        for name, item in sorted(table.items()):
            availability = registry.memberships.get((kind, name), ())
            state, reason = status(kind, name, item, registry, emitted, dependencies)
            for version in {m.owner for m in availability if m.kind == "feature" and m.action == "require"}:
                by_version[version][state] += 1
            rows[name] = {
                "ada": f"OpenCL.Raw.{emitted[kind][name]}" if state == "generated" else None,
                "status": state,
                "reason": reason,
                "membership": [asdict(m) for m in availability],
            }
            if kind == "type":
                rows[name].update(kind=item.kind, dependencies=item.dependencies,
                                  constant_dependencies=item.constants)
            elif kind == "command":
                decls = (item.result, *(p.type for p in item.parameters))
                rows[name].update(alias_of=item.alias, abi_annotations=dict(item.annotations),
                                  marked_type_dependencies=sorted({d.base for d in decls if d and d.base}))
                if any(d and d.kind == "callback" for d in decls):
                    rows[name]["callback_type_dependencies"] = sorted({
                        t for d in decls if d and d.kind == "callback" for t in type_references(d) if t
                    })
            else:
                rows[name].update(group=item.group, form=item.form, expression=item.expression)
        report["symbols"][section] = rows
        report["totals"][section] = counts(Counter(value["status"] for value in rows.values()))
        for key, counter in by_version.items():
            version_rows[key][section] = counts(counter)
    report["core_versions"] = [{"feature": key, "version": registry.versions[key], **version_rows[key]}
                               for key in versions]
    return json.dumps(report, sort_keys=True, indent=2) + "\n", markdown(report)


def counts(counter):
    return {"registered": sum(counter.values()), **{state: counter[state] for state in STATUSES}}


def markdown(report):
    lines = ["# OpenCL declaration coverage", "", "Generated by `python3 tools/generate_bindings.py`.", "",
             "Counts are per feature’s `require` blocks, not cumulative. Extension membership,",
             "removals, conditions, aliases and omission reasons are in [coverage.json](coverage.json).",
             "The inventory does not establish runtime coverage or device feature support.", "",
             "| Core | Registered commands | Generated | Deferred | Unsupported | Types generated/registered |"
             " Constants generated/registered |", "| --- | ---: | ---: | ---: | ---: | ---: | ---: |"]
    for row in report["core_versions"]:
        commands_count = row["commands"]
        types, constants = row["types"], row["constants"]
        lines.append(f"| {row['version']} | {commands_count['registered']} | {commands_count['generated']} | "
                     f"{commands_count['deferred']} | {commands_count['unsupported']} | "
                     f"{types['generated']}/{types['registered']} | {constants['generated']}/{constants['registered']} |")
    lines += ["", "| All definitions | Registered | Generated | Deferred | Unsupported |",
              "| --- | ---: | ---: | ---: | ---: |"]
    for kind, row in report["totals"].items():
        lines.append(f"| {kind.title()} | {row['registered']} | {row['generated']} | "
                     f"{row['deferred']} | {row['unsupported']} |")
    lines += ["", f"Extensions inventoried: {len(report['extensions'])}.",
              "Registry type counts include external include and C base-type definitions.",
              "`void *` uses `System.Address`; there is no separate Ada declaration for `void`.",
              "Synthesized helpers (not registry constants): " +
              ", ".join(f"`{row['ada']}`" for row in report["synthesized"]) + ".", "",
              "## Generated commands", ""]
    for name, row in report["symbols"]["commands"].items():
        if row["ada"]:
            membership = ", ".join(m["owner"] for m in row["membership"] if m["action"] == "require")
            lines.append(f"- `{name}` → `{row['ada']}` ({membership})")
    return "\n".join(lines) + "\n"