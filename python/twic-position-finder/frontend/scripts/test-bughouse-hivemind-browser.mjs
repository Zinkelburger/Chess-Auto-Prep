// Drives Hivemind 3 on the built /bughouse page in headless Chrome:
// npm run build && node scripts/test-bughouse-hivemind-browser.mjs.
// A visitor who leaves the engine alone must request no Hivemind file; one
// who picks Hivemind 3 in the gear downloads it once (the size the gear
// names), gets legal lines with percentages on one board and on two, and
// finds it remembered and cached on the next visit. A download that fails
// says so and leaves HypeBeast running. Screenshots, and the speed measured,
// land in build/bughouse-web/ at the repository root.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import puppeteer from 'puppeteer-core';
import { serveDist } from './static-server.mjs';

const frontend = fileURLToPath(new URL('..', import.meta.url));
const output = path.resolve(frontend, '../../../build/bughouse-web');
await fs.mkdir(output, { recursive: true });
const { origin, close } = await serveDist(frontend);
// Chrome's singleton socket path must stay short; the job runner's TMPDIR is too long.
const chromeTmp = await fs.mkdtemp(path.join(os.homedir(), '.cache', 'bht-'));
const browser = await puppeteer.launch({
  executablePath: process.env.CHROME_BIN || '/usr/bin/google-chrome', headless: true,
  args: ['--disable-dev-shm-usage'],
  env: { ...process.env, TMPDIR: chromeTmp },
});

const manifest = JSON.parse(await fs.readFile(path.join(frontend, 'dist/bughouse-engine/model.json'), 'utf8'));
const downloadBytes = [...manifest.chunks, manifest.runtime, manifest.engine].reduce((sum, f) => sum + f.bytes, 0);
const megabytes = Math.round(downloadBytes / 1e6);
/** Requests for Hivemind's files: its directory (ONNX Runtime included) and its workers. */
const hivemindFile = (url) => /\/bughouse-engine\/|hivemind/i.test(new URL(url).pathname);
const heavy = (url) => /\.(wasm|bin)$/.test(new URL(url).pathname) && hivemindFile(url);
const text = (page, selector) => page.$eval(selector, (el) => el.textContent);
const shot = (page, name) => page.screenshot({ path: path.join(output, name) });
const SEARCH_SECONDS = 4;
const settings = (engine) => JSON.stringify({ engine, searchSeconds: SEARCH_SECONDS, valuesSeconds: 1 });
/** A search has ended: the bar is full and the first line has a move. */
const searched = (page, score) => page.waitForFunction((source) => {
  const bar = document.querySelector('#ch-bar').style.width;
  return new RegExp(source).test(document.querySelector('#ch-pearl').textContent) && bar === '100%' && !!document.querySelector('.ch-pv .ch-pv-move');
}, { timeout: 240_000 }, score.source);
const PERCENT = /^\d{1,3}%$/;
const PAWNS = /^[+\-−]?\d+\.\d$/;
/** The first moves of the engine lines, as the page played them (it shows only legal moves). */
const firstMoves = (page) => page.$$eval('.ch-pv', (rows) => rows.filter((r) => r.querySelector('.ch-pv-move')).map((r) => ({
  uci: r.dataset.uci, san: r.querySelector('.ch-pv-move').textContent, score: r.querySelector('strong').textContent, moves: r.querySelectorAll('.ch-pv-move').length,
})));
const START_MOVES = /^([a-h]2[a-h][34]|b1[ac]3|g1[fh]3)$/;
const speed = async (page) => Number(/· (\d+) n\/s/.exec(await text(page, '#ch-engine-info'))?.[1]);
const report = { downloadBytes, megabytes };

