// Follows Hivemind 3's first download on the built /bughouse page in headless
// Chrome: npm run build && node scripts/test-bughouse-hivemind-browser.mjs.
// The engine downloads once, with its progress in the header, gives legal
// lines scored in pawns on one board and on two, and is read from the cache on
// the next visit; what the page's earlier engine left in the cache is gone.
// test-bughouse-browser.mjs covers the page itself, a failed download and a
// phone. Screenshots, and the speed measured, land in build/bughouse-web/ at
// the repository root.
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
const heavy = (url) => /\/bughouse-engine\/.*\.(wasm|bin)$/.test(new URL(url).pathname);
const text = (page, selector) => page.$eval(selector, (el) => el.textContent);
const shot = (page, name) => page.screenshot({ path: path.join(output, name) });
const SEARCH_SECONDS = 4;
const PAWNS = /^[+-]?\d+\.\d$/;
/** A search has ended: the bar is full and the first line has a move. */
const searched = (page) => page.waitForFunction((source) => {
  const bar = document.querySelector('#ch-bar').style.width;
  return new RegExp(source).test(document.querySelector('#ch-pearl').textContent) && bar === '100%' && !!document.querySelector('.ch-pv .ch-pv-move');
}, { timeout: 240_000 }, PAWNS.source);
/** The first moves of the engine lines, as the page played them (it shows only legal moves). */
const firstMoves = (page) => page.$$eval('.ch-pv', (rows) => rows.filter((r) => r.querySelector('.ch-pv-move')).map((r) => ({
  uci: r.dataset.uci, san: r.querySelector('.ch-pv-move').textContent, score: r.querySelector('strong').textContent, moves: r.querySelectorAll('.ch-pv-move').length,
})));
const START_MOVES = /^([a-h]2[a-h][34]|b1[ac]3|g1[fh]3)$/;
const speed = async (page) => Number(/· (\d+) n\/s/.exec(await text(page, '#ch-engine-info'))?.[1]);
const report = { downloadBytes, megabytes };

