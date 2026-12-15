/**
 * What the analysis pages ask of an engine and what it reports. Hivemind 3
 * (hivemind.ts) searches the bughouse board and the Bughouse Games page; the
 * PGN page's Stockfish reports the same `EngineLine`.
 */

/** One principal variation, scored from White's side of the board searched. */
export interface EngineLine {
  multipv: number;
  depth: number;
  cp?: number;
  mate?: number;
  pv: string[];
}

/** Both boards, board 1's FEN first, and the board searched (0 or 1); the side to move there plays. */
export interface Seat {
  fens: [string, string];
  board: 0 | 1;
  /** The other board is not in play (one board shown): a move is wanted on this one. */
  solo?: boolean;
}

export const seatKey = (seat: Seat) => `${seat.fens[0]} | ${seat.fens[1]} # ${seat.board}${seat.solo ? ' solo' : ''}`;

export interface EngineResult {
  key: string;
  seat: Seat;
  /** The board searched. */
  fen: string;
  depth: number;
  /** Time since the search started. */
  millis: number;
  lines: EngineLine[];
  /** The search ended by itself, at its time limit. */
  done: boolean;
  /** Searched to the analysis's own limit, not practice's short search. */
  complete: boolean;
  /** The search's time limit. */
  budget: number;
  /** The lines asked for; a search may find fewer. */
  multiPv: number;
  /** "Depth 6 · 44 n/s", under the engine name. */
  info: string;
  /** The team's best plan does not move on the board searched yet. */
  waits: boolean;
}

export interface SearchSettings {
  multiPv: number;
  searchMs: number;
  /** Practice's search: its own short time instead of `searchMs`. */
  short?: boolean;
}

export type EngineStatus =
  | { kind: 'off' }
  /** Waits for the player before downloading `megabytes` (phones and data saving). */
  | { kind: 'ask'; megabytes: number }
  /** `fraction` of the download, while downloading. */
  | { kind: 'loading'; text: string; fraction?: number }
  | { kind: 'ready' }
  | { kind: 'failed'; text: string };
