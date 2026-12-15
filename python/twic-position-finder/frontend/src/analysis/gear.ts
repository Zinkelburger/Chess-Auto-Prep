/**
 * The engine gear, as lila's (ui/lib/src/ceval/view/settings.ts): a panel
 * dropped over the engine lines with one slider per setting. Search time
 * runs from 2 s to ∞ (infinite analysis), lines from 1 to 5. The bughouse
 * board's search time stops at 5 minutes: Hivemind 3 decides within a time,
 * and it sets its own threads. The PGN page's Stockfish runs on one thread.
 */
import { SEARCH_TICKS, type Settings } from './settings';
import { el } from './moves';

export interface SearchHooks {
  searchSeconds(seconds: number): void;
  lines(n: number): void;
}

const seconds = (s: number) => (s === 0 ? '∞' : `${s}s`);

/** A named setting: its slider and value, with its one-line explanation on screen under them (DESIGN.md, Gear). */
const row = (id: string, label: string, note: string, control: HTMLElement, value?: HTMLElement) => {
  const r = el('div', 'ch-setting');
  const l = el('label', '', label) as HTMLLabelElement;
  l.htmlFor = id;
  r.append(l, control);
  if (value) r.append(value);
  const p = el('p', 'ch-setting-note', note);
  p.id = `${id}-note`;
  (control.matches('input') ? control : control.querySelector('input'))?.setAttribute('aria-describedby', p.id);
  r.append(p);
  return r;
};

const range = (id: string, max: number, min = 0) => {
  const input = document.createElement('input');
  input.type = 'range';
  input.className = 'ch-range';
  input.id = id;
  input.min = String(min);
  input.max = String(max);
  input.step = '1';
  return input;
};

/** Search time and Multiple lines. */
export class SearchGear {
  private readonly search: HTMLInputElement;
  private readonly searchValue: HTMLElement;
  private readonly lines: HTMLInputElement;
  private readonly linesValue: HTMLElement;

  constructor(private readonly box: HTMLElement, hooks: SearchHooks, engine = 'the engine', private readonly ticks = SEARCH_TICKS) {
    this.search = range('ch-set-search', ticks.length - 1);
    this.searchValue = el('span', 'ch-setting-value');
    // Lines and search time change at once, as on lila; they only restart the search.
    this.search.oninput = () => hooks.searchSeconds(ticks[Number(this.search.value)]);

    this.lines = range('ch-set-lines', 5, 1);
    this.linesValue = el('span', 'ch-setting-value');
    this.lines.oninput = () => hooks.lines(Number(this.lines.value));
    box.replaceChildren(
      row('ch-set-search', 'Search time', `How long ${engine} searches each new position.${ticks.includes(0) ? ' ∞ searches until you move on.' : ''}`, this.search, this.searchValue),
      row('ch-set-lines', 'Multiple lines', 'Engine lines shown, and their arrows on the board.', this.lines, this.linesValue),
    );
  }

  renderSearch(settings: Settings) {
    const { ticks } = this;
    const search = Math.max(0, ticks.indexOf(settings.searchSeconds));
    this.search.value = String(search);
    this.searchValue.textContent = seconds(ticks[search]);
    this.search.setAttribute('aria-valuetext', ticks[search] === 0 ? 'Infinite' : `${ticks[search]} seconds`);

    this.lines.value = String(settings.multiPv);
    this.linesValue.textContent = `${settings.multiPv} / 5`;
  }

  get open(): boolean { return !this.box.hidden; }
}
