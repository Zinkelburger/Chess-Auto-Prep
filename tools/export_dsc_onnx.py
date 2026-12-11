#!/usr/bin/env python3
"""Export DSC-23M-FEN to the ONNX file the app bundles.

DSC (https://huggingface.co/ChessDS, weights CC BY 4.0) is published as
safetensors weights for the `chessds-dsc` Python package (GPL-3.0-or-later).
The app runs its opponent models through ONNX Runtime, so this writes the
network as `assets/dsc_23m_fen.onnx`, the reference answers the Dart tests
compare against (`test/fixtures/dsc/reference_answers.json`) and the lock
file `tools/verify_dsc_model.py` checks (`tools/dsc_model.lock.json`).

The graph is the published network with three things fixed, none of which
changes a number it gives:

* one position at a time, as the app asks;
* no previous positions (`hist_count` 0), which is all the FEN model reads;
* the raw move logits only: the app masks the legal moves and takes the
  softmax itself, as it does for Maia, and never reads the WDL head.

And one that does, slightly: the weights are stored as 16-bit floats and
widened again when the file is loaded, which halves the file (45 MB, the
bundled Maia is stored the same way) and moves a move's share by at most
`MAX_DRIFT`. The arithmetic itself stays 32-bit. The export fails if the
file drifts further than that from the published model, and the lock file
records how far it did.

Run it in an environment of its own; nothing else in the repository needs
these packages:

    python3 -m venv venv && . venv/bin/activate
    pip install torch --index-url https://download.pytorch.org/whl/cpu
    pip install onnx onnxruntime \
        "git+https://github.com/ChessDS/chessds-dsc.git@v0.1.0"
    python3 tools/export_dsc_onnx.py

The weights are downloaded by the package, which checks their sha256.
"""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent
MODEL_ID = "dsc-23m-fen"
PACKAGE_TAG = "v0.1.0"
ASSET = Path("assets/dsc_23m_fen.onnx")
LOCK = Path("tools/dsc_model.lock.json")
ANSWERS = Path("test/fixtures/dsc/reference_answers.json")

# ONNX Runtime 1.15.1, which the `onnxruntime` Dart package ships, reads
# opsets up to 19 and IR versions up to 9.
OPSET = 17
IR_VERSION = 8

# The most a move's share may differ between the bundled file and the
# published model: two hundredths of a percentage point were measured.
MAX_DRIFT = 5e-4

# Weights smaller than this stay 32-bit: there is nothing to save.
SMALLEST_HALVED = 1024

# What the app always tells the network about the game: classical, FIDE
# ratings, over the board. These are the model's own defaults and the
# setting it was fine-tuned and measured on.
TIME_CONTROL = "classical"
RATING_SYSTEM = "fide"

# Positions the Dart encoder is checked on: both sides to move, every
# castling right, a legal and an illegal en-passant square, promotions with
# underpromotions for both colours, and a half-move clock that is not zero.
POSITIONS: tuple[tuple[str, int], ...] = (
    ("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", 1500),
    ("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", 2200),
    ("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", 2700),
    ("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1", 2200),
    ("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1", 2700),
    ("rnbqkbnr/ppp1p1pp/8/3pPp2/8/8/PPPP1PPP/RNBQKBNR w KQkq f6 0 3", 2500),
    ("rnbqkbnr/pppp1ppp/8/8/3Pp3/5N2/PPP1PPPP/RNBQKB1R b KQkq d3 0 3", 2500),
    ("r3k2r/1P6/8/8/8/8/8/R3K2R w KQkq - 0 1", 2400),
    ("r3k2r/8/8/8/8/8/1p6/R3K2R b KQkq - 0 1", 2400),
    ("r1bq1rk1/pp2bppp/2n1pn2/2pp4/3P1B2/2PBPN2/PP1N1PPP/R2QK2R w KQ - 4 8", 2600),
    ("r3k2r/pppq1ppp/2npbn2/4p3/4P3/2NPBN2/PPPQ1PPP/R3K2R b Kq - 6 9", 2300),
    ("8/8/8/8/P7/3k4/8/4K3 b - - 0 2", 2200),
    ("8/5pk1/6p1/8/3R4/6P1/r4PK1/8 w - - 37 61", 2650),
)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def entry(root: Path, path: Path) -> dict[str, Any]:
    full = root / path
    return {
        "path": path.as_posix(),
        "bytes": full.stat().st_size,
        "sha256": sha256(full),
    }


