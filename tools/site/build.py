# SPDX-License-Identifier: Apache-2.0
"""Build the Pages tree from a clean export of HEAD (Python standard library)."""

from html import escape
import json
import os
from pathlib import Path
import re
from string import Template
import subprocess
import sys
from tempfile import TemporaryDirectory

from qualify import (CATEGORIES, COUNTS, GNATDOC, PREFIX, REPO, ROOT, Page,
                     api_packages, excerpt_range, inventory, provenance, qualify, source_metadata)


def export_revision(destination, revision):
    with subprocess.Popen(["git", "-C", ROOT, "archive", revision], stdout=subprocess.PIPE) as archive:
        with archive.stdout:
            subprocess.run(["tar", "-x", "-C", destination], stdin=archive.stdout, check=True)
        if archive.wait():
            raise ValueError("git archive failed")


def write(path, text):
    path.write_text(text, encoding="utf-8")


def shell_page(title, content, info, current, up="", *, page_class=""):
    routes = (("Home", ""), ("Examples", "examples/"), ("API reference", "api/"),
              ("Binding coverage", "coverage/"))
    nav = "".join(f'<li><a href="{up + route or "./"}"'
                  f'{" aria-current=\"page\"" if current == label else ""}>{label}</a></li>'
                  for label, route in routes)
    revision = info["revision"]
    version = escape(info["version"])
    return f'''<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="source-revision" content="{revision}">
  <meta name="project-version" content="{version}">
  <title>{escape(title)} · opencl_ada</title>
  <link rel="stylesheet" href="{up}assets/site.css">
</head>
<body>
<a class="skip" href="#main">Skip to content</a>
<header class="site-header">
  <div class="wrap">
    <a class="brand" href="{up or './'}">opencl_ada</a>
    <nav aria-label="Site"><ul class="link-list">{nav}</ul></nav>
  </div>
</header>
<main id="main" class="wrap {page_class}" tabindex="-1">
{content.rstrip()}
</main>
<footer class="site-footer">
  <div class="wrap">
    <span>{version} · <a href="{REPO}/blob/{revision}/LICENSE">Apache-2.0</a></span>
    <span class="revision">Source revision <a id="source-revision" href="{REPO}/commit/{revision}">{revision}</a></span>
  </div>
</footer>
</body>
</html>
'''


def source_url(info, path):
    return f'{REPO}/blob/{info["revision"]}/{path}'


def render_examples(source, info):
    examples = json.loads((source / "docs/site/examples.json").read_text(encoding="utf-8"))
    links, sections = [], []
    for example in examples:
        key = example["id"]
        title = escape(example["title"])
        links.append(f'<li><a href="#{key}">{title}</a></li>')
        (ada,) = (source / "examples" / key / "src").glob("*.adb")
        command = f"(cd examples/{key} && OCL_ICD_VENDORS=/etc/OpenCL/vendors/pocl.icd alr run)"
        reference = source_url(info, ada.relative_to(source))
        excerpt = ""
        if "excerpt" in example:
            lines = ada.read_text(encoding="utf-8").splitlines()
            # Validated markers: a missing or reversed pair fails the build with a diagnostic.
            _, start, end = excerpt_range(source, example)
            excerpt = ('<details><summary>Read the Ada excerpt</summary>'
                       f'<pre tabindex="0"><code>{escape(chr(10).join(lines[start:end]))}</code></pre></details>')
            reference += f"#L{start + 1}-L{end}"
        milestone = example["milestone"]
        # Numbered milestones are opencl-NNN; named ones (e.g. "compat-002") are explicit.
        record = source_url(info, f'docs/qualification/opencl-{milestone:03}.md' if isinstance(milestone, int)
                            else f'docs/qualification/opencl-{milestone}.md')
        contract = (source_url(info, "docs/architecture.md") + "#" + example["contract"]
                    if example["contract"] else source_url(info, "docs/abi.md"))
        sections.append(f'''<section class="example" aria-labelledby="{key}">
  <h2 id="{key}">{title}</h2>
  <p>{escape(example['description'])}</p>
  <pre tabindex="0"><code>{escape(command)}</code></pre>
  <p class="note">{escape(example['note'])}</p>
  {excerpt}
  <p><a href="{reference}">Ada source</a> · <a href="{contract}">Contract</a> · <a href="{record}">Qualification record</a></p>
</section>''')
    template = Template((source / "docs/site/examples.html.in").read_text(encoding="utf-8"))
    return template.substitute(example_links="\n    ".join(links), examples="\n\n".join(sections),
                               architecture=source_url(info, "docs/architecture.md"))


