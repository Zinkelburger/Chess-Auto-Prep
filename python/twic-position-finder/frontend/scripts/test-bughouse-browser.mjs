// Drives the built /bughouse page in headless Chrome with the real engine:
// npm run build && node scripts/test-bughouse-browser.mjs. Screenshots land
// in build/bughouse-web/ at the repository root. Besides the engine and the
// board's tools it checks what a player meets: the scores name their side,
// nothing moves while Hivemind 3 reports, every control works by keyboard
// (a move and a drop made with keys alone), and touch targets are 44px.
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
// Served with public/_headers, as Cloudflare serves it.
const { origin, close } = await serveDist(frontend);
// Chrome's singleton socket path must stay short; the job runner's TMPDIR is too long.
const chromeTmp = await fs.mkdtemp(path.join(os.homedir(), '.cache', 'bht-'));
const browser = await puppeteer.launch({
  executablePath: process.env.CHROME_BIN || '/usr/bin/google-chrome', headless: true,
  args: ['--disable-dev-shm-usage'],
  env: { ...process.env, TMPDIR: chromeTmp },
});
const fen = (page) => page.$eval('#ch-fen', (el) => el.value);
const square = async (page, key) => {
  const box = await page.$eval('#ch-board', (el) => { const r = el.getBoundingClientRect(); return { x: r.x, y: r.y, w: r.width }; });
  const file = key.charCodeAt(0) - 97, rank = Number(key[1]) - 1, s = box.w / 8;
  return { x: box.x + (file + 0.5) * s, y: box.y + (7 - rank + 0.5) * s };
};
const click = async (page, key) => { const p = await square(page, key); await page.mouse.click(p.x, p.y); };
// Chessground reports moves and clicks on a 1 ms timer, so wait for their effect.
const until = (page, selector, pattern) => page.waitForFunction(
  (sel, src) => new RegExp(src).test(document.querySelector(sel)[sel === '#ch-fen' || sel === '#ch-pgn' ? 'value' : 'textContent']),
  { timeout: 5000 }, selector, pattern.source);
