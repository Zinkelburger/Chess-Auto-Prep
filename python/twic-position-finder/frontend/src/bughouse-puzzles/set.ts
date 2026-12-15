/**
 * A puzzle set as served from /bughouse-puzzles/ (FICS games between people)
 * or /bughouse-puzzles/engine/ (HypeBeast's engine games): a small index with
 * one row per puzzle (enough to filter and count) and immutable,
 * content-hashed shards of 50 full records that load on demand. The
 * filtering, labels and deep-link parsing are pure so tests/puzzles.ts
 * covers them.
 */
import type { Difficulty, Puzzle, PuzzleKind } from './puzzle';

/** The two sets. Each keeps its own results, filter and place in the browser. */
export type SetName = 'human' | 'engine';
export interface SetInfo {
  base: string;
  label: string;
  storeKey: string;
  /** The "missed" filter's wording: who played the game. */
  missed: string;
}
export const SET_NAMES: SetName[] = ['human', 'engine'];
export const SETS: Record<SetName, SetInfo> = {
  human: { base: '/bughouse-puzzles', label: 'Human games', storeKey: 'bughouse-puzzles-v2', missed: 'Only ones the player missed' },
  engine: { base: '/bughouse-puzzles/engine', label: 'Engine games', storeKey: 'bughouse-puzzles-engine-v1', missed: 'Only ones the engine missed' },
};
/** Where the chosen set is remembered. */
export const SET_KEY = 'bughouse-puzzles-set';

/** The set an id belongs to: engine ids are `e` and six hex digits, FICS ids start with the game number. */
export function setOfId(id: string): SetName {
  return /^e[0-9a-f]{6}-/.test(id) ? 'engine' : 'human';
}

/** A saved set name made safe. */
export function normalizeSet(raw: unknown): SetName {
  return raw === 'engine' ? 'engine' : 'human';
}

/** The set to open: a deep link's, else the one chosen last. */
export function initialSet(linked: string | null, saved: unknown): SetName {
  return linked ? setOfId(linked) : normalizeSet(saved);
}

export interface IndexEntry {
  id: string;
  kind: PuzzleKind;
  /** Solver moves to mate; 0 for an advantage puzzle. */
  mate: number;
  /** Solver moves in the line. */
  moves: number;
  themes: string[];
  difficulty: Difficulty;
  side: 'w' | 'b';
  board: 'A' | 'B';
  /** Whether the player (or engine) found the line in the game. */
  found: boolean;
  shard: number;
}

export interface PuzzleIndex {
  version: 2;
  source: string;
  generated: string;
  count: number;
  shards: string[];
  puzzles: IndexEntry[];
}

export interface Shard { puzzles: Puzzle[] }

export type KindFilter = 'all' | PuzzleKind;
/** Solver moves in the line: '4' means four or more. */
export type LengthFilter = 'all' | '1' | '2' | '3' | '4';
export type DifficultyFilter = 'all' | Difficulty;

export interface Filter {
  kind: KindFilter;
  length: LengthFilter;
  difficulty: DifficultyFilter;
  theme: string | null;
  /** Only puzzles the player (or engine) missed in the game. */
  missed: boolean;
  /** The simple ones too (isSimple). */
  simple: boolean;
}

/** What a visitor starts with: every puzzle but the simple ones. */
export const DEFAULT_FILTER: Filter = { kind: 'all', length: 'all', difficulty: 'all', theme: null, missed: false, simple: false };
export const ALL_PUZZLES: Filter = { ...DEFAULT_FILTER, simple: true };
export const LENGTHS: LengthFilter[] = ['1', '2', '3', '4'];
export const DIFFICULTIES: Difficulty[] = [1, 2, 3];
export const DIFFICULTY_LABELS: Record<Difficulty, string> = { 1: 'Easy', 2: 'Medium', 3: 'Hard' };

/** One move, or a tactic that only takes pieces: no drop, fork, promotion or other idea in its themes. */
export function isSimple(entry: IndexEntry): boolean {
  return entry.moves === 1 || (entry.kind === 'advantage' && entry.themes.every((t) => t === 'crushing'));
}

