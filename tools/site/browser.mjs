// SPDX-License-Identifier: Apache-2.0
import assert from 'node:assert/strict';
import { readFile, mkdir } from 'node:fs/promises';
import { createServer } from 'node:http';
import { extname, join, resolve, sep } from 'node:path';
import { chromium } from 'playwright-core';

const [directory, screenshots] = process.argv.slice(2);
assert(directory && screenshots, 'usage: node tools/site/browser.mjs SITE_DIRECTORY SCREENSHOT_DIRECTORY');
const site = resolve(directory);
assert(!resolve(screenshots, '.').startsWith(site + sep) && resolve(screenshots) !== site,
  'screenshots must stay outside the Pages output');
const provenance = JSON.parse(await readFile(join(site, 'provenance.json'), 'utf8'));
const prefix = '/opencl_ada/';
assert.equal(provenance.url_prefix, prefix);
const types = { '.html': 'text/html; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json' };

// Serve no content at /: a repo-root link must not work by accident.
const server = createServer(async (req, res) => {
  try {
    const path = decodeURIComponent(new URL(req.url, 'http://localhost').pathname);
    if (!path.startsWith(prefix)) throw new Error('wrong prefix');
    const file = resolve(site, path.slice(prefix.length) + (path.endsWith('/') ? 'index.html' : ''));
    if (!file.startsWith(site + sep) || !types[extname(file)]) throw new Error('unknown path');
    const data = await readFile(file);
    res.writeHead(200, { 'Content-Type': types[extname(file)] }).end(data);
  } catch {
    res.writeHead(404).end('Not found');
  }
});
await new Promise((done) => server.listen(0, '127.0.0.1', done));
const origin = `http://127.0.0.1:${server.address().port}`;
let browser;

try {
  await mkdir(screenshots, { recursive: true });
  browser = await chromium.launch({ headless: true });
  console.log(`Chromium ${browser.version()}`);
  for (const [name, viewport, colorScheme] of [
    ['desktop', { width: 1440, height: 960 }, 'light'],
    ['mobile', { width: 390, height: 844 }, 'dark'],
  ]) {
    const context = await browser.newContext({ viewport, isMobile: name === 'mobile',
      hasTouch: name === 'mobile', colorScheme, javaScriptEnabled: false });
    const failures = [];
    const page = await context.newPage();
    page.on('response', (response) => {
      if (!response.url().startsWith(origin + prefix) || !response.ok()) failures.push(`${response.status()} ${response.url()}`);
    });
    page.on('requestfailed', (request) => failures.push(request.url()));
    await page.route('**/*', async (route) => {
      if (route.request().url().startsWith(origin + prefix)) await route.continue();
      else await route.abort();
    });
    const nav = page.getByRole('navigation', { name: 'Site', exact: true });
    const heading = async (title) => {
      await page.getByRole('heading', { level: 1, name: title, exact: true }).waitFor();
      assert.equal(await page.locator('#source-revision').textContent(), provenance.revision);
      assert.equal(await page.locator('meta[name="project-version"]').getAttribute('content'), provenance.version);
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth),
        `${name}: horizontal page overflow on ${page.url()}`);
    };
    const screenshot = (pageName) => page.screenshot({ path: join(screenshots, `${name}-${pageName}.png`) });

    await page.goto(origin + prefix);
    await heading('opencl_ada');
    assert.equal(await page.locator('body').evaluate((body) => getComputedStyle(body).backgroundColor),
      colorScheme === 'dark' ? 'rgb(17, 25, 36)' : 'rgb(246, 248, 251)');
    await screenshot('home');
    await page.getByRole('link', { name: 'Get started', exact: true }).click();
    assert(page.url().endsWith('/#getting-started'));
    await page.getByRole('link', { name: 'typed discovery example', exact: true }).click();
    await heading('Working examples');
    assert(page.url().endsWith('/examples/#typed_discovery'));
    const discovery = page.locator('section[aria-labelledby="typed_discovery"]');
    await discovery.getByText('Read the Ada excerpt').click();
    assert(await discovery.getByText('P.Enumerate', { exact: false }).isVisible());
    await page.getByRole('link', { name: 'Run a nonblocking transfer dependency graph', exact: true }).click();
    assert(page.url().endsWith('/examples/#async_transfers'));
    const transfer = page.locator('section[aria-labelledby="async_transfers"]');
    assert(await transfer.getByText('Poll alone never establishes host synchronization', { exact: false }).isVisible());
    await screenshot('examples');

    await nav.getByRole('link', { name: 'API reference', exact: true }).click();
    await heading('API reference');
    await screenshot('api');
    await page.getByRole('link', { name: 'OpenCL.Events.Transfers', exact: true }).click();
    await heading('OpenCL.Events.Transfers');
    await page.getByRole('link', { name: 'Synchronize', exact: true }).click();
    assert.match(new URL(page.url()).hash, /^#[a-f0-9]{64}$/);
    assert(await page.locator(':target').isVisible());
    await page.getByRole('link', { name: 'All packages', exact: true }).click();
    await heading('API reference');
    await page.getByRole('link', { name: 'OpenCL.Raw', exact: true }).click();
    await heading('OpenCL.Raw');
    await nav.getByRole('link', { name: 'Home', exact: true }).click();
    await heading('opencl_ada');

    await nav.getByRole('link', { name: 'Binding coverage', exact: true }).click();
    await heading('Binding coverage');
    await page.getByRole('link', { name: '1.2', exact: true }).click();
    assert(page.url().endsWith('/coverage/#v1-2'));
    assert(await page.getByRole('table', { name: 'OpenCL 1.2 declarations', exact: true }).isVisible());
    await screenshot('coverage');
    assert.deepEqual(failures, []);
    console.log(`PASS: ${name} ${viewport.width}×${viewport.height}, ${colorScheme}, JavaScript disabled, served under ${prefix}`);
    await context.close();
  }
} finally {
  await browser?.close();
  server.close();
}