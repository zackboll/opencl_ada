# SPDX-License-Identifier: Apache-2.0
"""Qualify publishable files, package contracts, links and source provenance."""

import argparse
from collections import Counter, defaultdict
import hashlib
from html.parser import HTMLParser
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory
from urllib.parse import unquote, urljoin, urlsplit

ROOT = Path(__file__).resolve().parents[2]
PREFIX = "/opencl_ada/"
REPO = "https://github.com/zackboll/opencl_ada"
GNATDOC = "26.0.0"
CATEGORIES = ("commands", "types", "constants")
COUNTS = ("registered", "generated", "deferred", "unsupported")
BASE_URL = "https://zackboll.github.io"
SITE_PAGES = {"index.html", "examples/index.html", "api/index.html", "coverage/index.html"}
CONTRACTS = {
    "OpenCL.Results": ("original signed OpenCL status code", "local failures never invent a code"),
    "OpenCL.Results.Sequences": ("Test for Success before accessing Value",),
    "OpenCL.Discovery.Borrowing": ("no ownership or lifetime extension", "authorizes releasing a borrowed handle"),
    "OpenCL.Devices.Partitioning": ("never releases an identity it did not acquire",
                                    "PENDING USER EVENTS RESTRICT RELEASE", "ONE RELEASE PASS",
                                    "leaves the behavior of releasing it undefined"),
    "OpenCL.Contexts": ("ownership of one OpenCL context reference", "best-effort release", "Does not retain or authorize release"),
    "OpenCL.Command_Queues": ("synchronize use of an owner", "no Ada cancellation or timeout guarantee"),
    "OpenCL.Buffers": ("synchronize overlapping access to host storage", "best-effort"),
    "OpenCL.Buffers.Mapping": ("is never treated as host", "never resubmitted",
                               "MAY BLOCK INDEFINITELY", "deliberately abandoned", "not claimed to"),
    "OpenCL.Images": ("optional device capability", "not implied by", "not proof", "best-effort",
                      "may have modified"),
    "OpenCL.Images.Mapping": ("Mapped_Inaccessible", "never resubmitted", "MAY BLOCK INDEFINITELY",
                              "deliberately abandoned", "out-of-order", "Max_Span_Bytes"),
    "OpenCL.Images.Operations": ("Completion_Unknown", "can block indefinitely", "No host staging", "out-of-order"),
    "OpenCL.Samplers": ("deprecated in 2.0", "CL_INVALID_OPERATION", "rejected locally", "best-effort",
                        "Inconsistent_Response"),
    "OpenCL.Programs": ("failed release leaves the owner open for retry", "May block for an implementation-dependent duration"),
    "OpenCL.Programs.Binaries": ("BINARIES ARE NOT PORTABLE", "Bytes are opaque", "released exactly once"),
    "OpenCL.Programs.Compilation": ("No Ada reference escapes", "holds the returned reference for diagnosis only",
                                    "neither adopted nor released",
                                    "Resolve user-event dependencies before any release"),
    "OpenCL.Kernels.Argument_Info": ("Observational only", "cl-kernel-arg-info", "CL_KERNEL_ARG_INFO_NOT_AVAILABLE"),
    "OpenCL.Kernels": ("release failure", "cleanup", "synchronize"),
    "OpenCL.Execution": ("Finish can wait indefinitely", "any original native query error"),
    "OpenCL.Events": ("indefinitely", "producer", "release failure"),
    "OpenCL.Events.Borrowing": ("no ownership or lifetime extension", "synchronizes release"),
    "OpenCL.Events.Execution": ("destination owns its reference", "same queue", "producer"),
    "OpenCL.Events.User_Events": ("PENDING USER EVENTS RESTRICT RELEASE", "FINALIZATION TRIES TO FAIL AN UNSIGNALED EVENT",
                                  "deliberately abandoned", "not a host synchronization point"),
    "OpenCL.Events.Transfers": ("exact native statuses", "A query is never a host synchronization point",
                                "MAY BLOCK INDEFINITELY", "retryable Cleanup_Debt", "not zero-copy"),
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


class Page(HTMLParser):
    def __init__(self, text):
        super().__init__()
        self.links = []
        self.assets = []
        self.ids = Counter()
        self.labels = defaultdict(list)
        self.meta = {}
        self.revisions = []
        self.headings = []
        self.tables = []
        self.parts = []
        self.styles = []
        self.script = False
        self.anchor = self.capture = None
        self.feed(text)
        self.close()
        self.heading = self.headings[0] if len(self.headings) == 1 else None
        self.text = " ".join(" ".join(self.parts).split())

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if "id" in attrs:
            self.ids[attrs["id"]] += 1
        if tag == "meta" and "name" in attrs:
            self.meta[attrs["name"]] = attrs.get("content")
        if tag == "a" and "href" in attrs:
            self.links.append(attrs["href"])
            self.anchor = (attrs["href"], attrs.get("id"), [])
        elif tag not in ("a", "area") and "href" in attrs:
            self.assets.append(attrs["href"])
            if tag == "link" and attrs.get("rel") == "stylesheet":
                self.styles.append(attrs["href"])
        self.assets.extend(attrs[key] for key in ("src", "poster", "data") if key in attrs)
        if tag in ("script", "iframe", "base") or "srcset" in attrs or any(key.startswith("on") for key in attrs):
            self.script = True
        if tag == "table":
            self.tables.append([])
        if tag == "tr":
            self.tables[-1].append([])
        if tag in ("th", "td", "h1"):
            self.capture = (tag, [])

    def handle_endtag(self, tag):
        if tag == "a" and self.anchor:
            target, ident, parts = self.anchor
            label = "".join(parts).strip()
            self.labels[label].append(target)
            if ident == "source-revision":
                self.revisions.append((label, target))
            self.anchor = None
        if self.capture and tag == self.capture[0]:
            value = "".join(self.capture[1]).strip()
            if tag == "h1":
                self.headings.append(value)
            else:
                self.tables[-1][-1].append(value)
            self.capture = None

    def handle_data(self, data):
        self.parts.append(data)
        if self.anchor:
            self.anchor[2].append(data)
        if self.capture:
            self.capture[1].append(data)


def git(*args):
    return subprocess.check_output(["git", "-C", ROOT, *args], text=True).strip()


def source_metadata():
    # Read the manifest from Git, not from a possibly edited worktree.
    revision = git("rev-parse", "HEAD")
    manifest = git("show", f"{revision}:alire.toml")
    version = re.search(r'^version = "([0-9A-Za-z.+-]+)"$', manifest, re.M)
    require(version, "could not read the Alire version from HEAD")
    return {"revision": revision, "tree": git("rev-parse", f"{revision}^{{tree}}"),
            "version": version[1]}


def provenance(source, info):
    return {**info, "url_prefix": PREFIX, "gnatdoc": GNATDOC,
            "coverage_sha256": hashlib.sha256((source / "generated/coverage.json").read_bytes()).hexdigest()}


def api_packages(source):
    packages = {match[1] for path in (source / "src").glob("*.ads")
                if (match := re.search(r"^package (OpenCL[\w.]*) is$", path.read_text(encoding="utf-8"), re.M))}
    return packages | {"OpenCL.Results.Scalars", "OpenCL.Results.Sequences"}


def inventory(source):
    report = json.loads((source / "generated/coverage.json").read_text(encoding="utf-8"))
    require(report["schema_version"] == 3, "unrecognized coverage schema")
    for category in CATEGORIES:
        symbols = report["symbols"][category]
        for owner, totals in [(None, report["totals"]),
                              *((row["feature"], row) for row in report["core_versions"])]:
            rows = [row for row in symbols.values() if owner is None or any(
                m["kind"] == "feature" and m["action"] == "require" and m["owner"] == owner
                for m in row["membership"])]
            counted = Counter(row["status"] for row in rows)
            require(counted.keys() <= set(COUNTS[1:]), "unrecognized declaration status")
            require(totals[category] == {"registered": len(rows), **{state: counted[state] for state in COUNTS[1:]}},
                    f"coverage inventory mismatch: {owner or 'totals'} {category}")
    return report


def excerpt_range(source, example):
    """Resolve an example's excerpt markers to (Ada path, 0-based start, exclusive end).

    Markers are exact source lines. The start marker must occur and the end
    marker must occur after it; the end marker line is excluded except for
    typed_discovery, whose excerpt closes with its final line.
    """
    key = example["id"]
    (ada,) = (source / "examples" / key / "src").glob("*.adb")
    where = f"excerpt for example {key!r} in {ada.relative_to(source).as_posix()}"
    markers = example["excerpt"]
    require(isinstance(markers, list) and len(markers) == 2 and all(isinstance(m, str) and m.strip() for m in markers),
            f"{where}: expected [start line, end line] as two non-blank exact source lines")
    start_marker, end_marker = markers
    lines = ada.read_text(encoding="utf-8").splitlines()
    starts = [n for n, line in enumerate(lines) if line == start_marker]
    ends = [n for n, line in enumerate(lines) if line == end_marker]
    require(starts, f"{where}: start marker {start_marker!r} is not an exact line of the source")
    require(ends, f"{where}: end marker {end_marker!r} is not an exact line of the source")
    start = starts[0]
    following = [n for n in ends if n > start]
    require(following, f"{where}: markers are reversed: end marker {end_marker!r} (line {ends[0] + 1}) "
            f"does not follow start marker {start_marker!r} (line {start + 1}); select an excerpt "
            "whose start line precedes its end line")
    end = following[0] + (1 if key == "typed_discovery" else 0)
    return ada, start, end


def resolve_ref(page, ref, *, asset=False):
    # Use the actual Pages base path, including directory-index URL semantics.
    relative = page.removesuffix("index.html") if page in SITE_PAGES else page
    target = urlsplit(urljoin(BASE_URL + PREFIX + relative, ref))
    if target.netloc != urlsplit(BASE_URL).netloc:
        require(not asset and ref.startswith("https://") and target.netloc, f"unexpected external resource: {page} -> {ref}")
        return None
    require(target.scheme == "https" and target.path.startswith(PREFIX), f"link escapes {PREFIX}: {page} -> {ref}")
    name = unquote(target.path.removeprefix(PREFIX))
    if not name or name.endswith("/"):
        name += "index.html"
    return name, unquote(target.fragment)


MACHINE_PATH = re.compile(r"(?i)(?:[a-z]:\\|file:/+|/(?:home|Users|tmp|var/tmp|runner|__w|workspace|workspaces|root|builds|mnt)/)")


def qualify(output, source, info, *, forbidden=()):
    require(output.is_dir(), "site directory missing")
    files = set()
    folders = {"api", "assets", "coverage", "examples"}
    for path in output.rglob("*"):
        name = path.relative_to(output).as_posix()
        require(not path.is_symlink(), f"no symlinks in Pages output: {name}")
        if path.is_dir():
            require(name in folders, f"unexpected publication directory: {name}")
        else:
            require(path.is_file(), f"unexpected publication path: {name}")
            files.add(name)
    units = {name for name in files if re.fullmatch(r"api/[a-f0-9]{64}\.html", name)}
    allowed = SITE_PAGES | units | {".nojekyll", "assets/site.css", "coverage/coverage.json", "provenance.json"}
    require(files == allowed, f"publication file mismatch: missing {allowed - files}; unexpected {files - allowed}")
    require((output / ".nojekyll").stat().st_size == 0, "invalid .nojekyll")
    require(json.loads((output / "provenance.json").read_bytes()) == provenance(source, info), "incorrect revision or provenance metadata")
    require((output / "coverage/coverage.json").read_bytes() == (source / "generated/coverage.json").read_bytes(),
            "published coverage differs from committed inventory")

    pages = {}
    for name in sorted(files):
        text = (output / name).read_text(encoding="utf-8")
        require(not MACHINE_PATH.search(text) and all(str(path) not in text for path in (*forbidden, ROOT, output)),
                f"build-machine path in {name}")
        if name.endswith(".html"):
            pages[name] = page = Page(text)
            require(page.heading and not page.script, f"unexpected markup in {name}")
            require(all(count == 1 for count in page.ids.values()), f"duplicate anchor in {name}")
            require(page.meta.get("source-revision") == info["revision"] and page.meta.get("project-version") == info["version"]
                    and page.revisions == [(info["revision"], f'{REPO}/commit/{info["revision"]}')]
                    and info["version"] in page.text, f"incorrect visible revision or version in {name}")
            require(len(page.styles) == 1 and resolve_ref(name, page.styles[0], asset=True) == ("assets/site.css", ""),
                    f"missing or wrong stylesheet in {name}")
        elif name.endswith(".css"):
            # The sole stylesheet is self-contained, with no indirect network assets.
            require(not re.search(r"(?i)\burl\s*\(|@import\b", text), f"external or unqualified CSS asset in {name}")

    expected = api_packages(source)
    require(Counter(pages[name].heading for name in units) == Counter(expected), "public API package inventory mismatch")
    api = pages["api/index.html"]
    for name in units:
        unit = pages[name]
        require([resolve_ref("api/index.html", link) for link in api.labels[unit.heading]] == [(name, "")],
                f"API index does not link to {unit.heading}")
        for phrase in CONTRACTS.get(unit.heading, ()):
            require(phrase.lower() in unit.text.lower(), f"missing contract in {unit.heading}: {phrase}")
    require(CONTRACTS.keys() <= expected, "expected documented contract package missing")

    for page, html in pages.items():
        for label, destination in (("Home", "index.html"), ("API reference", "api/index.html"),
                                   ("Examples", "examples/index.html"), ("Binding coverage", "coverage/index.html")):
            require((destination, "") in [resolve_ref(page, ref) for ref in html.labels[label]],
                    f"broken navigation from {page} to {destination}")
        for ref, asset in [(r, False) for r in html.links] + [(r, True) for r in html.assets]:
            require(ref, f"empty reference in {page}")
            target = resolve_ref(page, ref, asset=asset)
            if target:
                name, fragment = target
                require(name in files, f"broken internal link from {page}: {ref}")
                require(not fragment or (name in pages and fragment in pages[name].ids),
                        f"broken internal anchor from {page}: {ref}")
            elif ref.startswith(f"{REPO}/blob/"):
                qualified_source = f'{REPO}/blob/{info["revision"]}/'
                require(ref.startswith(qualified_source), f"unpinned source reference: {ref}")
                path, _, anchor = ref.removeprefix(qualified_source).partition("#")
                require((source / path).is_file(), f"source reference missing: {ref}")
                if path.endswith(".md") and anchor:
                    headings = re.findall(r"^#+ (.+)$", (source / path).read_text(encoding="utf-8"), re.M)
                    anchors = {re.sub(r"[^\w -]", "", h.lower()).replace(" ", "-") for h in headings}
                    require(anchor in anchors, f"source reference anchor missing: {ref}")

    examples = pages["examples/index.html"]
    consumer_names = {path.parent.name for path in (source / "examples").glob("*/alire.toml")}
    actual_sources = Counter(link.partition("#")[0] for link in examples.labels["Ada source"])
    expected_sources = Counter(f'{REPO}/blob/{info["revision"]}/{path.relative_to(source).as_posix()}'
                               for name in consumer_names for path in (source / "examples" / name / "src").glob("*.adb"))
    require(actual_sources == expected_sources and sum(expected_sources.values()) == len(consumer_names),
            "missing or duplicate example source links")
    for name in consumer_names:
        require(name in examples.ids and f"cd examples/{name} &&" in examples.text, f"missing example instructions: {name}")
    catalog = json.loads((source / "docs/site/examples.json").read_text(encoding="utf-8"))
    require(sorted(example["id"] for example in catalog) == sorted(consumer_names),
            "examples.json must list every example consumer exactly once")
    for example in catalog:
        if "excerpt" not in example:
            continue
        ada, start, end = excerpt_range(source, example)
        lines = ada.read_text(encoding="utf-8").splitlines()[start:end]
        pinned = f'{REPO}/blob/{info["revision"]}/{ada.relative_to(source).as_posix()}#L{start + 1}-L{end}'
        require(pinned in examples.labels["Ada source"],
                f"excerpt link for {example['id']} does not cite source lines {start + 1}-{end}")
        require(" ".join(" ".join(lines).split()) in examples.text,
                f"published excerpt for {example['id']} differs from source lines {start + 1}-{end}")
    report = inventory(source)
    coverage = pages["coverage/index.html"]
    expected_tables = [[["Category", *(state.title() for state in COUNTS)]] + [
        [category.title(), *(str(rows[category][state]) for state in COUNTS)] for category in CATEGORIES]
        for rows in [report["totals"], *report["core_versions"]]]
    require(coverage.tables == expected_tables and f'{len(report["synthesized"])} Ada helpers' in coverage.text,
            "coverage HTML inventory differs from committed report")
    require(coverage.ids["synthesized-count"] == 1 and all(
        f'v{row["version"].replace(".", "-")}' in coverage.ids for row in report["core_versions"]),
        "coverage version navigation missing")
    print(f"PASS: {len(pages)} HTML pages, {len(units)} public API pages, {len(consumer_names)} examples; links, coverage and revision qualified")


def controls(output, info):
    api_page = next(p for p in sorted((output / "api").glob("*.html")) if p.name != "index.html").name
    mutations = (
        ("missing API page", "public API package inventory mismatch", lambda path: (path / "api" / api_page).unlink()),
        ("broken navigation", "broken navigation from index.html", lambda path: replace(path / "index.html", 'href="api/">API reference', 'href="missing/">API reference')),
        ("incorrect revision", "incorrect visible revision or version", lambda path: replace(path / "index.html", info["revision"], "0" * 40)),
        ("broken anchor", "broken internal anchor", lambda path: replace(path / "index.html", 'href="#getting-started"', 'href="#missing"')),
        ("private artifact", "publication file mismatch", lambda path: (path / "api/opencl-queries.html").touch()),
        ("wrong coverage", "coverage HTML inventory differs", lambda path: replace(path / "coverage/index.html", ">" + str(inventory(ROOT)["totals"]["commands"]["generated"]) + "</td>", ">0</td>")),
        ("wrong excerpt line range", "excerpt link for image_objects does not cite source lines",
         lambda path: replace(path / "examples/index.html", f"opencl_image_objects.adb#L{image[1] + 1}-L{image[2]}",
                              f"opencl_image_objects.adb#L{image[1] + 2}-L{image[2]}")),
        ("altered excerpt text", "published excerpt for image_objects differs from source lines",
         lambda path: replace(path / "examples/index.html", "I.Create_2D (Image,", "I.Create_3D (Image,")),
    )
    image = excerpt_range(ROOT, next(e for e in json.loads((ROOT / "docs/site/examples.json").read_text(encoding="utf-8"))
                                     if e["id"] == "image_objects"))
    excerpt_controls(image)
    for label, diagnostic, mutate in mutations:
        with TemporaryDirectory(prefix="opencl-doc-control-") as temp:
            site = Path(temp) / "site"
            shutil.copytree(output, site)
            mutate(site)
            try:
                qualify(site, ROOT, info)
            except ValueError as error:
                require(diagnostic in str(error), f"{label} failed for the wrong reason: {error}")
                print(f"PASS: rejected {label}: {error}")
            else:
                raise ValueError(f"negative control was not rejected: {label}")


def excerpt_controls(image):
    """Reject missing and reversed excerpt markers before any page is rendered."""
    ada, start, end = image
    lines = ada.read_text(encoding="utf-8").splitlines()
    first, last = lines[start], lines[end]
    # The reversed pair is the exact OPENCL-017 defect: a start after the end.
    cases = (
        ("reversed excerpt markers", ["                  if not Support.Value then", "   end Run;"],
         "markers are reversed: end marker '   end Run;' (line"),
        ("reversed valid markers", [last, first], "markers are reversed"),
        ("missing start marker", ["      I.Create_3D (Image);", last], "start marker '      I.Create_3D (Image);' is not an exact line"),
        ("missing end marker", [first, "   end Missing;"], "end marker '   end Missing;' is not an exact line"),
        ("trimmed marker", [first.strip(), last], "is not an exact line of the source"),
        ("one marker", [first], "expected [start line, end line]"),
    )
    for label, markers, diagnostic in cases:
        with TemporaryDirectory(prefix="opencl-doc-excerpt-") as temp:
            source = Path(temp)
            (source / ada.relative_to(ROOT)).parent.mkdir(parents=True)
            shutil.copy2(ada, source / ada.relative_to(ROOT))
            try:
                excerpt_range(source, {"id": "image_objects", "excerpt": markers})
            except ValueError as error:
                require(diagnostic in str(error) and "image_objects" in str(error),
                        f"{label} failed for the wrong reason: {error}")
                print(f"PASS: rejected {label}: {error}")
            else:
                raise ValueError(f"negative control was not rejected: {label}")


def replace(path, old, new):
    text = path.read_text(encoding="utf-8")
    require(old in text, f"control fixture not found: {old}")
    path.write_text(text.replace(old, new), encoding="utf-8")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("directory", type=Path)
    cli.add_argument("--negative-controls", action="store_true")
    args = cli.parse_args()
    try:
        info = source_metadata()
        output = args.directory.resolve()
        qualify(output, ROOT, info)
        if args.negative_controls:
            controls(output, info)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        cli.exit(1, f"site qualification: {error}\n")