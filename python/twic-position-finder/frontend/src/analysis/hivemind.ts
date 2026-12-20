/**
 * Hivemind 3, the neural-network bughouse engine
 * (https://github.com/aminwoo/hivemind, release 3.0.3), on this page's CPU.
 * It searches both boards together for one team and answers with joint
 * moves, `(e2e4,pass)`: board 1's move and board 2's, `pass` where the team
 * does not move. The page asks about one seat, so each joint line is read on
 * the seat's board: its moves there, in order.
 *
 * - Two boards: one search answers for the team to move on the board asked
 *   about, and for its partner's board too when the partner is also to move.
 * - One board: the same search with board 2 at the starting position, out of
 *   sight, and a move required on board 1 (`RequireMoveOn A`). Hivemind's own
 *   single-board search plays crazyhouse rules, where a captured piece joins
 *   the capturer's hand, which is not what this board plays.
 *
 * The page holds no clocks, so the clocks are level (`TimeLeadMs 0`), with
 * the options the desktop app sets. Hivemind's centipawns are not pawns: they
 * stand for the team's chance to win (cp = 180·tan(1.56·q)). The page shows
 * the pawns that Lichess gives the same chance, from White's side of the board
 * searched, so a score reads like Stockfish's.
 *
 * The engine runs in a worker (hivemind.worker.ts), which also downloads it
 * the first time: about 15 MB, kept in the Cache API. Jobs run one at a time,
 * the shown board's analysis first. A start the browser had no memory for
 * says so, and the next try asks for one network copy only.
 */
import { seatKey, type EngineLine, type EngineResult, type EngineStatus, type SearchSettings, type Seat } from './engine';
import type { HivemindReply, HivemindRequest } from './hivemind.worker';
import { OUT_OF_MEMORY, isOutOfMemory } from './wasm-memory';

/** Set once the engine has loaded in this browser: its files are then in the cache. */
const LOADED_KEY = 'hivemind3-engine-loaded';
/** The first download: the network, ONNX Runtime's WebAssembly and the engine's (model.json's sizes; the browser test checks it). */
const DOWNLOAD_MB = 15;
/** The net of the engine this page ran before, about 28 MB in a returning visitor's browser; nothing reads it now. */
const RETIRED_CACHE = 'hypebeast-nnue-v1';
/** Practice's search. */
export const PRACTICE_SECONDS = 3;
/** Joint lines asked for: several may share the move on one board. */
const JOINT_LINES = 8;
/** The options every search runs with, as the desktop app's; nothing is searched between questions. */
const OPTIONS: [string, string][] = [
  ['Ponder', 'false'], ['BackgroundSearch', 'false'], ['TimeModel', 'clock'], ['ReportIntervalMs', '500'], ['MultiPV', String(JOINT_LINES)],
  ['TeamMoveTimeMs', '2000'], ['OpponentMoveTimeMs', '2000'], ['RootMoveTimeMs', '0'], ['TimeLeadMs', '0'],
];
/**
 * Stderr that means the engine is dead: Emscripten's abort, a crashed search
 * worker, a WebAssembly trap, the network failing. Anything else (a rejected
 * FEN, a warning) is not fatal.
 */
