# Tooling map

These programs have separate responsibilities; read only the relevant row's
skill or README. Commands below run from the repo root unless stated otherwise;
heavy checks/builds use `scripts/ci.sh with -- COMMAND`. Each job gets its
own disk-backed `TMPDIR`/`TMP`/`TEMP`, deleted when the job ends. Temporary
build files and disposable app profiles live under `~/.cache/chess-prep-jobs`
(override with `CHESS_PREP_JOB_CACHE`, an absolute, owned mode-0700 directory).
The runner rejects RAM-backed checkouts and caches: moving only `TMPDIR`
does not move a checkout's `.dart_tool` and `build` outputs off RAM.
Driver logs and screenshots also live in this disk cache; `start --worktree`
creates its detached snapshot there and prepares dependencies through the
bounded runner. `CHESS_PREP_DRIVER_DIR` still isolates all driver files at an
explicit path, which must be disk-backed; `log` reads a session's recorded
location. Small admission locks, sockets and driver state stay under `/tmp`
so every runner shares the same limits. Never delete these locks while jobs
may be running. The next job sweeps abandoned temporary
directories only after their worker and service children have exited.
App profiles persist across runs for fixtures; the driver reports the current
profile path.

| Area | Responsibility and entrypoint |
|---|---|
| `tools/mcp/chess_prep/` | Chess-data MCP server: use the `chess-prep-mcp` skill; its helper discovers the live tool list |
| `tools/mcp/bughouse/` | Hivemind two-board MCP server: use `bughouse-mcp`; needs `python-chess` on the `python3` that `.mcp.json` launches and the tool-only engine fetch (`python3 tools/fetch_assets.py --only hivemind`, into gitignored `tools/hivemind-engine/`; the app does not ship Hivemind); tests in `tools/mcp/test_bughouse.py` (`--engine` for engine checks). The engine itself is [Hivemind, end to end](../HIVEMIND.md) |
| `tools/mcp/mcp_stdio.py` | Shared JSON-RPC stdio transport; keep it dependency-free because clients start it from a bare command |
| `scripts/app_walkthrough.py` | Pictures of every mode of the headless app at five window and text sizes, with the exceptions, overflows and stalls each step caused; the steps are `scripts/app_walkthrough_steps.txt`, tests in `tools/test_app_walkthrough.py`. Use: the `run-chess-auto-prep` skill |
| `scripts/python_checks.py` | The Python gate, run by `scripts/ci.sh lint`: ruff and pyright over `tools/`, `scripts/` and `python/twic-position-finder`, configured in `pyproject.toml`, tools pinned in `tools/requirements-lint.txt` and installed into a private environment under the job cache on first use |
| `tools/fetch_assets.py` | Fetch the host engines, pinned by `tools/assets.lock.json`: Stockfish into gitignored `assets/executables/`, and the bughouse engine (Hivemind 3: the upstream release executable `HIVEMIND3_TAG` for Windows and Apple silicon, the fork release `HIVEMIND3_PORTABLE_TAG` for Linux and Intel Macs, each checked against the release's own `.sha256`) with `manifest.json` into gitignored `assets/bughouse/`, removing HypeBeast and first-Hivemind files older checkouts left there. `--only stockfish`/`--only bughouse` or a platform target narrows it; `--only hivemind` is the tool-only fetch of the older Hivemind (never default, never bundled); `--check` verifies |
| `tools/test_bughouse_engine.py` | `deps [--all]` proves each fetched platform's Hivemind 3 executable needs only the OS (glibc alone and no symbol newer than 2.28 on Linux, Windows' own DLLs, macOS system libraries; pure Python, any host); `run` installs it as the app does and requires the backend line, a reported line and a joint two-board `bestmove`. Bughouse/release CI gates every platform's bundle |
| `tools/bughouse_web/` | Hivemind 3.0.3 for the browser, the engine of the site's `/bughouse` and `/bughouse-games`: `build.py` compiles upstream's release with two adapters (`bridge.cc`, `engine_web.cc`) under Emscripten; `prepare_assets.py` fetches and converts the network and copies ONNX Runtime's CPU build on every frontend build; `test_rules.py` checks its move generation |
| `tools/bughouse_db/` | Offline FICS opening book, plus `hivemind_book.py`, the engine-eval book pushed to the API's `/api/bughousedb/*` (no site page calls it); `python3 -m bughouse_db <command>` from `tools/`, with `fetch`, `index`, `explore`, `status` or `puzzles` (the site's Bughouse Puzzles sets, mates and material-winning tactics on one board with frozen reserves, from FICS or with `--arena DIR` from HypeBeast's engine games; needs Fairy-Stockfish, `--engine PATH` or `$FAIRY_STOCKFISH`, run with `tools/bughouse_db/frozenhouse.ini`, never its own `bughouse` variant); test with `tools/test_bughouse_db.py` |
| `tools/bughouse_nnue/` | Training data for a single-board bughouse NNUE (Fairy-Stockfish `pocketknight`; nothing in the app or site loads it): `python3 -m bughouse_nnue <command>` from `tools/`, with `setup` (builds the pinned variant-nnue-tools, fetches the trainer), `extract` (replays the FICS archive two boards at a time, samples a few positions per board, labels them with the team result), `score`, `convert` (packs the trainer's `.bin`), `evaluate` (held-out outcome prediction, the gate any net must pass) and `status`. Training needs a CUDA GPU: `train.sh` and the package README. Data under `~/.local/share/chess-prep/bughouse-nnue/`; test with `tools/test_bughouse_nnue.py` |
| `tools/bughouse_arena/` | Engine-vs-engine bughouse matches on simulated clocks: four clocks, both boards running at once, a python-chess referee that ports Hivemind's mate rule, Elo/SPRT over opening pairs. `python3 -m bughouse_arena --contender SPEC --baseline SPEC` from `tools/`; `hivemind` is the tool-only Hivemind fetch (`fetch_assets.py --only hivemind`). Results under `~/.local/share/chess-prep/bughouse-arena/`; test with `tools/test_bughouse_arena.py` (`--engine` for engine checks) |
| `tools/lichess_broadcasts.py` | Collect over-the-board games from Lichess broadcasts into `Documents/lichess_broadcasts/<collection>/` (per-broadcast PGNs, manifest, merged PGN); `by USER`, `tour ID`, `search`, `status`. Community broadcasts are found by owner or tour id, not `search`; tests in `tools/test_lichess_broadcasts.py`. Method, APIs and the committed Massachusetts collection (`scripts/data/broadcasts/`): [docs/BROADCAST_GAMES.md](../BROADCAST_GAMES.md) |
| `tools/chesscom_events.py` | Same collection from chess.com Events (`search`, `event <slug>`, `status`); moves come over the events websocket, spoken with a stdlib Socket.IO client. A game on both sites is kept once; tests in `tools/test_chesscom_events.py` |
| `tools/master_import_pgn.dart` | Turn PGN files into a master-format database (`games` + `book`) with the app's importer: `MASTER_IMPORT_ARGS="out.db in.pgn" scripts/ci.sh test tools/master_import_pgn.dart`; query it with the chess-prep MCP `db` parameter |
| `tools/run_engine_tournament.dart` | Headless engine matches; see `docs/ENGINE_TOURNAMENT.md` |
| `tools/dart_api_test/`, `tools/experiments/` | Standalone API harnesses and research scripts; nothing here is imported by `lib/` |
| `tools/scid_reference/` | C++ harness linking Scid's codec: the oracle for a Scid export (the app has none) |
| `tree_builder/` | Standalone C expectimax builder that the chess-prep MCP launches, plus the cdbdirect native build; see its README. The app's own search is `lib/chess/generation/` |
| `python/twic-position-finder/` | Separately deployed web service; follow its README |
| (external) [Chessable-PGN-Download](https://github.com/Zinkelburger/Chessable-PGN-Download) | Browser extension that saves a Chessable course as the course-shaped PGN this app reads (chapter in `[White]`, line in `[Black]`); lives in its own repository |
| `packaging/`, `install_linux_desktop.sh` | Release-bundle installers, built by release CI |

Without the bughouse assets the Bughouse mode opens and its engine switch
says the build has no Hivemind; it reads no bughouse database. Archive/book data for the tools and the website
lives under `~/.local/share/chess-prep/bughouse-db/`, not repo/assets.

The MCP server and app share files only. The server reads `master_games.db`
and `app_games.db` read-only and writes its own runs under `~/Documents` and
`~/.local/share/chess-prep/`. `expectimax_run`, `tournament_run`, `pgn_eval` and
`pgn_audit` launch long Stockfish jobs outside the Flutter lock: start them only
when the task calls for them. Use the MCP skills instead of parsing the user's
databases or run directories by hand.
