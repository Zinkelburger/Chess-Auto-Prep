/**
 * The engine panel of lichess.org/analysis: switch, evaluation, engine and
 * depth, "Show threat", the gear, a progress bar, and the engine lines.
 * Hovering a line shows its first move on the board; hovering a move in it
 * shows a small board of that position (the wheel steps along the line);
 * pressing a move plays the line up to it. When the engine waits for the
 * player (a phone's first download) or has failed, one button starts it.
 * Screen readers hear the evaluation once a search ends, not every update.
 * By keyboard each line is one Tab stop: the arrows go along it and between
 * lines, a focused move shows its board as hovering does, and Enter plays
 * the line to it; the focus stays put while the engine redraws the lines.
 * HypeBeast and Hivemind 3 on the bughouse board and Stockfish on the PGN page all use it;
 * the small board shows the hands where the page has places for them.
 */
import { Chessground } from '@lichess-org/chessground';
import type { Api } from '@lichess-org/chessground/api';
import type { Key } from '@lichess-org/chessground/types';
import type { Material } from 'chessops/setup';
import type { Color, Role } from 'chessops/types';
import { boardScore, type EngineLine } from './engine';
import { el } from './moves';
import type { LineMove } from './variation-tree';
import { pieceSrc } from './board';
import { keepFocus } from './focus';

const PV_MOVES = 16;
const HAND_ROLES: Role[] = ['pawn', 'knight', 'bishop', 'rook', 'queen'];

/** What the panel shows of an engine: the bughouse board's reports every kind, the PGN page's loading, ready and failed. */
export type CevalStatus =
  | { kind: 'off' }
  /** Waits for the player before downloading `megabytes` (phones and data saving). */
  | { kind: 'ask'; megabytes: number }
  /** `fraction` of the download, while downloading. */
  | { kind: 'loading'; text: string; fraction?: number }
  | { kind: 'ready'; threads?: number }
  | { kind: 'failed'; text: string };

/** A search's report as the panel shows it. */
export interface CevalResult {
  lines: EngineLine[];
  /** Time since the search started. */
  millis: number;
  done: boolean;
  /** "Depth 21 · 640 kn/s", under the engine name. */
  info: string;
}

export interface CevalOptions {
  engineName: string;
  /** A line's moves with SAN and the position after each, by the board's rules. */
  playLine(fen: string, ucis: string[], limit?: number): LineMove[];
  /** The evaluation's tooltip once the search has finished. */
  doneTitle?: string;
  /** The hands of a position, shown around the small board of a hovered move. */
  hands?(fen: string): Material | undefined;
  /** Keep the lines' rows, blank, while there are no lines (off, waiting, starting), so nothing under them moves. */
  reserveRows?: boolean;
}

export interface CevalState {
  enabled: boolean;
  /** The engine's name as shown, when the page names more than the engine (the board searched). */
  title?: string;
  /** The position searched: the current one, or with the other side to move in threat mode. */
  fen: string;
  ply: number;
  multiPv: number;
  infinite: boolean;
  /** The search time, for the progress bar. */
  searchMs: number;
  result: CevalResult | undefined;
  status: CevalStatus;
  threat: boolean;
  /** The current side is in check: no threat to show. */
  inCheck: boolean;
  /** Checkmate or stalemate on the board. */
  over: string | null;
  /** Why there is nothing to search: the editor's position is not legal yet. */
  unplayable?: string | null;
  orientation: Color;
  /**
   * What the evaluation measures, named before the depth: `board`, this board
   * alone; `team`, this board plus what the line's captures are worth on the
   * partner board (and, when the line says, the board's own share). Hivemind 3's
   * percentages: `teamChance`, the chance that White here and their partner win;
   * `chance`, the same with the partner board not shown. Unset: no name.
   */
  scoreKind?: 'board' | 'team' | 'teamChance' | 'chance';
}

export interface CevalHooks {
  /** A line's first move is hovered (null when the pointer leaves). */
  hover(uci: string | null): void;
  /** Plays a line up to and including move `upTo`. */
  play(pv: string[], upTo: number): void;
  /** Downloads the engine, or tries again after a failure. */
  start(): void;
}

/** A line's score: pawns, or the winning chance as a percentage where the engine gives one (Hivemind 3); a line without one (a bughouse move HypeBeast did not score) shows a dash. */
export function formatEval(line: Pick<EngineLine, 'cp' | 'mate' | 'win'>): string {
  if (line.mate !== undefined) return `#${line.mate}`;
  if (line.win !== undefined) return `${Math.round(line.win * 100)}%`;
  if (line.cp === undefined) return '—';
  const pawns = line.cp / 100;
  return `${pawns > 0 ? '+' : ''}${pawns.toFixed(1)}`;
}