const evaluated = (page) => page.waitForFunction(() => /^[+\-#]?\d/.test(document.querySelector('#ch-pearl').textContent) && document.querySelectorAll('.ch-pv').length > 0, { timeout: 180_000 });
const text = (page, selector) => page.$eval(selector, (el) => el.textContent);
const url = (position) => `${origin}/bughouse/?fen=${encodeURIComponent(position)}`;
// The search has ended, at its time limit.
const searched = (page) => page.waitForFunction(() => document.querySelector('#ch-bar').style.width === '100%' && document.querySelector('.ch-pv .ch-pv-move'), { timeout: 180_000 });
const HOLE = 'r2q1rk1/pp3p1p/2n2Bp1/8/8/8/PPP2PPP/R2Q1RK1[] w - - 0 1';
const top = (page, selector) => page.$eval(selector, (el) => Math.round(el.getBoundingClientRect().top));
// WCAG contrast of an element's text on its own background (opaque backgrounds only).
const contrast = (page, selector) => page.$eval(selector, (el) => {
  const rgb = (c) => c.match(/[\d.]+/g).slice(0, 3).map(Number);
  const lum = (c) => { const v = rgb(c).map((x) => { x /= 255; return x <= 0.03928 ? x / 12.92 : ((x + 0.055) / 1.055) ** 2.4; }); return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2]; };
  const s = getComputedStyle(el);
  const [a, b] = [lum(s.color), lum(s.backgroundColor)].sort((p, q) => q - p);
  return (a + 0.05) / (b + 0.05);
});
// Visible controls under `min` px either way.
const small = (page, selector, min) => page.$$eval(selector, (els, min) => els.filter((e) => e.offsetParent)
  .map((e) => { const r = e.getBoundingClientRect(); return [e.id || e.className || e.textContent, Math.round(r.width), Math.round(r.height)]; })
  .filter(([, w, h]) => w < min - 0.5 || h < min - 0.5), min);

try {
  const page = await browser.newPage();
  page.setDefaultTimeout(30_000);
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
  await page.setViewport({ width: 1440, height: 900 });
  // A short search keeps the check quick on a two-CPU runner.
  await page.goto(`${origin}/bughouse/`);
  await page.evaluate(() => {
    localStorage.clear();
    localStorage.setItem('bughouse-analysis-v5', JSON.stringify({ searchSeconds: 4 }));
  });
  await page.goto(url('r1bqkb1r/pppp1ppp/2n2n2/4p3/4P3/2N2N2/PPPP1PPP/R1BQKB1R[] w KQkq - 4 4'));
  assert.equal(await page.evaluate(() => crossOriginIsolated), true, 'the page is cross-origin isolated');
  // The lines' rows are there, blank, before the engine reports, so its first lines move nothing.
  await page.waitForFunction(() => document.querySelectorAll('#ch-pvs .ch-pv').length === 2);
  const movesTop = await top(page, '#ch-moves');

  // The engine downloads, starts and evaluates.
  await evaluated(page);
  assert.equal(await top(page, '#ch-moves'), movesTop, 'the move list does not move when the lines arrive');
  assert.equal(await page.$('#ch-gauge'), null, 'no evaluation bar beside the board');
  assert.equal(await page.$('.ch-moves-empty'), null, 'an empty move list has no hint');
  await searched(page);
  assert.equal(await page.$eval('#ch-partner', (el) => el.hidden), true, 'one board by default');
  assert.equal(await page.$$eval('#ch-pvs .ch-pv', (rows) => rows.filter((r) => r.dataset.uci).length), 2, 'two lines, the default, with one board');
  const before = await page.$eval('#ch-pearl', (el) => el.textContent);
  assert.match(before, /^[+-]?\d+\.\d$/, 'scores are pawns');
  console.log('eval without hands:', before, await page.$eval('#ch-engine-info', (el) => el.textContent));
  assert.match(await page.$eval('#ch-engine-info', (el) => el.textContent), /^Depth \d+ · \d+ n\/s$/);
  assert.match(await page.$eval('#ch-engine-info', (el) => el.title), /The partner board is not shown/, 'the score says what it measures');
  assert.match(await text(page, '#ch-eval-live'), /from White’s side/, 'the spoken evaluation names its side');

  // The keyboard. A focused engine move shows its board and keeps the focus while the engine redraws the lines.
  assert.equal(await page.$$eval('#ch-pvs .ch-pv-move', (bs) => bs.filter((b) => b.tabIndex === 0).length), 2, 'one Tab stop per engine line');
  await page.focus('#ch-pvs .ch-pv-move');
  await page.keyboard.press('ArrowRight');
  assert.equal(await page.evaluate(() => document.activeElement.dataset.index), '1', '→ goes along the line');
  assert.equal(await page.$eval('#ch-pv-board', (el) => el.hidden), false, 'a focused move shows its board');
  assert.equal(await page.$eval('#ch-pvs .ch-pv', (row) => row.scrollLeft), 0, 'the focus does not scroll the line off its score');
  await page.click('#ch-hand-bottom .ch-step[data-role="pawn"][data-step="more"]');
  await page.focus('#ch-hand-bottom .ch-step[data-role="pawn"][data-step="more"]');
  await page.keyboard.press('Enter');
  assert.equal(await page.evaluate(() => document.activeElement.dataset.focus), 'more-pawn', '+ keeps the focus after its hand is drawn again');
  await page.keyboard.press('Enter');
  assert.equal(await page.$eval('#ch-hand-bottom .zh-slot[data-role="pawn"]', (el) => el.dataset.nb), '3');
  await page.focus('#ch-hand-bottom .ch-step[data-role="pawn"][data-step="fewer"]');
  for (let i = 0; i < 3; i++) await page.keyboard.press('Enter');
  assert.equal(await page.evaluate(() => document.activeElement.dataset.focus), 'more-pawn', 'a − with nothing left hands the focus to its +');
  assert.equal(await page.$eval('#ch-hand-bottom .zh-slot[data-role="pawn"]', (el) => el.dataset.nb), '0');
  await page.screenshot({ path: path.join(output, 'analysis.png') });

  // + under Black's knight: the hand, the FEN and the eval follow.
  await page.click('#ch-hand-top .ch-step[data-role="knight"][data-step="more"]');
  assert.match(await fen(page), /\/n w/);
  assert.equal(await page.$eval('#ch-hand-top .zh-slot[data-role="knight"]', (el) => el.dataset.nb), '1');
  await searched(page);
  const after = await page.$eval('#ch-pearl', (el) => el.textContent);
  console.log('eval with a knight in Black’s hand:', after);
  assert.ok(Number(after) < Number(before) - 0.2, 'a knight for Black is clearly good for Black');
  assert.match(await page.$eval('#ch-moves', (el) => el.textContent), /Hands edited at the start: \+n/);

  // − takes it back; − at zero is disabled.
  await page.click('#ch-hand-top .ch-step[data-role="knight"][data-step="fewer"]');
  assert.match(await fen(page), /R1BQKB1R\/ w/);
  assert.equal(await page.$eval('#ch-hand-top .ch-step[data-role="knight"][data-step="fewer"]', (el) => el.disabled), true);

  // Moves by clicking squares, then a drop from the hand by click-and-square.
  await click(page, 'd2'); await click(page, 'd4');
  await until(page, '#ch-fen', / b /); // d4 is on the board before Black answers
  await click(page, 'e5'); await click(page, 'd4');
  await until(page, '#ch-fen', /R1BQKB1R\/ w/); // exd4: the pawn left the board for the partner, as in bughouse
  await page.click('#ch-hand-bottom .ch-step[data-role="knight"][data-step="more"]'); // White +N
  await page.click('#ch-hand-bottom .zh-slot[data-role="knight"]');
  await click(page, 'd5');
  await until(page, '#ch-moves', /N@d5/);
  assert.match(await page.$eval('#ch-moves', (el) => el.textContent), /\+N/, 'the edit is marked in the moves');
  await page.keyboard.press('ArrowLeft');
  await page.keyboard.press('ArrowLeft');
  assert.match(await fen(page), /\/ b/, 'back before exd4');
  await page.keyboard.press('ArrowDown');
  assert.match(await fen(page), /\/3N4\/.*R1BQKB1R\/ b/, 'last move: after N@d5');

  // PGN shows the line.
  assert.match(await page.$eval('#ch-pgn', (el) => el.value), /4\. d4 exd4 \{ Hands edited: \+N \} 5\. N@d5/);
  await evaluated(page);
  await page.screenshot({ path: path.join(output, 'analysis-line.png') });

  // Lichess's analysis tools. Hovering an engine move shows its position on a small board.
  await page.waitForFunction(() => document.querySelectorAll('#ch-pvs .ch-pv-move').length > 2);
  // The engine redraws its lines as it searches, so aim at a move until the pointer lands on one.
  for (let i = 0; i < 20 && await page.$eval('#ch-pv-board', (el) => el.hidden); i++) {
    const pvMove = await page.$$eval('#ch-pvs .ch-pv-move', (es) => { const r = es[1].getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]; });
    await page.mouse.move(5, 5);
    await page.mouse.move(pvMove[0], pvMove[1]);
    await new Promise((r) => setTimeout(r, 100));
  }
  await page.waitForFunction(() => !document.querySelector('#ch-pv-board').hidden && document.querySelector('#ch-pv-board cg-board'));
  await page.mouse.move(5, 5);
  // Show threat (X): the other side's best move, from the flipped position.
  await page.keyboard.press('x');
  await until(page, '#ch-engine-name', /Show threat/);
  await page.keyboard.press('x');
  await until(page, '#ch-engine-name', /Hivemind 3/);
  // Right-click a move: Lichess's menu, Copy PGN puts the line on the clipboard.
  await page.browserContext().overridePermissions(origin, ['clipboard-read', 'clipboard-write', 'clipboard-sanitized-write']);
  await page.bringToFront();
  // Measured and clicked in one go: the move list redraws as the engine reports.
  const box = await page.$$eval('#ch-moves .ch-move', (moves) => { const r = moves[1].getBoundingClientRect(); return { x: r.x, y: r.y }; });
  await page.mouse.click(box.x + 4, box.y + 4, { button: 'right' });
  assert.deepEqual(await page.$$eval('.ch-menu button', (bs) => bs.map((b) => b.textContent)), ['Force variation', 'Copy main line PGN', 'Delete from here']);
  assert.equal(await page.$$eval('.ch-menu button svg path', (ps) => ps.length), 3); // Lichess's glyph on each item
  await page.screenshot({ path: path.join(output, 'move-menu.png') });
  await page.click('.ch-menu button:nth-of-type(2)'); // a real click: the clipboard needs a user gesture
  await until(page, '#ch-toast', /PGN copied/);
  assert.match(await page.evaluate(() => navigator.clipboard.readText()), /4\. d4 exd4 \{ Hands edited: \+N \} 5\. N@d5/);
  // ☰ menu (H) with Lichess's switches; inline notation.
  await page.keyboard.press('h');
  await page.waitForSelector('#ch-action-menu:not([hidden]) .ch-menu-switch');
  await page.$$eval('.ch-menu-switch', (rows) => rows.find((r) => r.textContent.includes('Inline notation')).querySelector('input').click());
  await page.keyboard.press('Escape');
  assert.equal(await page.$eval('#ch-moves', (el) => el.classList.contains('ch-moves-inline')), true);
  await page.keyboard.down('Shift'); await page.keyboard.press('I'); await page.keyboard.up('Shift');
  assert.equal(await page.$eval('#ch-moves', (el) => el.classList.contains('ch-moves-inline')), false);
  // Keyboard help (?).
  await page.keyboard.down('Shift'); await page.keyboard.press('?'); await page.keyboard.up('Shift');
  assert.equal(await page.$eval('dialog.ch-help', (d) => d.open), true);
  await page.keyboard.press('Escape');
  // A reload comes back to the same moves and position.
  const kept = await fen(page);
  await new Promise((r) => setTimeout(r, 500));
  await page.reload();
  await page.waitForSelector('#ch-moves .ch-move');
  assert.equal(await fen(page), kept);
  assert.match(await page.$eval('#ch-moves', (el) => el.textContent), /N@d5/);
  // So does a plain /bughouse, as from the site's menu.
  await page.goto(`${origin}/bughouse/`);
  await page.waitForSelector('#ch-moves .ch-move');
  assert.equal(await fen(page), kept, 'the menu link comes back to the saved analysis');
  // Practice with computer: White is the player (board not flipped); after a White move the engine answers.
  await page.keyboard.press('ArrowLeft');
  await until(page, '#ch-fen', / w /);
  await page.click('#ch-practice-toggle');
  await until(page, '#ch-practice', /Your turn/);
  const beforeBb5 = await fen(page);
  await click(page, 'f1'); await click(page, 'b5');
  await until(page, '#ch-moves', /Bb5/);
  // The engine's answer: White to move again, in a new position.
  await page.waitForFunction((b) => { const f = document.querySelector('#ch-fen').value; return / w /.test(f) && f !== b; }, { timeout: 120_000 }, beforeBb5);
  await until(page, '#ch-practice', /Your turn/);
  await page.screenshot({ path: path.join(output, 'practice.png') });
  await page.click('#ch-practice-toggle');
  assert.equal(await page.$eval('#ch-practice', (el) => el.hidden), true);
  // Back to N@d5: Bb5 and the reply are a variation now.
  await page.keyboard.press('ArrowLeft'); await page.keyboard.press('ArrowLeft'); await page.keyboard.press('ArrowRight');
  await until(page, '#ch-fen', /\/3N4\/.*R1BQKB1R\/ b/);

  // Board editor: a white queen painted on h5 and a black pawn removed, then analysed.
  await page.click('#ch-edit');
  assert.equal(await page.$eval('#ch', (el) => el.dataset.mode), 'editor');
  await page.waitForSelector('#ch-spare-bottom:not([hidden]) .ch-spare-piece');
  const queen = await page.$('#ch-spare-bottom .ch-spare-piece:nth-child(3)');
  await queen.click();
  await new Promise((r) => setTimeout(r, 200));
  // The cursor is the piece in hand, as on lila.
  await page.waitForFunction(() => getComputedStyle(document.querySelector('#ch-board-wrap cg-board')).cursor.includes('data:image/svg+xml'), { timeout: 5000 });
  // Right-click takes the other colour, and again back.
  const pressed = (strip) => page.$eval(`#ch-spare-${strip} .ch-spare-piece:nth-child(3)`, (el) => el.getAttribute('aria-pressed'));
  const right = async (key) => { const p = await square(page, key); await page.mouse.click(p.x, p.y, { button: 'right' }); };
  await right('a3');
  assert.equal(await pressed('top'), 'true', 'right-click takes the black queen');
  assert.equal(await pressed('bottom'), 'false');
  await right('a3');
  assert.equal(await pressed('bottom'), 'true', 'and back to the white one');
  assert.doesNotMatch(await fen(page), /\/Q7\/|\/q7\//, 'right-clicks place nothing');
  // F flips the board in the editor too.
  await page.keyboard.press('f');
  await page.waitForSelector('#ch-board-wrap .cg-wrap.orientation-black');
  await page.keyboard.press('f');
  await page.waitForSelector('#ch-board-wrap .cg-wrap.orientation-white');
  await click(page, 'h5');
  await until(page, '#ch-fen', /\/3N3Q\//); // the queen is on h5
  // Shift-click marks it promoted, with a dot in its square, and again clears it.
  // Chessground draws on the next frame, and hides squares it no longer needs rather than removing them.
  const marks = (n) => page.waitForFunction((n) => [...document.querySelectorAll('#ch-board-wrap square.ch-promoted')]
    .filter((q) => q.style.display !== 'none').length === n, { timeout: 5000 }, n);
  const shiftClick = async (key) => { await page.keyboard.down('Shift'); await click(page, key); await page.keyboard.up('Shift'); };
  await shiftClick('h5');
  await until(page, '#ch-fen', /\/3N3Q~\//);
  await marks(1);
  await shiftClick('h5');
  await until(page, '#ch-fen', /\/3N3Q\//);
  await marks(0);
  await shiftClick('h5');
  await until(page, '#ch-fen', /\/3N3Q~\//); // kept promoted, to be analysed so
  await page.click('#ch-spare-top .ch-trash');
  await click(page, 'a7');
  await until(page, '#ch-fen', /^r1bqkb1r\/1ppp/); // the a7 pawn is gone
  // Binning the h1 rook takes White's O-O away instead of leaving an unplayable right.
  assert.match(await fen(page), / KQkq /);
  await click(page, 'h1');
  await until(page, '#ch-fen', / Qkq /);
  assert.equal(await page.$eval('#ch-castling input[data-right="K"]', (el) => el.disabled && !el.checked), true);
  assert.equal(await text(page, '#ch-editor-error'), '');
  await page.click('#ch-hand-top .ch-step[data-role="queen"][data-step="more"]'); // Black +Q in the editor
  assert.match(await fen(page), /\/[A-Za-z]*q[A-Za-z]* [wb] /);
  await page.screenshot({ path: path.join(output, 'editor.png') });
  assert.ok(await contrast(page, '#ch-turn button[aria-checked="true"]') >= 4.5, 'the chosen side to play reads (4.5:1)');
  await page.click('#ch-turn button[data-turn="black"]');
  // The engine follows the position being set up.
  assert.equal(await page.$eval('#ch-ceval', (el) => el.offsetParent !== null), true, 'the engine header shows in the editor');
  await evaluated(page);
  await page.click('#ch-editor-apply');
  assert.equal(await page.$eval('#ch', (el) => el.dataset.mode), 'analysis');
  assert.match(await fen(page), / b /);
  assert.match(await fen(page), /\/3N3Q~\//, 'the promoted queen reaches the analysis');
  await marks(1); // and is marked there
  await evaluated(page);

  // Clear board: castling follows a king and rook put home; the engine waits for a legal position.
  await page.click('#ch-edit');
  await page.click('#ch-editor-clear');
  // A FEN must parse: two boards run together are refused.
  await page.$eval('#ch-fen', (el) => { el.focus(); el.select(); });
  await page.keyboard.type('8/8/8/8/8/8/8/8/8/8/8/8[] w - - 0 1');
  await page.keyboard.press('Enter');
  await until(page, '#ch-fen-error', /not a FEN/);
  await page.$eval('#ch-fen', (el) => el.blur()); // a focused box keeps what was typed
  await until(page, '#ch-engine-info', /Waiting for a legal position/);
  await page.click('#ch-spare-bottom .ch-spare-piece:nth-child(2)'); // white king
  await click(page, 'e1');
  await page.click('#ch-spare-bottom .ch-spare-piece:nth-child(4)'); // white rook
  await click(page, 'h1');
  await until(page, '#ch-fen', /\/[A-Za-z]* [wb] K - /); // an empty hand: a bare ninth rank
  assert.equal(await page.$eval('#ch-castling input[data-right="K"]', (el) => el.checked), true);
  // En passant: kept from a FEN and chosen among the squares the board allows.
  await page.$eval('#ch-fen', (el) => { el.focus(); el.select(); });
  await page.keyboard.type('rnbqkbnr/ppp1p1pp/8/3pPp2/8/8/PPPP1PPP/RNBQKBNR[] w KQkq f6 0 3');
  await page.keyboard.press('Enter');
  await page.waitForSelector('#ch-ep:not([hidden])');
  assert.deepEqual(await page.$$eval('#ch-ep button', (bs) => bs.map((b) => `${b.textContent}:${b.getAttribute('aria-checked')}`)), ['None:false', 'd6:false', 'f6:true']);
  await page.click('#ch-ep button:nth-child(2)');
  await until(page, '#ch-fen', / KQkq d6 /);
  await page.click('#ch-ep button:nth-child(1)');
  await until(page, '#ch-fen', / KQkq - /);
  await page.click('#ch-editor-cancel');
  assert.equal(await page.$eval('#ch', (el) => el.dataset.mode), 'analysis');

  // The g7 hole: given a knight, White mates.
  await page.goto(url(HOLE));
  await evaluated(page);
  await page.click('#ch-hand-bottom .ch-step[data-role="knight"][data-step="more"]');
  assert.match(await fen(page), /\/N w/);
  await page.waitForFunction(() => document.querySelector('#ch-pearl').textContent.startsWith('#'), { timeout: 120_000 });

  // A laptop screen: the move list keeps its rows.
  await page.setViewport({ width: 1366, height: 768 });
  await page.evaluate(() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))));
  // At least three rows of moves in view, without scrolling the panel.
  const visible = await page.$eval('#ch-moves', (el) => {
    const moves = el.getBoundingClientRect(), tools = document.querySelector('#ch-tools').getBoundingClientRect();
    return Math.min(moves.bottom, tools.bottom) - moves.top;
  });
  assert.ok(visible >= 70, `the move list is in view at 1366×768 (${Math.round(visible)} px)`);
  await page.screenshot({ path: path.join(output, 'laptop-1366x768.png') });

  // Half a screen: the column runs past the small board, so the moves stay in view between the hands,
  // the column ends inside the window, and no button is pushed off the side.
  for (const [width, height] of [[960, 940], [768, 740], [720, 860]]) {
    await page.setViewport({ width, height });
    await page.evaluate(() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))));
    const half = await page.evaluate(() => {
      const box = (s) => document.querySelector(s).getBoundingClientRect();
      const moves = box('#ch-moves'), tools = box('#ch-tools'), side = box('.ch-side');
      return {
        moves: Math.min(moves.bottom, tools.bottom) - moves.top, beside: side.left > box('#ch-board').right,
        bottom: box('#ch-controls').bottom,
        out: [...document.querySelectorAll('#ch-controls button')].filter((b) => b.getBoundingClientRect().right > side.right + 1).map((b) => b.id),
      };
    });
    assert.ok(half.beside, `the column stays beside the board at ${width}×${height}`);
    assert.ok(half.moves >= 70, `the move list is in view at ${width}×${height} (${Math.round(half.moves)} px)`);
    assert.ok(half.bottom <= height, `the move buttons are inside the window at ${width}×${height}`);
    assert.deepEqual(half.out, [], `every button fits its column at ${width}×${height}`);
    await page.screenshot({ path: path.join(output, `half-${width}x${height}.png`) });
  }

  // The gear: lila's sliders for search time and lines.
  // Hivemind 3 decides within a time, so search time stops at 5 minutes.
  await page.setViewport({ width: 1440, height: 900 });
  const slide = (selector, value, event = 'input') => page.$eval(selector, (el, [v, ev]) => {
    el.value = String(v);
    el.dispatchEvent(new Event(ev, { bubbles: true }));
  }, [value, event]);
  await page.click('#ch-gear');
  const rows = () => page.$$eval('#ch-settings .ch-setting', (rs) => rs.map((r) => r.querySelector('label').textContent));
  console.log('gear rows →', (await rows()).join(', '));
  assert.deepEqual(await rows(), ['Search time', 'Multiple lines']);
  assert.equal(await text(page, '#ch-settings .ch-setting:has(#ch-set-search) .ch-setting-value'), '4s');
  await page.screenshot({ path: path.join(output, 'gear.png') });
  const ceval = await page.$eval('#ch-ceval', (el) => el.getBoundingClientRect().bottom);
  assert.ok(await top(page, '#ch-settings') >= Math.floor(ceval) - 1, 'the gear opens under the engine header, not over it');
  assert.ok((await page.$$eval('#ch-settings .ch-setting-note', (ps) => ps.filter((p) => p.offsetParent).length)) === 2, 'each gear row explains itself on screen');
  await page.keyboard.press('Escape');
  assert.equal(await page.$eval('#ch-settings', (el) => el.hidden), true, 'Esc closes the gear');
  await page.click('#ch-gear');
  assert.equal(await page.$eval('#ch-set-search', (el) => el.max), '11');
  await slide('#ch-set-search', 11);
  assert.equal(await text(page, '#ch-settings .ch-setting:has(#ch-set-search) .ch-setting-value'), '300s', 'no ∞');
  await slide('#ch-set-search', 1); // back to 4 s
  await page.mouse.click(300, 300); // on the board: a click elsewhere closes it
  assert.equal(await page.$eval('#ch-settings', (el) => el.hidden), true, 'a click elsewhere closes the gear');
  // Two boards: the partner board beside the board, a capture lands in the partner's hand there.
  await page.goto(`${origin}/bughouse/?fen=${encodeURIComponent('rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBNR[] w KQkq d6 0 2')}&fen2=${encodeURIComponent('rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR[] w KQkq - 0 1')}`);
  await page.waitForSelector('#ch-partner:not([hidden]) cg-board');
  assert.equal(await page.$eval('#ch-boards', (b) => b.getAttribute('aria-pressed')), 'true', 'a fen2 link shows both boards');
  assert.equal(await page.$eval('#ch-practice-toggle', (b) => b.disabled), true, 'practice is for one board');
  await click(page, 'e4'); await click(page, 'd5');
  await until(page, '#ch-fen', /RNBQKBNR\/ b/); // exd5, nothing in White's hand
  // The partner board's queen slot stays inside its well (the slots share the partner board's width).
  const fits = await page.$eval('#ch-partner-hand-top .zh-pocket', (w) => w.lastElementChild.getBoundingClientRect().right <= w.getBoundingClientRect().right + 0.5);
  assert.ok(fits, 'the partner hand fits its board');
  const switchTop = await top(page, '#ch-partner-switch');
  // Board 2 faces the other way: Black, the capturer's partner, at the bottom, with the pawn.
  await page.waitForFunction(() => document.querySelector('#ch-partner-hand-bottom .zh-slot')?.dataset.nb === '1');
  assert.match(page.url(), /fen2=[^&]*%2Fp(\+|%20)w/, 'the link carries board 2 with its pawn');
  await evaluated(page);
  // The partner board gets its own search.
  await page.waitForFunction(() => /\d/.test(document.querySelector('#ch-partner-eval').textContent) && !/…/.test(document.querySelector('#ch-partner-eval').textContent), { timeout: 180_000 });
  assert.equal(await top(page, '#ch-partner-switch'), switchTop, 'the partner board does not move when its score arrives');
  const inView = await page.$eval('#ch-moves', (el) => { const m = el.getBoundingClientRect(), t = document.querySelector('#ch-tools').getBoundingClientRect(); return Math.min(m.bottom, t.bottom) - m.top; });
  assert.ok(inView >= 70, `two boards: the move list is in view (${Math.round(inView)} px)`);
  console.log('two boards:', await text(page, '#ch-partner-eval'), '|', await text(page, '#ch-partner-wait'));
  // Two boards name the score the team's.
  const info = await page.$eval('#ch-engine-info', (el) => el.textContent);
  console.log('two-board score:', await page.$eval('#ch-pearl', (el) => el.textContent), info);
  assert.match(info, /^White’s team · Depth \d+/);
  assert.match(await text(page, '#ch-partner-eval'), /^White’s team [+\-#]?\d/);
  await page.screenshot({ path: path.join(output, 'two-boards.png') });
  // Working on board 2 makes it the large board.
  await page.click('#ch-partner-switch');
  await until(page, '#ch-fen', /RNBQKBNR\/p w/);
  await evaluated(page);
  await page.keyboard.press('s');
  await until(page, '#ch-fen', /RNBQKBNR\/ b/);
  // Back to one board: board 1, alone.
  await page.click('#ch-boards');
  assert.equal(await page.$eval('#ch-partner', (el) => el.hidden), true);
  assert.doesNotMatch(page.url(), /fen2=/);

  // A phone: board, hands with + and −, engine.
  await page.setViewport({ width: 390, height: 844, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
  await page.goto(url('r1bqk1nr/pppp1ppp/2n5/2b1p3/2B1P3/5N2/PPPP1PPP/RNBQK2R[] w KQkq - 4 4'));
  await evaluated(page);
  await page.screenshot({ path: path.join(output, 'mobile.png'), fullPage: true });
  assert.deepEqual(await small(page, '.ch-step, .ch-icon, #ch-controls .ch-nav, #ch-ceval .ch-switch, .ch-pv-move, #ch-fen-copy, #ch-pgn-copy', 44), [], 'touch targets are 44px on a phone');
  // A phone with Safari's bars showing: the score and both lines are in the first screen, under hands one square tall.
  await page.setViewport({ width: 390, height: 664, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
  await page.evaluate(() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))));
  const firstScreen = () => page.evaluate(() => {
    const box = (sel) => { const r = document.querySelector(sel).getBoundingClientRect(); return { l: r.left, t: r.top, r: r.right, b: r.bottom, w: r.width, h: r.height }; };
    return {
      inner: innerHeight, scrollY, board: box('#ch-board'), hand: box('#ch-hand-bottom'), pearl: box('#ch-pearl'), prev: box('#ch-prev'), next: box('#ch-next'),
      lines: [...document.querySelectorAll('.ch-pv')].map((el) => el.getBoundingClientRect().bottom),
      steps: [...document.querySelectorAll('.ch-step')].filter((b) => b.offsetParent).map((b) => [b.getBoundingClientRect().width, b.getBoundingClientRect().height]),
    };
  });
  const shut = await firstScreen();
  assert.equal(shut.scrollY, 0);
  assert.ok(shut.pearl.b <= shut.inner, `the score is in the first screen (${shut.pearl.b} of ${shut.inner})`);
  assert.ok(shut.lines.length === 2 && shut.lines.every((b) => b <= shut.inner), `and both lines (${shut.lines} of ${shut.inner})`);
  assert.ok(shut.board.w >= 330, `the board keeps its size (${shut.board.w}px)`);
  assert.ok(shut.hand.h <= shut.board.w / 8 + 1, `a hand is one square tall (${shut.hand.h}px)`);
  assert.deepEqual(shut.steps, [], 'its + and − wait for the ± button');
  assert.ok(shut.prev.l >= shut.hand.r - 1 && shut.next.r <= shut.board.r + 1 && shut.prev.t >= shut.hand.t - 2 && shut.prev.b <= shut.hand.b + 4, 'previous and next move stand beside the bottom hand');
  await page.screenshot({ path: path.join(output, 'mobile-first-screen.png') });
  await page.tap('#ch-hands-toggle');
  const opened = await firstScreen();
  assert.equal(opened.steps.length, 20, 'the ± button shows + and − for both hands');
  assert.ok(opened.steps.every(([w, h]) => w >= 36 && h >= 36), `each at least 36px: ${JSON.stringify(opened.steps[0])}`);
  assert.equal(await page.$eval('#ch-hands-toggle', (b) => b.getAttribute('aria-pressed')), 'true');
  await page.tap('#ch-hand-bottom .ch-step[data-step="more"][data-role="knight"]');
  await page.waitForFunction(() => document.querySelector('#ch-hand-bottom .zh-slot[data-role="knight"]').dataset.nb === '1');
  // The rows that opened moved the board: a tap still lands on its square.
  const f3 = await page.$eval('#ch-board', (el) => { const r = el.getBoundingClientRect(), s = r.width / 8; return { x: r.x + 5.5 * s, y: r.y + 5.5 * s }; });
  await page.touchscreen.tap(f3.x, f3.y);
  await page.waitForFunction(() => [...document.querySelectorAll('#ch-board square.move-dest')].filter((q) => q.style.display !== 'none').length === 5);
  await page.touchscreen.tap(f3.x, f3.y);
  await page.tap('#ch-hand-bottom .ch-step[data-step="fewer"][data-role="knight"]');
  await page.waitForFunction(() => document.querySelector('#ch-hand-bottom .zh-slot[data-role="knight"]').dataset.nb === '0');
  await page.tap('#ch-hands-toggle');
  assert.deepEqual((await firstScreen()).steps, []);
  // A phone widens its layout viewport to fit wide content, so measure against
  // the device width, not innerWidth.
  for (const width of [390, 360, 320]) {
    await page.setViewport({ width, height: 740, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
    // Chessground follows its new size one animation frame after the resize.
    await page.evaluate(() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))));
    const [wide, culprit] = await page.evaluate((width) => {
      const over = [...document.querySelectorAll('body *')].filter((el) => el.getBoundingClientRect().right > width + 1 && !el.closest('.nav-links'));
      return [document.documentElement.scrollWidth, over.slice(0, 3).map((el) => `${el.tagName}.${el.className}#${el.id}`).join(', ')];
    }, width);
    assert.ok(wide <= width, `no sideways scroll on a ${width} px phone (page is ${wide} px: ${culprit})`);
  }

  // A finger held on a move opens the menu a right-click does; a tap only goes to the move.
  await page.setViewport({ width: 390, height: 844, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
  await page.goto(url('r1bqk1nr/pppp1ppp/2n5/2b1p3/2B1P3/5N2/PPPP1PPP/RNBQK2R[] w KQkq - 4 4'));
  await page.waitForSelector('#ch-board piece');
  for (const [from, to] of [['d2', 'd3'], ['d7', 'd6']]) {
    for (const key of [from, to]) {
      const at = await page.$eval('#ch-board', (el, key) => {
        const r = el.getBoundingClientRect(), s = r.width / 8;
        return { x: r.x + (key.charCodeAt(0) - 97 + 0.5) * s, y: r.y + (8 - Number(key[1]) + 0.5) * s };
      }, key);
      await page.touchscreen.tap(at.x, at.y);
      await new Promise((r) => setTimeout(r, 120));
    }
  }
  await page.waitForFunction(() => document.querySelectorAll('#ch-moves [data-id]').length === 2);
  // The list is under the board on a phone: bring the move into the window first.
  const moveAt = (i) => page.$$eval('#ch-moves [data-id]', (els, i) => { els[i].scrollIntoView({ block: 'center' }); const r = els[i].getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2, id: els[i].dataset.id }; }, i);
  const activeMove = () => page.$eval('#ch-moves .active', (el) => el.dataset.id);
  const first = await moveAt(0);
  const last = await activeMove();
  assert.notEqual(last, first.id);
  let finger = await page.touchscreen.touchStart(first.x, first.y);
  await new Promise((r) => setTimeout(r, 200));
  assert.equal(await page.$('.ch-menu'), null, 'no menu before the finger has rested');
  await page.waitForSelector('.ch-menu');
  assert.match(await text(page, '.ch-menu-title'), /^4\. d3$/);
  const menu = await page.$eval('.ch-menu', (el) => { const r = el.getBoundingClientRect(); return { l: r.left, r: r.right, t: r.top, b: r.bottom, items: [...el.querySelectorAll('button')].map((b) => [b.textContent, b.getBoundingClientRect().height]) }; });
  assert.ok(menu.l >= 0 && menu.r <= 390 && menu.t >= 0 && menu.b <= 844, 'the menu is inside the window');
  assert.ok(menu.items.some(([label]) => label === 'Delete from here') && menu.items.every(([, h]) => h >= 44), `its items are 44px: ${JSON.stringify(menu.items)}`);
  await page.screenshot({ path: path.join(output, 'mobile-move-menu.png') });
  await finger.end();
  await new Promise((r) => setTimeout(r, 400));
  assert.ok(await page.$('.ch-menu'), 'lifting the finger leaves the menu open');
  assert.equal(await activeMove(), last, 'and presses nothing: the move shown is the same');
  // A touch elsewhere closes it.
  const away = await page.$eval('#ch-moves', (el) => { const r = el.getBoundingClientRect(); return { x: r.right - 6, y: r.bottom - 6 }; });
  await page.touchscreen.tap(away.x, away.y);
  await page.waitForFunction(() => !document.querySelector('.ch-menu'));
  // A tap is not a hold, and neither is a finger that scrolls the list.
  await page.touchscreen.tap(first.x, first.y);
  await page.waitForFunction((id) => document.querySelector('#ch-moves .active')?.dataset.id === id, {}, first.id);
  finger = await page.touchscreen.touchStart(first.x, first.y);
  await finger.move(first.x, first.y + 30);
  await new Promise((r) => setTimeout(r, 700));
  await finger.end();
  assert.equal(await page.$('.ch-menu'), null, 'a tap or a scroll opens no menu');
  // Its item works by touch: Delete from here.
  const second = await moveAt(1);
  finger = await page.touchscreen.touchStart(second.x, second.y);
  await page.waitForSelector('.ch-menu');
  await finger.end();
  const del = await page.$$eval('.ch-menu button', (bs) => { const r = bs.find((b) => b.textContent === 'Delete from here').getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; });
  await page.touchscreen.tap(del.x, del.y);
  await page.waitForFunction(() => document.querySelectorAll('#ch-moves [data-id]').length === 1 && !document.querySelector('.ch-menu'));

  assert.deepEqual(errors.filter((e) => !e.includes('favicon')), []);

  // A fresh browser on a phone asks before the first download.
  const phone = await browser.createBrowserContext();
  const fresh = await phone.newPage();
  fresh.setDefaultTimeout(30_000);
  await fresh.setViewport({ width: 390, height: 844, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
  await fresh.goto(url(HOLE));
  await fresh.waitForSelector('#ch-engine-action:not([hidden])');
  assert.equal(await fresh.$eval('#ch-engine-action', (b) => b.textContent), 'Download');
  assert.match(await fresh.$eval('#ch-engine-info', (el) => el.textContent), /MB, once/);
  assert.ok(await fresh.$eval('#ch-engine-info', (el) => el.scrollWidth <= el.clientWidth + 1), 'the download size is not cut off');
  assert.equal(await fresh.$eval('#ch-engine-info', (el) => el.getBoundingClientRect().height > 0), true);
  assert.equal(await fresh.$$eval('.ch-spinner', (s) => s.length), 0, 'no spinner while the engine waits');
  // A piece sliding in while the page loads once widened the phone's layout and left the page zoomed out.
  assert.equal(await fresh.evaluate(() => innerWidth), 390, 'the first visit on a phone is not zoomed out');
  await fresh.click('#ch-engine-action');
  await evaluated(fresh);
  await phone.close();

  // A failed download says so, with one button to try again.
  const broken = await browser.createBrowserContext();
  const desk = await broken.newPage();
  desk.setDefaultTimeout(30_000);
  await desk.setViewport({ width: 1440, height: 900 });
  let block = true;
  await desk.setRequestInterception(true);
  desk.on('request', (req) => (block && req.url().endsWith('/bughouse-engine/model.json') ? req.abort() : req.continue()));
  await desk.goto(url(HOLE));
  await desk.waitForSelector('#ch-engine-action:not([hidden])', { timeout: 60_000 });
  assert.equal(await desk.$eval('#ch-engine-action', (b) => b.textContent), 'Try again');
  assert.match(await desk.$eval('#ch-engine-info', (el) => el.textContent), /download failed/);
  assert.equal(await desk.$$eval('.ch-spinner', (s) => s.length), 0, 'no endless spinner after a failure');
  await desk.screenshot({ path: path.join(output, 'download-failed.png') });
  block = false;
  await desk.click('#ch-engine-action');
  await evaluated(desk);
  await broken.close();

  // A move and a drop by keyboard alone: Tab to the board, arrows, Enter; Enter on a hand piece, then the board.
  const keys = await browser.createBrowserContext();
  const kb = await keys.newPage();
  kb.setDefaultTimeout(30_000);
  await kb.setViewport({ width: 1440, height: 900 });
  await kb.goto(url('r1bqkb1r/pppp1ppp/2n2n2/4p3/4P3/2N2N2/PPPP1PPP/R1BQKB1R[N] w KQkq - 4 4'));
  await kb.waitForSelector('#ch-board cg-board');
  await kb.focus('#ch-board');
  await kb.keyboard.press('Enter'); // shows the cursor on White's king, e1
  assert.equal(await kb.$eval('.ch-cursor', (el) => el.dataset.square), 'e1');
  await kb.keyboard.press('ArrowLeft'); await kb.keyboard.press('ArrowUp'); // d2
  await kb.keyboard.press('Enter');
  await kb.keyboard.press('ArrowUp'); await kb.keyboard.press('ArrowUp'); // d4
  await kb.keyboard.press('Enter');
  await until(kb, '#ch-moves', /d4/);
  assert.match(await fen(kb), / b /, 'd4 played by keyboard');
  // Off the board, ← steps back to White to move, with the knight in hand.
  await kb.evaluate(() => document.activeElement.blur());
  await kb.keyboard.press('ArrowLeft');
  await until(kb, '#ch-fen', / w /);
  await kb.focus('#ch-hand-bottom .zh-slot[data-role="knight"]');
  await kb.keyboard.press('Enter');
  assert.equal(await kb.evaluate(() => document.activeElement.id), 'ch-board', 'Enter on a hand piece hands the focus to the board');
  await kb.keyboard.press('ArrowDown'); // the cursor is where it was, d4: down to the empty d3
  assert.equal(await kb.$eval('.ch-cursor', (el) => el.dataset.square), 'd3');
  await kb.keyboard.press('Enter');
  await until(kb, '#ch-moves', /N@d3/);
  await keys.close();
  console.log('bughouse browser: ok');
} finally {
  await browser.close();
  close();
  await fs.rm(chromeTmp, { recursive: true, force: true });
}