def render_coverage(report, info):
    def table(name, rows):
        cols = "".join(f'<th scope="col">{label.title()}</th>' for label in ("Category", *COUNTS))
        body = "\n".join(f'<tr><th scope="row">{kind.title()}</th>' +
                         "".join(f"<td>{rows[kind][state]}</td>" for state in COUNTS) + "</tr>"
                         for kind in CATEGORIES)
        return f'''<div class="scroll-table" tabindex="0" role="region" aria-label="{name}">
<table><caption>{name}</caption><thead><tr>{cols}</tr></thead><tbody>
{body}
</tbody></table></div>'''

    versions = [row["version"] for row in report["core_versions"]]
    in_page = "".join(f'<li><a href="#v{v.replace(".", "-")}">{v}</a></li>' for v in versions)
    core = "\n".join(f'<h3 id="v{v.replace(".", "-")}">OpenCL {v}</h3>{table(f"OpenCL {v} declarations", row)}'
                     for v, row in zip(versions, report["core_versions"]))
    helpers = "\n".join(f'<li><code>{escape(row["ada"])}</code> — {escape(row["kind"])}</li>'
                        for row in report["synthesized"])
    commands = "\n".join(f'<li><code>{escape(name)}</code> → <code>{escape(row["ada"])}</code></li>'
                         for name, row in report["symbols"]["commands"].items()
                         if row["status"] == "generated")
    return f'''<h1>Binding coverage</h1>
<p class="lede">What the generator emits, what it defers, and what it cannot map.</p>
<p>This is a declaration inventory, not complete support for any OpenCL version, a conformance claim, or a device capability list. Native qualification covers Linux x86-64 and native Linux AArch64 using PoCL CPU devices.</p>
<dl class="contracts">
  <dt>Generated</dt><dd>A declaration is emitted in <code>OpenCL.Raw</code>.</dd>
  <dt>Deferred</dt><dd>Not emitted in the current selection. Some definitions are dependencies or need further Ada type selection.</dd>
  <dt>Unsupported</dt><dd>The generator's current mapping does not handle this declaration; the registry inventory records the reason.</dd>
</dl>
<nav class="on-page" aria-label="Coverage sections"><ul class="link-list">
  <li><a href="#totals">All definitions</a></li>{in_page}
  <li><a href="#helpers">Synthesized</a></li><li><a href="#commands">Commands</a></li>
</ul></nav>
<section id="totals"><h2>All registry definitions</h2>
{table('Registry-wide inventory', report['totals'])}
<p>Extensions inventoried: {len(report['extensions'])}. Registry type totals include external includes and C base types.</p></section>
<section id="core"><h2>Core inventory by version</h2>
<p>Each feature counts its own <code>require</code> blocks, not cumulative availability. Do not sum these tables to derive registry totals.</p>
{core}</section>
<section id="helpers"><h2>Synthesized declarations</h2>
<p><strong id="synthesized-count">{len(report['synthesized'])}</strong> Ada helpers, separate from registry definitions.</p>
<details class="inventory"><summary>List synthesized declarations</summary><ul>{helpers}</ul></details></section>
<section id="commands"><h2>Generated commands</h2>
<details class="inventory"><summary>List generated commands</summary><ul>{commands}</ul></details>
<p><a href="coverage.json">Machine-readable inventory</a> includes membership, removals, aliases and omission reasons. See the <a href="{source_url(info, 'generated/coverage.md')}">committed coverage report</a> and the <a href="../api/">API reference</a>.</p></section>'''