const TEAM_TITLE = 'Every score is from White’s side of this board. White’s team: this board plus what the line’s captures are worth on the partner board, where the partner plays Black. This board: this board alone, along the same line.';
const TEAM_CHANCE_TITLE = 'Hivemind 3’s estimate of the chance that White on this board and their partner, Black on the partner board, win the game. 50% is level.';
const CHANCE_TITLE = 'Hivemind 3’s estimate of White’s chance to win, with the partner board, which is not shown, at the starting position. 50% is level.';
const BOARD_TITLE = 'From White’s side, this board alone: no partner board is shown, so captures are worth only what they change here.';

/** "White’s team · this board +0.3" or "This board only", named before the depth; empty when the page does not name its scores. Scores are from White’s side of the board searched. */
export function scoreName(kind: CevalState['scoreKind'], line: EngineLine | undefined): string {
  if (kind === 'board') return 'This board only';
  if (kind === 'teamChance') return 'White’s team';
  if (kind === 'chance') return 'White to win';
  if (kind !== 'team') return '';
  const board = line && line.mate === undefined ? boardScore(line) : undefined;
  return board === undefined ? 'White’s team' : `White’s team · this board ${formatEval({ cp: board })}`;
}

export class CevalView {
  private mini: Api | null = null;
  private hovered: { fen: string; moves: LineMove[]; index: number } | null = null;
  private state: CevalState | null = null;
  private spoken = '';

  constructor(
    private readonly els: {
      header: HTMLElement; pearl: HTMLElement; name: HTMLElement; info: HTMLElement; bar: HTMLElement; threat: HTMLButtonElement;
      pvs: HTMLElement; board: HTMLElement; switch: HTMLInputElement; action: HTMLButtonElement; live: HTMLElement;
    },
    hooks: CevalHooks,
    private readonly options: CevalOptions,
  ) {
    const { pvs } = els;
    els.action.onclick = () => hooks.start();
    pvs.addEventListener('mouseover', (e) => {
      const target = e.target as HTMLElement;
      const row = target.closest<HTMLElement>('.ch-pv');
      hooks.hover(row?.dataset.uci ?? null);
      const move = target.closest<HTMLElement>('.ch-pv-move');
      if (move && row) this.showBoard(row, Number(move.dataset.index));
    });
    pvs.addEventListener('mouseleave', () => { hooks.hover(null); this.hideBoard(); });
    // The keyboard sees what the pointer sees: a focused move shows its board.
    pvs.addEventListener('focusin', (e) => {
      const move = (e.target as HTMLElement).closest<HTMLElement>('.ch-pv-move');
      const row = move?.closest<HTMLElement>('.ch-pv');
      if (!move || !row) return;
      hooks.hover(row.dataset.uci ?? null);
      this.showBoard(row, Number(move.dataset.index));
    });
    pvs.addEventListener('focusout', (e) => {
      if (pvs.contains(e.relatedTarget as Node | null)) return;
      hooks.hover(null);
      this.hideBoard();
    });
    pvs.addEventListener('keydown', (e) => this.lineKey(e));
    pvs.addEventListener('wheel', (e) => {
      if (!this.hovered) return;
      e.preventDefault();
      const index = Math.max(0, Math.min(this.hovered.moves.length - 1, this.hovered.index + (e.deltaY > 0 ? 1 : -1)));
      this.drawBoard(this.hovered.moves, index);
    }, { passive: false });
    const pick = (e: Event) => {
      const move = (e.target as HTMLElement).closest<HTMLElement>('.ch-pv-move');
      const row = move?.closest<HTMLElement>('.ch-pv');
      if (!move || !row || this.state?.threat) return;
      this.hideBoard();
      hooks.play(row.dataset.pv!.split(' '), Number(move.dataset.index));
    };
    // On press, as lila does: the rows are redrawn with every engine update, so a
    // release can land on a new row and a click would be lost. Keys still click.
    // A finger plays on its tap, not on touching down: a touch may be the start of a scroll.
    let touched = false;
    pvs.addEventListener('pointerdown', (e) => {
      touched = e.pointerType === 'touch';
      if (e.button === 0 && !touched) { e.preventDefault(); pick(e); }
    });
    pvs.addEventListener('click', (e) => { if (e.detail === 0 || touched) pick(e); });
  }

  render(state: CevalState) {
    keepFocus(this.els.pvs, () => this.draw(state));
  }