function matches(entry: IndexEntry, f: Filter): boolean {
  if (!f.simple && isSimple(entry)) return false;
  if (f.kind !== 'all' && entry.kind !== f.kind) return false;
  if (f.length !== 'all' && (f.length === '4' ? entry.moves < 4 : entry.moves !== Number(f.length))) return false;
  if (f.difficulty !== 'all' && entry.difficulty !== f.difficulty) return false;
  if (f.theme && !entry.themes.includes(f.theme)) return false;
  if (f.missed && entry.found) return false;
  return true;
}

export function applyFilter(entries: IndexEntry[], f: Filter): IndexEntry[] {
  return entries.filter((e) => matches(e, f));
}

/** The puzzles to step through: the filter's, with a linked puzzle it hides first, so a link opens without changing the filter. */
export function puzzleList(entries: IndexEntry[], f: Filter, linked: string | null): IndexEntry[] {
  const list = applyFilter(entries, f);
  const hidden = linked && !list.some((e) => e.id === linked) ? entries.find((e) => e.id === linked) : undefined;
  return hidden ? [hidden, ...list] : list;
}

/** How many entries each value of one facet would leave, with the other facets as set. */
export function facetCounts<K extends keyof Filter>(entries: IndexEntry[], f: Filter, facet: K, values: Filter[K][]): Map<Filter[K], number> {
  const out = new Map<Filter[K], number>();
  for (const value of values) out.set(value, applyFilter(entries, { ...f, [facet]: value }).length);
  return out;
}

/** Every theme in the entries that pass the other facets, most common first. */
export function themeCounts(entries: IndexEntry[], f: Filter): [string, number][] {
  const counts = new Map<string, number>();
  for (const e of applyFilter(entries, { ...f, theme: null })) for (const t of e.themes) counts.set(t, (counts.get(t) ?? 0) + 1);
  return [...counts].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]));
}

/** The length chip's wording depends on which kinds are in view. */
export function lengthLabel(length: LengthFilter, kind: KindFilter): string {
  const n = length === '4' ? '4+' : length;
  if (kind === 'mate') return `Mate in ${n}`;
  return length === '1' ? '1 move' : `${n} moves`;
}

const THEME_LABELS: Record<string, string> = {
  mate: 'Mate',
  drop: 'Drop',
  dropMate: 'Drop mate',
  backRankMate: 'Back-rank mate',
  smotheredMate: 'Smothered mate',
  anastasiaMate: 'Anastasia’s mate',
  arabianMate: 'Arabian mate',
  bodenMate: 'Boden’s mate',
  doubleBishopMate: 'Double-bishop mate',
  hookMate: 'Hook mate',
  dovetailMate: 'Dovetail mate',
  killBoxMate: 'Kill-box mate',
  vukovicMate: 'Vukovic mate',
  queenRookEndgame: 'Queen and rook endgame',
  xRayAttack: 'X-ray attack',
  enPassant: 'En passant',
  hangingPiece: 'Hanging piece',
  trappedPiece: 'Trapped piece',
  doubleCheck: 'Double check',
  discoveredAttack: 'Discovered attack',
  queensideAttack: 'Queenside attack',
  kingsideAttack: 'Kingside attack',
  exposedKing: 'Exposed king',
  advancedPawn: 'Advanced pawn',
  oneMove: 'One move',
  veryLong: 'Very long',
  crushing: 'Crushing',
};

/** "backRankMate" → "Back rank mate", "mateIn3" → "Mate in 3"; overrides keep hyphens and apostrophes. */
export function themeLabel(theme: string): string {
  if (THEME_LABELS[theme]) return THEME_LABELS[theme];
  const m = /^mateIn(\d+)$/.exec(theme);
  if (m) return `Mate in ${m[1]}`;
  const words = theme.replace(/([a-z])([A-Z0-9])/g, '$1 $2').replace(/([0-9])([A-Za-z])/g, '$1 $2').toLowerCase();
  return words.charAt(0).toUpperCase() + words.slice(1);
}

/**
 * The two lines shown once a puzzle is over: who played the game, where and
 * when ("Plotno (2061) – shadew (2047) · FICS 2017", no rating when it is 0),
 * then what the solver's side did there.
 */