const FATAL_STDERR = /^(Aborted\(|worker sent an error!)|RuntimeError|out of memory|inference failed/i;

const turnOf = (fen: string) => (fen.split(' ')[1] === 'b' ? 'black' : 'white');

/** Hivemind's team for the side to move on `seat`'s board: team white is White on board 1 and Black on board 2. */
export function teamOf(seat: Seat): 'white' | 'black' {
  return (seat.board === 0) === (turnOf(seat.fens[seat.board]) === 'white') ? 'white' : 'black';
}

/** The chance to win, 0 to 1, that Hivemind's centipawns stand for. */
export function chanceOf(cp: number): number {
  return Math.min(1, Math.max(0, (1 + Math.atan(cp / 180) / 1.56) / 2));
}

/** The centipawns Lichess's winning chances give `chance` (judge.ts), within ±1000: the score shown. */
export function lichessCp(chance: number): number {
  const c = Math.min(0.999999, Math.max(-0.999999, 2 * chance - 1));
  return Math.round(Math.min(1000, Math.max(-1000, Math.log((1 + c) / (1 - c)) / 0.00368208)));
}

/** One joint line of a report. */
export interface JointLine {
  multipv: number;
  depth: number;
  /** From the searching team's side. */
  cp?: number;
  mate?: number;
  nodes: number;
  nps: number;
  /** Each step's move on board 1 and on board 2; `pass` where the team to act does not move. */
  pv: [string, string][];
}

/** A `info … pv (a,b) (c,d)` line; null for any other line. */
export function readJoint(line: string): JointLine | null {
  if (!line.startsWith('info ') || !line.includes(' pv ')) return null;
  const parts = line.split(' ');
  const out: JointLine = { multipv: 1, depth: 0, nodes: 0, nps: 0, pv: [] };
  let i = 1;
  for (; i < parts.length; i++) {
    const key = parts[i];
    if (key === 'depth') out.depth = Number(parts[++i]);
    else if (key === 'multipv') out.multipv = Number(parts[++i]);
    else if (key === 'nodes') out.nodes = Number(parts[++i]);
    else if (key === 'nps') out.nps = Number(parts[++i]);
    else if (key === 'score') {
      const kind = parts[++i], value = Number(parts[++i]);
      if (kind === 'cp') out.cp = value; else if (kind === 'mate') out.mate = value;
    } else if (key === 'pv') break;
  }
  for (const step of parts.slice(i + 1)) {
    const joint = /^\(([^,()]+),([^,()]+)\)$/.exec(step);
    if (!joint) break;
    out.pv.push([joint[1], joint[2]]);
  }
  return out.pv.length ? out : null;
}

/**
 * The joint lines as `board`'s lines, scored from White's side of it, where
 * the searching team's player is `turn`. Lines that start with the same move
 * there are one line, the best of them; a line that passes there first (the
 * team waits on that board) is left out, and `waits` says the best line does.
 */
export function boardLines(joints: JointLine[], board: 0 | 1, turn: 'white' | 'black', limit: number): { lines: EngineLine[]; waits: boolean } {
  const ranked = joints.slice().sort((a, b) => a.multipv - b.multipv);
  const seen = new Set<string>();
  const lines: EngineLine[] = [];
  for (const joint of ranked) {
    const first = joint.pv[0][board];
    if (first === 'pass' || seen.has(first)) continue;
    seen.add(first);
    const line: EngineLine = { multipv: lines.length + 1, depth: joint.depth, pv: joint.pv.map((step) => step[board]).filter((move) => move !== 'pass') };
    if (joint.mate !== undefined) line.mate = turn === 'white' ? joint.mate : -joint.mate;
    else if (joint.cp !== undefined) {
      const team = chanceOf(joint.cp);
      line.cp = lichessCp(turn === 'white' ? team : 1 - team);
    }
    lines.push(line);
    if (lines.length === limit) break;
  }
  return { lines, waits: ranked.length > 0 && ranked[0].pv[0][board] === 'pass' };
}

interface Job {
  seat: Seat;
  millis: number;
  lines: number;
  /** The shown board's analysis; otherwise a background job. */
  main: boolean;
  /** Practice's short search: its result is not the analysis's. */
  short: boolean;
  settle?: (result: EngineResult | null) => void;
}

interface Running {
  job: Job;
  /** `ready`: options sent, waiting for `readyok`; `go`: searching. */
  phase: 'ready' | 'go';
  started: number;
  joints: Map<number, JointLine>;
  superseded: boolean;
  dropped: boolean;
}

export class HivemindEngine {
  private worker: Worker | null = null;
  private loading: Promise<void> | null = null;
  private status: EngineStatus = { kind: 'off' };
  private main: Job | null = null;
  private background: Job[] = [];
  private running: Running | null = null;
  private sent = new Map<string, string>();
  private allowed = false;
  private booted: (() => void) | null = null;
  private bootFailed: ((error: Error) => void) | null = null;
  /** The browser ran out of memory for the engine: the next start asks for the least. */
  private lean = false;

  constructor(
    private readonly onStatus: (status: EngineStatus) => void,
    /** Every report: the analysis while it runs, background searches when they end. */
    private readonly onResult: (result: EngineResult) => void,
  ) {}

  private setStatus(status: EngineStatus) {
    this.status = status;
    this.onStatus(status);
  }

  /** Whether the first download waits for the player: a phone, a tablet or a data-saving connection, before the files are cached. */
  private mustAsk(): boolean {
    if (this.allowed) return false;
    try { if (localStorage.getItem(LOADED_KEY)) return false; } catch { /* Ask. */ }
    const connection = (navigator as Navigator & { connection?: { saveData?: boolean; type?: string } }).connection;
    return !!connection?.saveData || connection?.type === 'cellular' || matchMedia('(pointer: coarse)').matches;
  }

  /** The player asked for the engine: download it now. */
  allow() {
    this.allowed = true;
    void this.load().catch(() => undefined);
  }

  /** Downloads (once) and starts the engine; later calls share the same start. */
  load(): Promise<void> {
    if (!this.loading && this.mustAsk()) {
      if (this.status.kind !== 'ask') this.setStatus({ kind: 'ask', megabytes: DOWNLOAD_MB });
      return Promise.reject(new Error('waiting for the player'));
    }
    this.loading ??= this.boot().catch((e: unknown) => {
      if (this.status.kind !== 'failed') this.fail(e instanceof Error ? e.message : String(e));
      throw e;
    });
    this.loading.catch(() => undefined);
    return this.loading;
  }

  /**
   * Network copies: one per search thread where the computer has the cores
   * and the memory, else two or one. Safari and Firefox do not say how much
   * memory a device has: a phone or a tablet is then taken to have less than
   * 8 GB, a computer to have it.
   */
  private copies(): number {
    if (this.lean) return 1;
    const cores = navigator.hardwareConcurrency || 2;
    const memory = (navigator as Navigator & { deviceMemory?: number }).deviceMemory ?? (matchMedia('(pointer: coarse)').matches ? 4 : 8);
    return Math.max(1, Math.min(memory >= 8 ? 4 : 2, cores - 1));
  }

  private async boot() {
    if (typeof SharedArrayBuffer === 'undefined' || globalThis.crossOriginIsolated !== true)
      throw new Error('This browser blocks the shared memory the engine needs. Reload the page, or try another browser.');
    this.setStatus({ kind: 'loading', text: 'Loading Hivemind 3…' });
    const worker = new Worker(new URL('./hivemind.worker.ts', import.meta.url), { type: 'module' });
    this.worker = worker;
    worker.onmessage = (event: MessageEvent<HivemindReply>) => { if (this.worker === worker) this.heard(event.data); };
    worker.onerror = (e) => { if (this.worker === worker) this.fail(e.message || 'Hivemind 3 stopped.'); };
    const up = new Promise<void>((resolve, reject) => { this.booted = resolve; this.bootFailed = reject; });
    this.post({ type: 'start', copies: this.copies() });
    await up;
    this.sent = new Map();
    this.uci('uci');
    for (const [name, value] of OPTIONS) this.setOption(name, value);
    try { localStorage.setItem(LOADED_KEY, '1'); } catch { /* Asked again next visit. */ }
    void globalThis.caches?.delete(RETIRED_CACHE).catch(() => undefined);
    this.setStatus({ kind: 'ready' });
    this.next();
  }

  private post(request: HivemindRequest) { this.worker?.postMessage(request); }
  private uci(line: string) { this.post({ type: 'uci', line }); }

  private setOption(name: string, value: string) {
    if (this.sent.get(name) === value) return;
    this.sent.set(name, value);
    this.uci(`setoption name ${name} value ${value}`);
  }

  private heard(reply: HivemindReply) {
    if (reply.type === 'status') { if (this.status.kind === 'loading') this.setStatus({ kind: 'loading', text: reply.text, fraction: reply.fraction }); }
    else if (reply.type === 'ready') this.booted?.();
    else if (reply.type === 'failed') this.fail(reply.text);
    else if (reply.error) { if (FATAL_STDERR.test(reply.text)) this.fail(isOutOfMemory(reply.text) ? reply.text : 'Hivemind 3 stopped.'); }
    else this.received(reply.text);
  }

  /** Drops the engine: its worker ends, the running job is lost, and the next load starts a new one. */
  private fail(text: string) {
    const failed = this.bootFailed;
    this.shutdown();
    if (isOutOfMemory(text)) {
      this.lean = true;
      text = OUT_OF_MEMORY;
    }
    this.setStatus({ kind: 'failed', text });
    failed?.(new Error(text));
  }

  private shutdown() {
    this.worker?.terminate();
    this.worker = null;
    this.loading = null;
    this.booted = this.bootFailed = null;
    const running = this.running;
    this.running = null;
    if (running && !running.dropped) running.job.settle?.(null);
  }

  /** Searches `seat` from now on, before any background job; a search in progress is stopped first. */
  analyse(seat: Seat, settings: SearchSettings) {
    this.main = { seat, main: true, lines: settings.multiPv, millis: settings.short ? PRACTICE_SECONDS * 1000 : settings.searchMs, short: !!settings.short };
    if (this.running) this.supersede();
    else this.next();
  }

  /** Stops the analysis and forgets it; background jobs carry on. */
  stop() {
    this.main = null;
    if (this.running?.job.main) this.supersede();
  }

  /** Searches `seat` after the analysis, for `millis`; null when cancelled or failed. */
  search(seat: Seat, millis: number, lines: number): Promise<EngineResult | null> {
    return new Promise((settle) => {
      this.background.push({ seat, millis, lines, main: false, short: false, settle });
      if (!this.running) this.next();
    });
  }

  /** Drops every background job, the running one included. */
  cancelBackground() {
    for (const job of this.background) job.settle?.(null);
    this.background = [];
    if (this.running && !this.running.job.main && !this.running.dropped) {
      this.running.dropped = true;
      this.running.job.settle?.(null);
      this.supersede();
    }
  }

  /** Stops the running job; the next one starts once it has ended. */
  private supersede() {
    const running = this.running;
    if (!running || running.superseded) return;
    running.superseded = true;
    if (running.phase === 'go') this.uci('stop');
  }

  private next() {
    if (this.running || !this.worker || this.status.kind !== 'ready') return;
    const job = this.main ?? this.background.shift();
    if (!job) return;
    if (job === this.main) this.main = null;
    this.running = { job, phase: 'ready', started: performance.now(), joints: new Map(), superseded: false, dropped: false };
    // The search tree is one team's; another team's search starts afresh.
    const team = teamOf(job.seat);
    if (this.sent.get('Team') !== team) this.uci('ucinewgame');
    this.setOption('Team', team);
    this.setOption('RequireMoveOn', job.seat.solo ? 'A' : 'none');
    // `readyok` comes after whatever the last search still had to say.
    this.uci('isready');
  }

  private received(line: string) {
    const running = this.running;
    if (!running) return;
    if (running.phase === 'ready') {
      if (line !== 'readyok') return;
      if (running.superseded) { this.finish(running); return; }
      running.phase = 'go';
      running.started = performance.now();
      this.uci(`position fen ${running.job.seat.fens[0]}|${running.job.seat.fens[1]}`);
      this.uci(`go movetime ${running.job.millis}`);
      return;
    }
    if (line.startsWith('bestmove')) {
      // Not to think on: the next question, or nothing, comes next.
      this.uci('stop');
      this.finish(running, true);
      return;
    }
    if (running.superseded) return;
    const joint = readJoint(line);
    if (!joint) return;
    // A deeper report replaces the lines of the one before.
    if (joint.multipv === 1) running.joints = new Map();
    running.joints.set(joint.multipv, joint);
    if (running.job.main) this.publish(running, false);
  }

  /** Reports the search for its seat, and for the partner's seat when the same team is to move there. */
  private publish(running: Running, done: boolean): EngineResult | null {
    const { job } = running;
    const { seat } = job;
    const joints = [...running.joints.values()];
    const result = this.result(running, joints, seat, done);
    if (result) this.onResult(result);
    // Only the analysis: a background search was asked for one seat, with its own number of lines.
    if (job.main && !seat.solo) {
      const partner: Seat = { fens: seat.fens, board: seat.board === 0 ? 1 : 0 };
      if (teamOf(partner) === teamOf(seat)) {
        const other = this.result(running, joints, partner, done);
        if (other) this.onResult(other);
      }
    }
    return result;
  }

  private result(running: Running, joints: JointLine[], seat: Seat, done: boolean): EngineResult | null {
    const { job } = running;
    const fen = seat.fens[seat.board];
    const { lines, waits } = boardLines(joints, seat.board, turnOf(fen), job.lines);
    if (!lines.length) return null;
    const top = joints.reduce((a, b) => (b.multipv < a.multipv ? b : a));
    return {
      key: seatKey(seat), seat, fen, depth: top.depth, millis: performance.now() - running.started,
      lines, done, complete: done && !job.short, budget: job.millis, multiPv: job.lines,
      info: `Depth ${top.depth} · ${top.nps} n/s`,
      waits,
    };
  }

  private finish(running: Running, searched = false) {
    this.running = null;
    const { job } = running;
    if (running.dropped) { /* Settled when it was cancelled. */ }
    else if (running.superseded) {
      // Stopped for the analysis: a background job runs again later.
      if (!job.main) this.background.unshift(job);
    } else if (searched) {
      // Published whether or not anyone waits for it: the analysis has no `settle`.
      const result = this.publish(running, true);
      job.settle?.(result);
    }
    this.next();
  }
}