  /** ←/→ along a line, ↑/↓ to the same move of the line above or below, Home/End to its ends. */
  private lineKey(e: KeyboardEvent) {
    const move = (e.target as HTMLElement).closest<HTMLElement>('.ch-pv-move');
    if (!move || e.ctrlKey || e.metaKey || e.altKey) return;
    const row = move.closest<HTMLElement>('.ch-pv')!;
    const moves = (r: Element | null) => [...(r?.querySelectorAll<HTMLElement>('.ch-pv-move') ?? [])];
    const here = moves(row), i = here.indexOf(move);
    const rows = [...this.els.pvs.querySelectorAll('.ch-pv')], r = rows.indexOf(row);
    const at = (list: HTMLElement[], n: number) => list[Math.max(0, Math.min(list.length - 1, n))];
    const steps: Record<string, () => HTMLElement | undefined> = {
      ArrowLeft: () => at(here, i - 1), ArrowRight: () => at(here, i + 1), Home: () => here[0], End: () => here.at(-1),
      ArrowUp: () => at(moves(rows[r - 1] ?? null), i), ArrowDown: () => at(moves(rows[r + 1] ?? null), i),
    };
    const to = steps[e.key]?.();
    if (!(e.key in steps)) return;
    e.preventDefault();
    e.stopPropagation();
    to?.focus();
  }

  private draw(state: CevalState) {
    this.state = state;
    const { header, pearl, name, info, bar, threat, pvs, switch: toggle, action } = this.els;
    toggle.checked = state.enabled;
    header.classList.toggle('off', !state.enabled);
    header.classList.toggle('ch-threat-mode', state.threat);
    threat.hidden = !state.enabled || state.inCheck || !!state.over || !!state.unplayable;
    threat.setAttribute('aria-pressed', String(state.threat));
    const { engineName } = this.options;
    name.textContent = state.threat ? 'Show threat' : state.title ?? engineName;
    // The running engine's thread count, for the browser test: the gear's label changes before the restart.
    if (state.status.kind === 'ready' && state.status.threads !== undefined) name.dataset.threads = String(state.status.threads); else delete name.dataset.threads;
    info.classList.remove('ch-failed');
    info.title = '';
    action.hidden = true;
    header.classList.remove('ch-waiting');
    pvs.replaceChildren();
    bar.style.width = '0';
    bar.classList.toggle('threat', state.threat);
    const blank = () => { if (this.options.reserveRows) for (let i = 0; i < state.multiPv; i++) pvs.append(this.row(state, undefined)); };
    if (state.over) { pearl.textContent = state.over === 'Checkmate' ? '#' : '½'; info.textContent = state.over; this.hideBoard(); blank(); return; }
    // "press L" is no help on a phone or a tablet.
    if (!state.enabled) { pearl.textContent = ''; info.textContent = matchMedia('(any-pointer: fine)').matches ? 'Off · press L to turn on' : 'Off'; this.hideBoard(); blank(); return; }
    if (state.unplayable) { pearl.textContent = ''; info.textContent = state.unplayable; this.hideBoard(); blank(); return; }
    if (!state.result) this.hideBoard();
    const result = state.result;
    const status = state.status;
    if (!result) {
      const waiting = status.kind === 'ask' || status.kind === 'failed';
      header.classList.toggle('ch-waiting', waiting);
      if (waiting) pearl.textContent = '';
      else pearl.innerHTML = '<span class="ch-spinner" aria-hidden="true"></span>';
      if (status.kind === 'ask') {
        info.textContent = `Runs in this browser · ${status.megabytes} MB, once`;
        action.textContent = 'Download';
        action.hidden = false;
      } else if (status.kind === 'failed') {
        info.textContent = status.text;
        info.classList.add('ch-failed');
        action.textContent = 'Try again';
        action.hidden = false;
      } else if (status.kind === 'loading') {
        info.textContent = status.text;
        if (status.fraction !== undefined) bar.style.width = `${Math.round(100 * status.fraction)}%`;
      } else info.textContent = 'Calculating…';
      blank();
      return;
    }
    pearl.textContent = formatEval(result.lines[0]);
    if (this.options.doneTitle !== undefined) pearl.title = result.done ? this.options.doneTitle : '';
    const named = scoreName(state.scoreKind, result.lines[0]);
    info.textContent = named ? `${named} · ${result.info}` : result.info;
    info.title = { team: TEAM_TITLE, board: BOARD_TITLE, teamChance: TEAM_CHANCE_TITLE, chance: CHANCE_TITLE, none: '' }[state.scoreKind ?? 'none'];
    if (result.done && !state.threat) this.speak(state.fen, result);
    const progress = result.millis / state.searchMs;
    bar.style.width = `${result.done || state.infinite ? 100 : Math.min(100, 100 * progress)}%`;
    for (let i = 0; i < state.multiPv; i++) pvs.append(this.row(state, result.lines[i]));
    // The board stays while the pointer is on a line of this position; engine updates redraw the rows under it.
    if (this.hovered && this.hovered.fen !== state.fen) this.hideBoard();
  }

