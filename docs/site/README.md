# Documentation website

The site targets <https://zackboll.github.io/opencl_ada/>. It is plain HTML
and CSS: there is no frontend build system or runtime JavaScript. The examples
link to actual consumers, with selected excerpts extracted directly from the
source. The coverage page renders the committed machine-readable inventory.
The API reference retains GNATdoc's public declarations, entity anchors and
contract text. A responsive index replaces the stock frame-based navigation
and package pages share the site's navigation and stylesheet.

This is the currently deployed pipeline, not the target for future API work.
See the [documentation policy](policy.md) and the
[OPENCL-DOC-002 qualification record](../qualification/opencl-doc-002.md) for
the planned enhancer cutover and its released-tool blocker.

## Local build and qualification

Use Linux with Git, `tar`, Python 3.13.5 (the CI pin), Alire 2.1.1, GNAT
with Ada 2022 support, and GPRbuild. Run from the repository root with no
uncommitted changes to tracked files. Untracked files are not exported, so
tools can leave logs or caches in the working directory without affecting the
publication. The output directories must not exist.

```sh
doc_tools=$(mktemp -d)
alr -n install --prefix="$doc_tools" gnatdoc_bin=26.0.0
export GNATDOC="$doc_tools/bin/gnatdoc"

python3 tools/site/build.py _site
PYTHONHASHSEED=8675309 python3 tools/site/build.py _site-repeat
diff -r _site _site-repeat
python3 tools/site/qualify.py _site --negative-controls
```

Alire checks the GNATdoc archive against its index SHA-256; the build checks
the executable version. It exports the exact Git revision to a fresh temporary
directory, verifies pinned Khronos inputs and reproduces the committed Raw
and coverage artifacts before building the library and running the existing
GNATdoc gate. Generated HTML is not tracked. Each page shows the full revision
and crate version. `provenance.json` records the commit, tree, version, prefix,
GNATdoc version and coverage digest; the build does not include wall-clock time
or checkout paths. The two generated trees must match by file name and bytes,
including GNATdoc's entity IDs; no content differences are ignored. Filesystem
timestamps and browser screenshots are not deterministic build inputs or
published content. Cross-toolchain bit-for-bit equivalence is not claimed.

To preview manually:

```sh
preview=$(mktemp -d)
ln -s "$PWD/_site" "$preview/opencl_ada"
python3 -m http.server --bind 127.0.0.1 --directory "$preview" 8000
```

Visit <http://127.0.0.1:8000/opencl_ada/>. For the automated browser gate,
use Node.js 22.23.5 (the CI pin); the npm lockfile pins Playwright Core
and its package integrity, and Playwright selects a specific Chromium build:

```sh
npm ci --prefix tools/site --ignore-scripts
tools/site/node_modules/.bin/playwright-core install --with-deps --only-shell chromium
node tools/site/browser.mjs _site _site-evidence
```

Omit `--with-deps` if Chromium's system libraries are already installed. The
browser test serves **only** `/opencl_ada/`, checks desktop/light and mobile/dark
journeys with page JavaScript disabled, and saves screenshots outside the
publishable directory. Qualification checks local URLs, anchors and assets,
revision-pinned in-repository links, public packages and selected contract
phrases, coverage and the file allowlist. It does not depend on the availability
of external sites. Negative controls must fail with the expected diagnostics.

## Publication and evidence

Repository **Settings → Pages → Build and deployment → Source** must be
**GitHub Actions**. The `github-pages` environment is restricted to `main`.
The [Pages workflow](../../.github/workflows/pages.yml) builds the checkout
selected by GitHub (the synthetic integration commit on PRs), qualifies the
output, and retains screenshots, provenance and per-file hashes in the
`documentation-qualification` artifact. PRs do not upload deployable Pages
artifacts or run the deployment job. A main push or manual dispatch from
main uploads the exact checked directory as the run's `github-pages`
artifact. The deployment job consumes it without rebuilding; the run summary
records the artifact ID. Existing Ada and generator checks run independently
in the unchanged CI workflow.

After an authorized merge, verify the main-branch deploy job and check the
landing page, `/opencl_ada/api/`, representative API anchors, examples and
coverage over HTTPS. Compare the live footer and
`/opencl_ada/provenance.json` against the main commit and qualified artifact.
A successful PR build is not publication evidence.