def halve_weights(graph: Any) -> None:
    """Stores every large 32-bit weight of [graph] as 16-bit floats, each
    behind a Cast back to 32 bits that the runtime folds away on load."""
    import numpy as np
    from onnx import TensorProto, helper, numpy_helper  # pyright: ignore[reportMissingImports]

    kept, casts = [], []
    for weight in graph.graph.initializer:
        values = numpy_helper.to_array(weight)
        if values.dtype != np.float32 or values.size < SMALLEST_HALVED:
            kept.append(weight)
            continue
        half = numpy_helper.from_array(values.astype(np.float16), f"{weight.name}_f16")
        kept.append(half)
        casts.append(
            helper.make_node("Cast", [half.name], [weight.name], to=TensorProto.FLOAT)
        )
    nodes = list(graph.graph.node)
    del graph.graph.initializer[:]
    graph.graph.initializer.extend(kept)
    del graph.graph.node[:]
    graph.graph.node.extend(casts + nodes)


def main() -> int:
    parser = argparse.ArgumentParser(description=(__doc__ or "").splitlines()[0])
    parser.add_argument(
        "--root",
        type=Path,
        default=ROOT,
        help="the checkout to write into (default: this one)",
    )
    root = parser.parse_args().root.resolve()

    # Imported here so `--help` works without the export environment.
    import chess
    import numpy as np
    import onnx  # pyright: ignore[reportMissingImports]
    import onnxruntime as ort
    import torch  # pyright: ignore[reportMissingImports]
    from chessds_dsc import DSC  # pyright: ignore[reportMissingImports]
    from chessds_dsc import encoding as enc  # pyright: ignore[reportMissingImports]
    from chessds_dsc.registry import resolve  # pyright: ignore[reportMissingImports]

    dsc = DSC.load(MODEL_ID, device="cpu")
    model = dsc.model
    registered = resolve(MODEL_ID)
    venue = enc.VENUE_FOR_RATING_SYSTEM[RATING_SYSTEM]
    codes = {
        "time_control": enc.TIME_CONTROL_CODES[TIME_CONTROL],
        "rating_system": enc.RATING_SYSTEM_CODES[RATING_SYSTEM],
        "venue": enc.VENUE_CODES[venue],
    }

    class MoveLogits(torch.nn.Module):
        """The published network up to its unmasked move logits."""

        def __init__(self) -> None:
            super().__init__()
            # A submodule, so the exporter writes its weights as the graph's
            # own instead of refusing them as constants that need gradients.
            self.model = model.requires_grad_(False)

        def forward(
            self,
            tokens: torch.Tensor,
            elo_mover: torch.Tensor,
            elo_opp: torch.Tensor,
            time_control: torch.Tensor,
            rating_system: torch.Tensor,
            venue: torch.Tensor,
        ) -> torch.Tensor:
            model = self.model
            cond = model.conditioning(
                elo_mover,
                elo_opp,
                time_control,
                rating_system,
                venue,
                torch.zeros_like(time_control),
            )
            x = model.embed(tokens, cond)
            for block in model.blocks:
                x = block(x, model.gab_shared)
            return model.policy(model.ln_f(x)).to(torch.float32)

    def inputs_for(fen: str, elo: int) -> tuple[dict[str, Any], Any]:
        board = chess.Board(fen)
        tokens = enc.encode_position([board], repetition=(False, False))
        rating = np.array([elo], dtype=np.float32)
        return (
            {
                "tokens": tokens.astype(np.float32)[None],
                "elo_mover": rating,
                "elo_opp": rating,
                **{k: np.array([v], dtype=np.int64) for k, v in codes.items()},
            },
            tokens,
        )

    asset = root / ASSET
    asset.parent.mkdir(parents=True, exist_ok=True)
    example, _ = inputs_for(POSITIONS[0][0], POSITIONS[0][1])
    with torch.no_grad():
        torch.onnx.export(
            MoveLogits(),
            tuple(torch.from_numpy(value) for value in example.values()),
            str(asset),
            input_names=list(example),
            output_names=["logits_move"],
            opset_version=OPSET,
            do_constant_folding=True,
            dynamo=False,
        )
    graph = onnx.load(str(asset))
    halve_weights(graph)
    graph.ir_version = IR_VERSION
    graph.producer_name = "chess-auto-prep tools/export_dsc_onnx.py"
    graph.doc_string = (
        f"{dsc.model_id} (ChessDS, CC BY 4.0, Albert W. Hamood / ChessDS, "
        "https://chessds.com/): move logits, one position, no history, "
        "weights stored as 16-bit floats"
    )
    onnx.checker.check_model(graph)
    onnx.save(graph, str(asset))

    options = ort.SessionOptions()
    options.intra_op_num_threads = 1
    session = ort.InferenceSession(
        str(asset), options, providers=["CPUExecutionProvider"]
    )
    answers = []
    worst = 0.0
    for fen, elo in POSITIONS:
        feed, tokens = inputs_for(fen, elo)
        board = chess.Board(fen)
        published = dsc.predict(
            board,
            white_elo=elo,
            black_elo=elo,
            time_control=TIME_CONTROL,
            rating_system=RATING_SYSTEM,
        ).moves
        logits = np.asarray(session.run(None, feed)[0])[0]
        pairs = enc.legal_indices(board)
        scores = np.array([logits[index] for _, index in pairs], dtype=np.float64)
        weights = np.exp(scores - scores.max())
        shares = dict(zip([uci for uci, _ in pairs], weights / weights.sum()))
        worst = max(worst, *(abs(shares[uci] - p) for uci, p in published.items()))
        ranked = sorted(shares.items(), key=lambda share: -share[1])
        answers.append(
            {
                "fen": fen,
                "elo": elo,
                "legal": len(pairs),
                # The uint8 token grid, 64 squares of 104 channels, a1 first.
                "tokens_sha256": hashlib.sha256(tokens.tobytes()).hexdigest(),
                "legal_indices": sorted(index for _, index in pairs),
                # What the bundled file answers, which is what the app must.
                "top": [[uci, round(float(p), 5)] for uci, p in ranked[:3]],
            }
        )
    if worst > MAX_DRIFT:
        print(f"The export disagrees with the published model by {worst:.2e}.")
        return 1

    answers_path = root / ANSWERS
    answers_path.parent.mkdir(parents=True, exist_ok=True)
    answers_path.write_text(
        json.dumps(
            {
                "source": f"{ASSET.as_posix()} asked through the encoder of "
                f"chessds-dsc {PACKAGE_TAG} with ONNX Runtime {ort.__version__}; "
                f"{TIME_CONTROL}, {RATING_SYSTEM}, {venue}, both players at "
                "`elo`, no history, no repetition",
                "positions": answers,
            },
            indent=1,
        )
        + "\n",
        encoding="utf-8",
    )
    lock = {
        "schema": 1,
        "model": entry(root, ASSET),
        "answers": entry(root, ANSWERS),
        "interface": {
            "inputs": {
                "tokens": "float32[1,64,104]",
                "elo_mover": "float32[1]",
                "elo_opp": "float32[1]",
                "time_control": "int64[1]",
                "rating_system": "int64[1]",
                "venue": "int64[1]",
            },
            "outputs": {"logits_move": "float32[1,16384]"},
            "conditioning": {**codes, "names": [TIME_CONTROL, RATING_SYSTEM, venue]},
        },
        "provenance": {
            "upstream": f"https://huggingface.co/ChessDS/{registered.repo_name}",
            "revision": registered.revision,
            "weights": registered.weights,
            "weights_sha256": registered.weights_sha256,
            "config_sha256": registered.config_sha256,
            "inference_package": "https://github.com/ChessDS/chessds-dsc@"
            + PACKAGE_TAG,
            "exporter": "tools/export_dsc_onnx.py",
            "torch": torch.__version__,
            "onnx": onnx.__version__,
            "opset": OPSET,
            "ir_version": IR_VERSION,
            "weights_stored_as": "float16, cast to float32 on load",
            "largest_share_difference_from_published": float(f"{worst:.2e}"),
        },
    }
    (root / LOCK).write_text(json.dumps(lock, indent=2) + "\n", encoding="utf-8")
    print(
        f"Wrote {ASSET} ({lock['model']['bytes']} bytes); its shares are within "
        f"{worst:.1e} of the published model's over {len(POSITIONS)} positions."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