  /** Tells a screen reader the finished evaluation and best move, once per result. */
  private speak(fen: string, result: CevalResult) {
    const best = result.lines[0];
    const san = this.options.playLine(fen, best.pv, 1)[0]?.san;
    const text = `Evaluation ${formatEval(best)} from White’s side${san ? `, best move ${san}` : ''}`;
    if (text === this.spoken) return;
    this.spoken = text;
    this.els.live.textContent = text;
  }

  private row(state: CevalState, line: EngineLine | undefined): HTMLElement {
    const row = el('div', 'ch-pv');
    if (!line) { row.append(el('strong', '', '')); return row; }
    row.dataset.uci = line.pv[0];
    row.dataset.pv = line.pv.join(' ');
    row.classList.toggle('ch-pv-threat', state.threat);
    const score = el('strong', '', formatEval(line));
    const board = state.scoreKind === 'team' && line.mate === undefined ? boardScore(line) : undefined;
    if (board !== undefined) score.title = `White’s team ${formatEval(line)} · this board ${formatEval({ cp: board })}`;
    row.append(score);
    let ply = state.ply + (state.threat ? 1 : 0);
    this.options.playLine(state.fen, line.pv, PV_MOVES).forEach((move, i) => {
      ply++;
      const white = ply % 2 === 1;
      if (white || i === 0) row.append(el('span', 'ch-pv-num', `${Math.floor((ply + 1) / 2)}.${white ? '' : '..'}`));
      const b = el('button', 'ch-pv-move', move.san) as HTMLButtonElement;
      b.type = 'button';
      b.dataset.index = String(i);
      b.dataset.focus = `pv-${line.multipv}-${i}`;
      // One Tab stop per line; the arrows go along it.
      b.tabIndex = state.threat || i > 0 ? -1 : 0;
      row.append(b);
    });
    return row;
  }

  private showBoard(row: HTMLElement, index: number) {
    if (!this.state) return;
    const moves = this.options.playLine(this.state.fen, row.dataset.pv!.split(' '), PV_MOVES);
    if (!moves[index]) return;
    const box = this.els.board;
    box.hidden = false;
    const rows = this.els.pvs.getBoundingClientRect(), parent = box.offsetParent?.getBoundingClientRect();
    if (parent) box.style.top = `${rows.bottom - parent.top + 4}px`;
    this.drawBoard(moves, index);
  }

  private drawBoard(moves: LineMove[], index: number) {
    const move = moves[index];
    this.hovered = { fen: this.state!.fen, moves, index };
    const box = this.els.board;
    box.hidden = false;
    const orientation = this.state!.orientation;
    const lastMove = (move.uci[1] === '@' ? [move.uci.slice(2, 4)] : [move.uci.slice(0, 2), move.uci.slice(2, 4)]) as Key[];
    if (!this.mini) {
      const host = box.querySelector<HTMLElement>('.ch-pv-board-cg')!;
      this.mini = Chessground(host, { viewOnly: true, coordinates: false, animation: { enabled: false }, drawable: { enabled: false, visible: false } });
    }
    this.mini.set({ fen: move.fen.split(' ')[0].replace(/\[.*$/, ''), orientation, lastMove });
    this.mini.redrawAll();
    const white = box.querySelector<HTMLElement>('.ch-pv-hand-white'), black = box.querySelector<HTMLElement>('.ch-pv-hand-black');
    if (this.options.hands && white && black) {
      const hands = this.options.hands(move.fen);
      for (const [side, hand] of [['white', white], ['black', black]] as const) {
        hand.replaceChildren(...HAND_ROLES.flatMap((role) => {
          const n = hands?.[side][role] ?? 0;
          if (!n) return [];
          const span = el('span', 'ch-pv-hand-piece');
          const img = document.createElement('img');
          img.src = pieceSrc(side, role);
          img.alt = '';
          span.append(img);
          if (n > 1) span.append(el('em', '', String(n)));
          return [span];
        }));
      }
    }
    box.classList.toggle('ch-pv-board-flipped', orientation === 'black');
    box.setAttribute('aria-label', `After ${move.san}`);
  }

  private hideBoard() {
    this.hovered = null;
    this.els.board.hidden = true;
  }
}