try {
  // ── A visitor who never touches the engine choice ──────────────────
  const page = await browser.newPage();
  page.setDefaultTimeout(30_000);
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
  let requests = [];
  page.on('request', (r) => requests.push(r.url()));
  await page.setViewport({ width: 1440, height: 900 });
  await page.goto(`${origin}/bughouse/`);
  await page.evaluate((saved) => { localStorage.clear(); localStorage.setItem('bughouse-analysis-v5', saved); }, JSON.stringify({ searchSeconds: SEARCH_SECONDS, valuesSeconds: 1 }));
  requests = [];
  await page.goto(`${origin}/bughouse/`);
  await searched(page, PAWNS);
  assert.equal(await text(page, '#ch-engine-name'), 'HypeBeast');
  assert.deepEqual(requests.filter(hivemindFile), [], 'a HypeBeast visitor requests no Hivemind file');
  await shot(page, 'hivemind-check-hypebeast-desktop.png');

  // ── The gear's one choice ───────────────────────────────────────────
  await page.click('#ch-gear');
  await page.waitForSelector('#ch-settings:not([hidden]) [data-engine="hivemind"]');
  assert.equal(await page.$eval('[data-engine="hypebeast"]', (b) => b.getAttribute('aria-checked')), 'true');
  const note = await text(page, '#ch-set-engine-note');
  assert.match(note, new RegExp(`downloads ${megabytes} MB, once`), `the gear names the download's real size: ${note}`);
  assert.deepEqual(requests.filter(hivemindFile), [], 'opening the gear requests no Hivemind file');
  await shot(page, 'hivemind-check-gear-hypebeast.png');

  // What the engine header says from the pick to the first line, and where the lines sit.
  await page.evaluate(() => {
    window.__said = [];
    const info = document.querySelector('#ch-engine-info');
    new MutationObserver(() => { const t = info.textContent; if (window.__said.at(-1) !== t) window.__said.push(t); }).observe(info, { childList: true, characterData: true, subtree: true });
  });
  const linesTop = await page.$eval('#ch-pvs', (el) => Math.round(el.getBoundingClientRect().top));
  const boardTop = await page.$eval('#ch-board', (el) => Math.round(el.getBoundingClientRect().top));
  const picked = Date.now();
  await page.click('[data-engine="hivemind"]');
  await page.waitForFunction(() => document.querySelector('#ch-engine-name').textContent === 'Hivemind 3');
  assert.equal(await page.$eval('[data-engine="hivemind"]', (b) => b.getAttribute('aria-checked')), 'true');
  assert.equal(await page.$eval('#ch-set-threads', (el) => el.closest('.ch-setting').hidden), true, 'Hivemind 3 has no Threads slider');
  assert.equal(await page.$eval('#ch-set-values', (el) => el.closest('.ch-setting').hidden), true, 'nor a Piece values slider');
  await shot(page, 'hivemind-check-gear-hivemind.png');
  await page.keyboard.press('Escape');
  await searched(page, PERCENT);
  report.firstUseSeconds = Math.round((Date.now() - picked) / 100) / 10 - SEARCH_SECONDS;
  const said = await page.evaluate(() => window.__said);
  assert.ok(said.some((t) => new RegExp(`^Downloading Hivemind 3 · \\d+ of ${megabytes} MB, once$`).test(t)), `the download shows its progress: ${said.join(' / ')}`);
  assert.ok(said.includes('Starting Hivemind 3…'));
  for (const file of [...manifest.chunks, manifest.runtime, manifest.engine].map((f) => f.file))
    assert.ok(requests.some((u) => u.endsWith('/bughouse-engine/' + file)), `${file} was downloaded`);
  const kept = await page.evaluate(async () => (await (await caches.open('hivemind3-v1')).keys()).map((r) => new URL(r.url).pathname));
  assert.equal(kept.length, manifest.chunks.length + 2, `the download is kept in the cache: ${kept}`);

  // ── One board ───────────────────────────────────────────────────────
  const one = await firstMoves(page);
  assert.ok(one.length >= 1 && one.every((l) => START_MOVES.test(l.uci)), `legal first moves at the start: ${JSON.stringify(one)}`);
  assert.ok(one.every((l) => PERCENT.test(l.score)), 'every line is scored as a percentage');
  assert.ok(new Set(one.map((l) => l.uci)).size === one.length, 'each line starts with its own move');
  const pearl = Number.parseInt(await text(page, '#ch-pearl'), 10);
  assert.ok(pearl > 35 && pearl < 75, `the start is near level: ${pearl}%`);
  assert.match(await text(page, '#ch-engine-info'), /^White to win · Depth \d+ · \d+ n\/s$/);
  assert.match(await page.$eval('#ch-engine-info', (el) => el.title), /chance to win/);
  assert.equal(await page.$eval('#bs-partner', (el) => el.hidden), true, 'no piece-value table under Hivemind 3');
  assert.equal(await page.$eval('#ch-pvs', (el) => Math.round(el.getBoundingClientRect().top)), linesTop, 'the lines did not move');
  assert.equal(await page.$eval('#ch-board', (el) => Math.round(el.getBoundingClientRect().top)), boardTop, 'nor the board');
  report.oneBoard = { nps: await speed(page), info: await text(page, '#ch-engine-info'), lines: one };
  await shot(page, 'hivemind-check-one-board-desktop.png');

  // A line's move is played from the engine panel, and the reply is searched.
  await page.click('.ch-pv .ch-pv-move');
  await page.waitForFunction(() => / b /.test(document.querySelector('#ch-fen').value));
  await searched(page, PERCENT);
  const reply = await firstMoves(page);
  assert.match(reply[0].uci, /^([a-h]7[a-h][65]|b8[ac]6|g8[fh]6)$/, `Black's reply is legal: ${JSON.stringify(reply)}`);
  await page.keyboard.press('ArrowLeft');
  await page.waitForFunction(() => / w /.test(document.querySelector('#ch-fen').value));

  // ── Two boards ──────────────────────────────────────────────────────
  await page.click('#ch-boards');
  await page.waitForSelector('#ch-partner:not([hidden])');
  await searched(page, PERCENT);
  const two = await firstMoves(page);
  assert.ok(two.length >= 1 && two.every((l) => START_MOVES.test(l.uci)), `legal first moves with two boards: ${JSON.stringify(two)}`);
  assert.match(await text(page, '#ch-engine-info'), /^White’s team · Depth \d+ · \d+ n\/s$/);
  report.twoBoards = { nps: await speed(page), info: await text(page, '#ch-engine-info'), lines: two };
  // The partner board has the other team to move: it is asked next, and answers with a percentage and a move.
  await page.waitForFunction(() => /^White’s team \d+% · best \S+$/.test(document.querySelector('#ch-partner-eval').textContent), { timeout: 240_000 });
  report.twoBoards.partner = await text(page, '#ch-partner-eval');
  assert.equal(await page.$eval('#bs-partner-notes', (el) => el.hidden), true, 'no HypeBeast notes under the partner board');
  await shot(page, 'hivemind-check-two-boards-desktop.png');
  await page.click('#ch-boards');
  await page.waitForSelector('#ch-partner', { hidden: true });

  // ── The next visit: remembered, and read from the cache ─────────────
  requests = [];
  await page.goto(`${origin}/bughouse/`);
  await searched(page, PERCENT);
  assert.equal(await text(page, '#ch-engine-name'), 'Hivemind 3');
  assert.deepEqual(requests.filter(heavy), [], 'the second visit downloads nothing large again');

  // ── Back to HypeBeast ───────────────────────────────────────────────
  await page.click('#ch-gear');
  await page.click('[data-engine="hypebeast"]');
  await page.keyboard.press('Escape');
  await page.waitForFunction(() => document.querySelector('#ch-engine-name').textContent === 'HypeBeast');
  await searched(page, PAWNS);
  assert.equal(await page.$eval('#bs-partner', (el) => el.hidden), false, 'HypeBeast’s piece values are back');
  assert.equal(JSON.parse(await page.evaluate(() => localStorage.getItem('bughouse-analysis-v5'))).engine, 'hypebeast');
  assert.deepEqual(errors, [], 'no page errors');
  await page.close();

  // ── A download that fails ───────────────────────────────────────────
  const broken = await browser.newPage();
  broken.setDefaultTimeout(30_000);
  await broken.setViewport({ width: 1440, height: 900 });
  await broken.setRequestInterception(true);
  broken.on('request', (r) => (r.url().endsWith('/bughouse-engine/model.json') ? r.abort() : r.continue()));
  await broken.goto(`${origin}/bughouse/`);
  await broken.evaluate((saved) => localStorage.setItem('bughouse-analysis-v5', saved), settings('hivemind'));
  await broken.goto(`${origin}/bughouse/`);
  await broken.waitForFunction(() => document.querySelector('#ch-engine-name').textContent === 'HypeBeast' && !document.querySelector('#ch-toast').hidden, { timeout: 60_000 });
  const toast = await text(broken, '#ch-toast');
  assert.equal(toast, 'Hivemind 3 is not running. The engine download failed. Check your connection and try again. HypeBeast is used instead.');
  await searched(broken, PAWNS);
  await broken.click('#ch-gear');
  assert.equal(await text(broken, '#ch-set-engine-note'), toast, 'the gear keeps the reason');
  assert.equal(await broken.$eval('[data-engine="hypebeast"]', (b) => b.getAttribute('aria-checked')), 'true');
  assert.equal(JSON.parse(await broken.evaluate(() => localStorage.getItem('bughouse-analysis-v5'))).engine, 'hypebeast', 'the next visit starts with HypeBeast');
  await shot(broken, 'hivemind-check-failed-download.png');
  await broken.close();

  // ── A phone: asked before the first download ────────────────────────
  const context = await browser.createBrowserContext();
  const phone = await context.newPage();
  phone.setDefaultTimeout(30_000);
  await phone.setViewport({ width: 390, height: 844, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
  await phone.goto(`${origin}/bughouse/`);
  await phone.evaluate((saved) => { localStorage.clear(); localStorage.setItem('bughouse-analysis-v5', saved); localStorage.setItem('hypebeast-engine-loaded', '1'); }, settings('hypebeast'));
  await phone.goto(`${origin}/bughouse/`);
  await searched(phone, PAWNS);
  await shot(phone, 'hivemind-check-hypebeast-phone.png');
  await phone.tap('#ch-gear');
  await phone.waitForSelector('#ch-settings:not([hidden]) [data-engine="hivemind"]');
  const small = await phone.$$eval('#ch-settings [data-engine]', (els) => els.map((e) => Math.round(e.getBoundingClientRect().height)).filter((h) => h < 44));
  assert.deepEqual(small, [], 'the engine choice is a 44px touch target');
  assert.ok(await phone.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'the gear does not widen the page');
  await shot(phone, 'hivemind-check-gear-phone.png');
  await phone.tap('[data-engine="hivemind"]');
  await phone.waitForFunction((mb) => document.querySelector('#ch-engine-info').textContent === `Runs in this browser · ${mb} MB, once` && !document.querySelector('#ch-engine-action').hidden, {}, megabytes);
  assert.equal(await text(phone, '#ch-engine-action'), 'Download');
  await phone.evaluate(() => document.querySelector('#ch-gear').click());
  await shot(phone, 'hivemind-check-ask-phone.png');
  await phone.tap('#ch-engine-action');
  await searched(phone, PERCENT);
  assert.ok((await firstMoves(phone)).every((l) => START_MOVES.test(l.uci)));
  assert.ok(await phone.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'Hivemind 3’s lines do not widen the page');
  await shot(phone, 'hivemind-check-one-board-phone.png');
  await phone.tap('#ch-boards');
  await searched(phone, PERCENT);
  await phone.waitForFunction(() => /%/.test(document.querySelector('#ch-partner-eval')?.textContent ?? ''), { timeout: 240_000 });
  await phone.screenshot({ path: path.join(output, 'hivemind-check-two-boards-phone.png'), fullPage: true });
  await context.close();

  await fs.writeFile(path.join(output, 'hivemind-check.json'), JSON.stringify(report, null, 1));
  console.log(JSON.stringify(report));
  console.log('Hivemind 3 browser check passed');
} finally {
  await browser.close();
  await close();
  await fs.rm(chromeTmp, { recursive: true, force: true });
}
