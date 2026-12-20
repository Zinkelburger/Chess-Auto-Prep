/**
 * A piece carried by a finger. A fingertip covers the piece it drags and the
 * square it is over, so once a finger has moved with a piece the piece is
 * drawn twice its size, standing on the fingertip, and a disc marks the
 * square under the finger when the piece may land there (the Lichess app's
 * drag). The square under the finger is the one played, as chessground
 * decides it. A tap lifts nothing, and a mouse drag stays as chessground
 * draws it.
 *
 * The lift is CSS on `.finger-drag piece.dragging` (bughouse-board.css), on
 * top of the `transform` chessground writes for the piece every frame.
 */
import type { Api } from '@lichess-org/chessground/api';
import type { Key, Piece } from '@lichess-org/chessground/types';

/** A finger that has moved this far is dragging, not tapping. */
const LIFT_PX = 8;

export interface CarryOptions {
  /** Where a piece from outside the board (a reserve) may be dropped; null, or left out, for wherever the board takes it. */
  drops?: (piece: Piece) => Key[] | null;
}

/** Whether the piece being dragged may land on `key`, as the board's own rules have it. */
function mayLand(cg: Api, key: Key, options: CarryOptions): boolean {
  const cur = cg.state.draggable.current;
  if (!cur || key === cur.orig) return false;
  if (cur.newPiece) {
    const squares = options.drops?.(cur.piece);
    return squares ? squares.includes(key) : cur.force || !cg.state.pieces.has(key);
  }
  if (cg.state.movable.free) return true;
  return !!cg.state.movable.dests?.get(cur.orig)?.includes(key);
}

/** Follows finger drags on `cg`, whose wrap is `wrap`; call it once, after the board is made. */
export function carryByFinger(cg: Api, wrap: HTMLElement, options: CarryOptions = {}): void {
  const target = document.createElement('div');
  target.className = 'finger-target';
  target.hidden = true;
  target.setAttribute('aria-hidden', 'true');

  const putDown = () => {
    wrap.classList.remove('finger-drag');
    target.hidden = true;
  };
  const follow = (e: TouchEvent) => {
    const cur = cg.state.draggable.current;
    const touch = e.touches[0];
    if (!cur || !touch || e.touches.length > 1) { putDown(); return; }
    if (!wrap.classList.contains('finger-drag')) {
      if (Math.hypot(touch.clientX - cur.origPos[0], touch.clientY - cur.origPos[1]) < LIFT_PX) return;
      wrap.classList.add('finger-drag');
    }
    const key = cg.getKeyAtDomPos([touch.clientX, touch.clientY]);
    target.hidden = !key || !mayLand(cg, key, options);
    if (target.hidden) return;
    // The board's own element is made again when the board is resized.
    const board = cg.state.dom.elements.board;
    if (target.parentElement !== board) board.append(target);
    const file = key!.charCodeAt(0) - 97;
    const rank = Number(key![1]) - 1;
    const white = cg.state.orientation === 'white';
    target.style.left = `${(white ? file : 7 - file) * 12.5}%`;
    target.style.top = `${(white ? 7 - rank : rank) * 12.5}%`;
  };
  // After chessground's own listeners, which were added when the board was made.
  document.addEventListener('touchmove', follow, { passive: true });
  for (const type of ['touchend', 'touchcancel'] as const) document.addEventListener(type, putDown, { passive: true });
}