export function gameLines(puzzle: Puzzle, set: SetName): [string, string] {
  const player = (name: string, elo: number) => (elo ? `${name} (${elo})` : name);
  const year = puzzle.date.slice(0, 4);
  const where = set === 'engine' ? `engine game ${year}` : `FICS ${year}`;
  const side = puzzle.fen.split(' ')[1] === 'b' ? 'Black' : 'White';
  const what = puzzle.found ? `${side} found it in the game.`
    : puzzle.played ? `In the game ${side} played ${puzzle.played}.` : `${side} missed it in the game.`;
  return [`${player(puzzle.white, puzzle.welo)} – ${player(puzzle.black, puzzle.belo)} · ${where}`, what];
}

const ID = /^[A-Za-z0-9][\w-]{0,63}$/;

/** `#3675501-B-113` → the puzzle id; null for anything else. */
export function parseHash(hash: string): string | null {
  const id = decodeURIComponent(hash.replace(/^#/, ''));
  return ID.test(id) ? id : null;
}

export function puzzleHash(id: string): string { return `#${encodeURIComponent(id)}`; }

/** A saved filter from storage or an older version, made safe. */
export function normalizeFilter(raw: unknown): Filter {
  const f = { ...DEFAULT_FILTER };
  if (!raw || typeof raw !== 'object') return f;
  const r = raw as Record<string, unknown>;
  if (r.kind === 'mate' || r.kind === 'advantage') f.kind = r.kind;
  if (typeof r.length === 'string' && (LENGTHS as string[]).includes(r.length)) f.length = r.length as LengthFilter;
  if (r.difficulty === 1 || r.difficulty === 2 || r.difficulty === 3) f.difficulty = r.difficulty;
  if (typeof r.theme === 'string' && ID.test(r.theme)) f.theme = r.theme;
  if (r.missed === true) f.missed = true;
  if (r.simple === true) f.simple = true;
  // One-move puzzles are simple ones: an older page's choice of them would leave nothing.
  else if (f.length === '1') f.length = 'all';
  return f;
}

function isIndex(value: unknown): value is PuzzleIndex {
  const v = value as PuzzleIndex;
  return !!v && v.version === 2 && Array.isArray(v.shards) && Array.isArray(v.puzzles);
}

/** Loads the index once and shards on demand; a shard fetched once is kept. */
export class PuzzleStore {
  private readonly shards = new Map<number, Promise<Shard>>();
  index: PuzzleIndex | null = null;

  constructor(private readonly base = '/bughouse-puzzles', private readonly fetchJson: (url: string) => Promise<unknown> = defaultFetch) {}

  async loadIndex(): Promise<PuzzleIndex> {
    const data = await this.fetchJson(`${this.base}/index.json`);
    if (!isIndex(data)) throw new Error('Unexpected puzzle index');
    this.index = data;
    return data;
  }

  shard(n: number): Promise<Shard> {
    const name = this.index?.shards[n];
    if (!name) return Promise.reject(new Error(`No shard ${n}`));
    let pending = this.shards.get(n);
    if (!pending) {
      pending = this.fetchJson(`${this.base}/${name}`).then((data) => {
        const s = data as Shard;
        if (!s || !Array.isArray(s.puzzles)) throw new Error(`Bad shard ${name}`);
        return s;
      });
      // A failed load must not poison the cache; the next call retries.
      pending.catch(() => { if (this.shards.get(n) === pending) this.shards.delete(n); });
      this.shards.set(n, pending);
    }
    return pending;
  }

  async get(entry: IndexEntry): Promise<Puzzle> {
    const shard = await this.shard(entry.shard);
    const puzzle = shard.puzzles.find((p) => p.id === entry.id);
    if (!puzzle) throw new Error(`Puzzle ${entry.id} missing from its shard`);
    return puzzle;
  }

  /** Warm the shard a puzzle lives in; errors are ignored here and surface on `get`. */
  prefetch(entry: IndexEntry | undefined) {
    if (entry) this.shard(entry.shard).catch(() => {});
  }
}

async function defaultFetch(url: string): Promise<unknown> {
  const res = await fetch(url);
  if (!res.ok) throw new Error(`${res.status} for ${url}`);
  return res.json();
}
