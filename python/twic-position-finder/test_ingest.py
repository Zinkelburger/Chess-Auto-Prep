"""Ingesting an issue — one unreadable game must not cost the rest."""

import tempfile
import unittest
from pathlib import Path

from ingest import ingest_file
from models import get_db


def _game(white: str, *headers: str) -> str:
    tags = [
        '[Event "Test"]', f'[White "{white}"]', '[Black "B"]', '[Result "1-0"]',
        *headers,
    ]
    return "\n".join(tags) + "\n\n1. e4 e5 2. Nf3 1-0\n\n"


class IngestTests(unittest.TestCase):
    def _ingest(self, pgn: str) -> list[tuple[str, int]]:
        """Ingest [pgn]; return each stored game's White and position count."""
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "twic1675.pgn"
            path.write_text(pgn)
            ingest_file(Path(tmp) / "test.db", path)
            db = get_db(Path(tmp) / "test.db")
            try:
                return [tuple(r) for r in db.execute(
                    "SELECT g.white, COUNT(p.ply) FROM games g "
                    "LEFT JOIN positions p ON p.game_id = g.id "
                    "WHERE g.twic_number = 1675 GROUP BY g.id ORDER BY g.id"
                )]
            finally:
                db.close()

    def test_unknown_variant_is_skipped_and_later_games_are_kept(self):
        stored = self._ingest(
            _game("First") + _game("Zero", '[Variant "ZeroChess"]') + _game("Last"))
        self.assertEqual(stored, [("First", 4), ("Last", 4)])

    def test_broken_start_fen_is_skipped(self):
        stored = self._ingest(
            _game("Broken", '[SetUp "1"]', '[FEN "not a position"]') + _game("Last"))
        self.assertEqual(stored, [("Last", 4)])

    def test_chess960_is_still_ingested(self):
        fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        stored = self._ingest(
            _game("Fischer", '[Variant "Chess960"]', '[SetUp "1"]', f'[FEN "{fen}"]'))
        self.assertEqual(stored, [("Fischer", 4)])


if __name__ == "__main__":
    unittest.main()