def render_api(raw, directory, source, info):
    pages = {}
    for path in sorted(raw.iterdir()):
        if not re.fullmatch(r"[0-9a-f]{64}\.html", path.name):
            continue
        text = path.read_text(encoding="utf-8")
        # GNATdoc 26 emits public entities after this fixed preamble. Keep
        # every generated declaration, entity anchor and comment intact.
        _, marker, content = text.partition('<body class=content>')
        name = Page(text).heading
        if not marker or not name or name in pages:
            raise ValueError(f"unexpected GNATdoc package page: {path.name}")
        pages[name] = (path.name, content)
    expected = api_packages(source)
    if set(pages) != expected:
        raise ValueError(f"GNATdoc package mismatch: missing {expected - pages.keys()}; unexpected {pages.keys() - expected}")
    index = Page((raw / "index.html").read_text(encoding="utf-8"))
    if {url for url in index.links if url.endswith(".html")} != {p[0] for p in pages.values()}:
        raise ValueError("GNATdoc index does not list the exact public package pages")

    directory.mkdir()
    architecture = source_url(info, "docs/architecture.md")
    for name, (filename, content) in pages.items():
        breadcrumbs = f'<p class="breadcrumbs"><a href="./">All packages</a> · <a href="{architecture}">Architecture and contracts</a></p>'
        write(directory / filename, shell_page(name, breadcrumbs + content, info, "", "../", page_class="api-unit"))
    groups = (
        ("Base and Raw", lambda name: name in ("OpenCL", "OpenCL.Raw")),
        ("Typed results and discovery", lambda name: name.startswith(("OpenCL.Results", "OpenCL.Discovery"))),
        ("Devices and sub-devices", lambda name: name.startswith("OpenCL.Devices")),
        ("Owners and synchronous execution", lambda name: name in {
            "OpenCL.Contexts", "OpenCL.Command_Queues", "OpenCL.Buffers", "OpenCL.Buffers.Mapping", "OpenCL.Images",
            "OpenCL.Images.Mapping", "OpenCL.Images.Operations",
            "OpenCL.Samplers", "OpenCL.Programs", "OpenCL.Programs.Binaries",
            "OpenCL.Programs.Compilation",
            "OpenCL.Kernels", "OpenCL.Kernels.Argument_Info", "OpenCL.Execution"}),
        ("Events, asynchronous execution and transfers", lambda name: name.startswith("OpenCL.Events")),
    )
    lists = []
    grouped = set()
    for title, match in groups:
        names = sorted(name for name in pages if match(name))
        grouped.update(names)
        links = "".join(f'<li><a href="{pages[name][0]}"><code>{name}</code></a></li>' for name in names)
        lists.append(f'<article class="card"><h2>{title}</h2><ul>{links}</ul></article>')
    if grouped != expected:
        raise ValueError(f"uncategorized API packages: {expected - grouped}")
    content = f'''<h1>API reference</h1>
<p class="lede">Public Ada packages generated with GNATdoc {GNATDOC}. Use the managed Ada API unless you need the thin <code>OpenCL.Raw</code> C ABI.</p>
<p>Kernel argument binding lives in <code>OpenCL.Kernels</code>. For ownership, synchronization and native status conventions, read the <a href="{architecture}">architecture guide</a> or start with the <a href="../examples/">working examples</a>.</p>
<div class="grid api-index">{''.join(lists)}</div>'''
    write(directory / "index.html", shell_page("API reference", content, info, "API reference", "../"))
    return pages["OpenCL.Raw"][0]


def build(output):
    info = source_metadata()
    changed = subprocess.check_output(["git", "-C", ROOT, "status", "--porcelain", "--untracked-files=no"], text=True)
    if changed:
        raise ValueError(f"commit tracked changes before building: the site represents exactly HEAD\n{changed.rstrip()}")
    if os.environ.get("GITHUB_ACTIONS") == "true" and info["revision"] != os.environ["GITHUB_SHA"]:
        raise ValueError("checked-out HEAD does not match GitHub's event revision")
    if output.exists():
        raise ValueError(f"output already exists; use a new directory: {output}")
    with TemporaryDirectory(prefix="opencl-doc-source-") as tmp:
        source = Path(tmp)
        export_revision(source, info["revision"])
        def run(*args):
            subprocess.run(args, cwd=source, check=True)

        run(sys.executable, "tools/generate_bindings.py", "--verify-inputs")
        run(sys.executable, "tools/generate_bindings.py", "--check")
        run("alr", "-n", "build")
        run("sh", "tools/tests/qualify_gnatdoc.sh", "gnatdoc-output")
        report = inventory(source)
        output.mkdir()
        raw_api = render_api(source / "gnatdoc-output", output / "api", source, info)
        template = Template((source / "docs/site/home.html.in").read_text(encoding="utf-8"))
        home = template.substitute(version=escape(info["version"]), license=source_url(info, "LICENSE"),
                                   raw_api=f"api/{raw_api}", architecture=source_url(info, "docs/architecture.md"),
                                   abi=source_url(info, "docs/abi.md"), roadmap=source_url(info, "docs/roadmap.md"),
                                   qualification=source_url(info, "docs/qualification/opencl-021.md"),
                                   repo=REPO, issues=REPO + "/issues")
        write(output / "index.html", shell_page("Documentation", home, info, "Home"))
        (output / "examples").mkdir()
        write(output / "examples/index.html", shell_page("Working examples", render_examples(source, info), info, "Examples", "../"))
        (output / "coverage").mkdir()
        write(output / "coverage/index.html", shell_page("Binding coverage", render_coverage(report, info), info, "Binding coverage", "../"))
        (output / "coverage/coverage.json").write_bytes((source / "generated/coverage.json").read_bytes())
        (output / "assets").mkdir()
        (output / "assets/site.css").write_bytes((source / "docs/site/site.css").read_bytes())
        write(output / "provenance.json", json.dumps(provenance(source, info), indent=2, sort_keys=True) + "\n")
        (output / ".nojekyll").touch()
        qualify(output, source, info, forbidden=(source,))
    print(f"PASS: {info['revision']} built for {PREFIX}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: python3 tools/site/build.py NEW_OUTPUT_DIRECTORY")
    try:
        build(Path(sys.argv[1]).resolve())
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        sys.exit(f"site build: {error}")