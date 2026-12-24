#!/usr/bin/env bash
# Deterministic, offline tests for the Python tooling shipped with the repo.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT"

TESTS=(
  scripts/test_release_pipeline.py
  scripts/test_outdated_deps.py
  scripts/epub_extract/test_fetch_games.py
  tools/test_app_updates.py
  tools/test_engine_pins.py
  tools/test_storage_contract.py
  tools/test_agent_jobs.py
  tools/test_app_walkthrough.py
  tools/test_agent_worktree.py
  tools/test_agent_rules.py
  tools/test_agent_integrate.py
  tools/test_agent_publish.py
  tools/test_file_mutation_lint.py
  tools/verify_maia_model.py
  tools/verify_dsc_model.py
  tools/test_vc_redist.py
  tools/mcp/test_chess_prep.py
  tools/mcp/test_opening_tree.py
  tools/mcp/test_pgn_collection.py
  tools/mcp/test_expectimax.py
  tools/mcp/test_engine_tournament.py
  tools/mcp/test_master_games.py
  tools/mcp/test_chessdb.py
  tools/mcp/test_bughouse.py
  tools/test_bughouse_db.py
  tools/test_bughouse_nnue.py
  tools/test_bughouse_arena.py
  tools/test_lichess_broadcasts.py
  tools/test_chesscom_events.py
)

for test_file in "${TESTS[@]}"; do
  echo "── $test_file"
  PYTHONWARNINGS=error::ResourceWarning python3 "$test_file"
done