try {
  // ── The first visit ─────────────────────────────────────────────────
  const page = await browser.newPage();
  page.setDefaultTimeout(30_000);
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
  let requests = [];
  page.on('request', (r) => requests.push(r.url()));
  await page.setViewport({ width: 1440, height: 900 });
  // A returning visitor: an older page's settings, and its engine's net in the cache.
  await page.goto(`${origin}/charles-clock/`);
  await page.evaluate(async (saved) => {
    localStorage.clear();
    localStorage.setItem('bughouse-analysis-v5', saved);
    await (await caches.open('hypebeast-nnue-v1')).put('/old-net', new Response('net'));
  }, JSON.stringify({ engine: 'hypebeast', threads: 4, valuesSeconds: 1, searchSeconds: SEARCH_SECONDS }));
  // What the engine header says from the page's start to the first line.
  await page.evaluateOnNewDocument(() => {
    window.__said = [];
    document.addEventListener('DOMContentLoaded', () => {
      const info = document.querySelector('#ch-engine-info');
      new MutationObserver(() => { const t = info.textContent; if (window.__said.at(-1) !== t) window.__said.push(t); }).observe(info, { childList: true, characterData: true, subtree: true });
    });
  });
  requests = [];
  const opened = Date.now();
  await page.goto(`${origin}/bughouse/`);
  assert.equal(await text(page, '#ch-engine-name'), 'Hivemind 3');
  const linesTop = await page.$eval('#ch-pvs', (el) => Math.round(el.getBoundingClientRect().top));
  const boardTop = await page.$eval('#ch-board', (el) => Math.round(el.getBoundingClientRect().top));
  await searched(page);
  report.firstUseSeconds = Math.round((Date.now() - opened) / 100) / 10 - SEARCH_SECONDS;
  const said = await page.evaluate(() => window.__said);
  assert.ok(said.some((t) => new RegExp(`^Downloading Hivemind 3 · \\d+ of ${megabytes} MB, once$`).test(t)), `the download shows its progress: ${said.join(' / ')}`);
  assert.ok(said.includes('Starting Hivemind 3…'));
  for (const file of [...manifest.chunks, manifest.runtime, manifest.engine].map((f) => f.file))
    assert.ok(requests.some((u) => u.endsWith('/bughouse-engine/' + file)), `${file} was downloaded`);
  const kept = await page.evaluate(async () => (await (await caches.open('hivemind3-v1')).keys()).map((r) => new URL(r.url).pathname));
  assert.equal(kept.length, manifest.chunks.length + 2, `the download is kept in the cache: ${kept}`);
  assert.equal(await page.evaluate(() => caches.has('hypebeast-nnue-v1')), false, 'the earlier engine’s net is removed');
  assert.deepEqual(requests.filter((u) => /hypebeast/i.test(u)), [], 'nothing of the earlier engine is requested');

  // ── One board ───────────────────────────────────────────────────────
  const one = await firstMoves(page);
  assert.ok(one.length >= 1 && one.every((l) => START_MOVES.test(l.uci)), `legal first moves at the start: ${JSON.stringify(one)}`);
  assert.ok(one.every((l) => PAWNS.test(l.score)), 'every line is scored in pawns');
  assert.ok(new Set(one.map((l) => l.uci)).size === one.length, 'each line starts with its own move');
  const pearl = Number(await text(page, '#ch-pearl'));
  assert.ok(Math.abs(pearl) < 2, `the start is near level: ${pearl}`);
  assert.match(await text(page, '#ch-engine-info'), /^Depth \d+ · \d+ n\/s$/);
  assert.match(await page.$eval('#ch-engine-info', (el) => el.title), /pawns Lichess gives that chance/);
  assert.equal(await page.$eval('#ch-pvs', (el) => Math.round(el.getBoundingClientRect().top)), linesTop, 'the lines did not move');
  assert.equal(await page.$eval('#ch-board', (el) => Math.round(el.getBoundingClientRect().top)), boardTop, 'nor the board');
  report.oneBoard = { nps: await speed(page), info: await text(page, '#ch-engine-info'), lines: one };
  await shot(page, 'hivemind-check-one-board-desktop.png');

  // A line's move is played from the engine panel, and the reply is searched.
  await page.click('.ch-pv .ch-pv-move');
  await page.waitForFunction(() => / b /.test(document.querySelector('#ch-fen').value));
  await searched(page);
  const reply = await firstMoves(page);
  assert.match(reply[0].uci, /^([a-h]7[a-h][65]|b8[ac]6|g8[fh]6)$/, `Black's reply is legal: ${JSON.stringify(reply)}`);
  await page.keyboard.press('ArrowLeft');
  await page.waitForFunction(() => / w /.test(document.querySelector('#ch-fen').value));

  // ── Two boards ──────────────────────────────────────────────────────
  await page.click('#ch-boards');
  await page.waitForSelector('#ch-partner:not([hidden])');
  await searched(page);
  const two = await firstMoves(page);
  assert.ok(two.length >= 1 && two.every((l) => START_MOVES.test(l.uci)), `legal first moves with two boards: ${JSON.stringify(two)}`);
  assert.match(await text(page, '#ch-engine-info'), /^White’s team · Depth \d+ · \d+ n\/s$/);
  report.twoBoards = { nps: await speed(page), info: await text(page, '#ch-engine-info'), lines: two };
  // The partner board has the other team to move: it is asked next, and answers with a score and a move.
  await page.waitForFunction(() => /^White’s team [+-]?\d+\.\d · best \S+$/.test(document.querySelector('#ch-partner-eval').textContent), { timeout: 240_000 });
  report.twoBoards.partner = await text(page, '#ch-partner-eval');
  await shot(page, 'hivemind-check-two-boards-desktop.png');
  await page.click('#ch-boards');
  await page.waitForSelector('#ch-partner', { hidden: true });

  // ── The next visit: read from the cache ─────────────────────────────
  requests = [];
  await page.goto(`${origin}/bughouse/`);
  await searched(page);
  assert.deepEqual(requests.filter(heavy), [], 'the second visit downloads nothing large again');

  assert.deepEqual(errors, [], 'no page errors');
  await page.close();

  await fs.writeFile(path.join(output, 'hivemind-check.json'), JSON.stringify(report, null, 1));
  console.log(JSON.stringify(report));
  console.log('Hivemind 3 browser check passed');
} finally {
  await browser.close();
  await close();
  await fs.rm(chromeTmp, { recursive: true, force: true });
}
