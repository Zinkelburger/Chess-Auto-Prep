#!/usr/bin/env python3
"""Reject unreviewed direct filesystem mutation in production Dart code."""

from __future__ import annotations

import re
import sys
from pathlib import Path


MUTATION = re.compile(
    r"\.(?:writeAsString|writeAsBytes)(?:Sync)?\s*\("
    r"|\.(?:writeByte|writeFrom|writeString|truncate)(?:Sync)?\s*\("
    r"|\.openWrite\s*\("
    r"|\.(?:delete|deleteSync|rename|renameSync|copy|copySync)\s*\("
)

# Files below are storage adapters or explicitly disposable/reproducible data
# modules. The count is a tripwire: adding another direct mutation in an
# already-approved file still fails until this policy is deliberately reviewed.
APPROVED: dict[str, tuple[int, str]] = {
    "lib/debug/agent_driver.dart": (1, "debug screenshot output"),
    "lib/debug/desktop_self_test.dart": (4, "explicit packaged-app check: optional diagnostic report and disposal of its own temporary profile; rename/delete calls exercise the guarded document store"),
    "lib/storage/log_file.dart": (2, "append-only diagnostic log with one rotated generation; never user data"),
    "lib/engines/stockfish_install.dart": (
        5,
        "reproducible engine bundle: support dir, stale stamp delete, "
        ".part write, rename, stamp",
    ),
    "lib/engines/hivemind_install.dart": (
        5,
        "reproducible bughouse engine bundle: verified .part write, "
        "rename into place, removal of its own leftover .part and of an "
        "hour-old one a killed install left, and of the known HypeBeast and "
        "first-Hivemind files older versions installed in the same folder",
    ),
    "lib/storage/tournament_inbox.dart": (1, "disposable cross-process request: atomically claim the public name; delete only the private claim, never a newer request"),
    "lib/storage/tournaments.dart": (
        1,
        "tournament commit: remove only its own completed PGN/metadata "
        "recovery journal; trash uses native no-replace relocation",
    ),
    "lib/storage/generation_trees.dart": (2, "derived search tree: under the Documents lock, unlink (never follow) whatever a crash left at the staging name before writing a new tree; after a tree is kept, remove the chapter's v2- run folders (real directories holding a tree, never links, never v1, never an agent's v2-agent- run) beyond the newest 8 earlier runs"),
    "lib/storage/disk_usage.dart": (1, "Databases storage: on an explicit, confirmed request delete a derived database the app downloads or rebuilds (the master games or a leftover copy of a derived database) with its SQLite sidecars; never user data"),
    "lib/storage/master_games_import.dart": (1, "master games database: SQLite reports it damaged or not a database, so it is renamed aside with its sidecars (never deleted) and a new one started"),
    "lib/storage/settings_store.dart": (2, "preferences: a settings.json that cannot be read is renamed aside into Support/recovery-quarantine, never deleted"),
    "lib/storage/atomic_write.dart": (3, "atomic publication: staged temporary and sweep; replacement/flush use document_file_io"),
    "lib/storage/moved_path.dart": (1, "journaled file relocation: remove only an empty directory this attempt created and still owns after a refused native rename"),
    "lib/storage/journal_records.dart": (1, "journals under Support: one removal takes away a stopped journal write's staged copy, a following or aside marker whose record is gone, a record with its marker once its operation finished, and an aside marker once its record moved; unreadable records are moved aside"),
    "lib/storage/recovery_files.dart": (2, "staged copies: remove a stopped write's leftover stage, as a link when it is one so its target is never touched; restore a recorded absence (an undone edit's books.json) only where the caller has just read exactly the bytes the operation recorded"),
    "lib/storage/recovery_quarantine.dart": (1, "quarantine: move an unreadable or unfinishable record aside under Support, never delete it"),
    "lib/storage/my_games_files.dart": (1, "no filesystem mutation of its own: deleting a person's downloaded games is one call into the guarded PgnDocumentStore.delete, which moves the file into recovery, that the pattern above matches by method name"),
    "lib/storage/pgn_file_store.dart": (1, "no filesystem mutation of its own: one call into FileRelocations.delete that the pattern above matches by method name"),
    "lib/storage/chapter_directory.dart": (3, "repertoire listing: one mutation takes away a repertoire folder whose chapters have all been deleted, and only when nothing is left in it; one takes away an import's own dot-prefixed staging folder directly under the root, which the listing never shows, when the import could not finish; one takes away a chapter file a change created a moment ago and could not use, under the profile lock and only while its bytes are still exactly what was created"),
    "lib/storage/backups.dart": (4, "kept versions under Support; creates folders and sets aside unreadable indexes; thinning after a save removes only listed copies of the listed size that version_thinning.dart no longer keeps, never the oldest, the newest or this session's; an owed history merged into its document's newer one leaves an index already copied there and an emptied folder, which are removed"),
    "lib/storage/analysis_boards.dart": (1, "analysis boards of the tabs under Support: one mutation takes away a board's own record once the user closed its tab or left nothing on it; an unreadable one is moved aside, never deleted"),
    "lib/storage/viewer_drafts.dart": (2, "unsaved viewer edits under Support: one mutation takes a checkpoint away once its edits were saved or discarded; one takes away the record under a file's old name, after Documents moved, once the same record is written under its present name; one edited past or unreadable is moved aside, never deleted"),
    "lib/storage/arriving_file.dart": (1, "a download on its way in, chunk by chunk, to the .part file its caller names (update_files.dart and hivemind_gpu.dart)"),
    "lib/storage/update_files.dart": (3, "update downloads under the cache folder: stream into a private attempt folder's .part, rename it only once size and SHA-256 match, delete a failed/cancelled or superseded attempt folder (never one an armed helper uses), and remove the helper's one-shot last-error.txt once read; all derived data"),
    "lib/storage/hivemind_gpu.dart": (15, "Hivemind's NVIDIA build under Support/bughouse/gpu, all derived from a pinned download: the resumable .part (append or rewrite, delete when too large, refused or failing its SHA-256), its rename to the checked zip and back when an unzip fails, the staging folder deleted and its top folder renamed into place over an older install, the install marker written last, the zip deleted after, an unfinished download discarded on request, and the whole folder removed on request"),
    "lib/storage/update_install.dart": (5, "update helper hand-off: write the disposable armed marker, reopen marker, helper script and Windows request into the verified payload's private attempt folder; delete the armed marker to cancel"),
}

NON_FILESYSTEM_DELETE = re.compile(r"\b(?:store|db|http)\.delete\s*\(")


def mutation_lines(path: Path) -> list[tuple[int, str]]:
    text = path.read_text(encoding="utf-8")
    if "import 'dart:io'" not in text and "import \"dart:io\"" not in text:
        return []
    found: list[tuple[int, str]] = []
    for number, line in enumerate(text.splitlines(), 1):
        if MUTATION.search(line) and not NON_FILESYSTEM_DELETE.search(line):
            found.append((number, line.strip()))
    return found


def scan(root: Path) -> list[str]:
    violations: list[str] = []
    lib = root / "lib"
    if not lib.is_dir():
        return [f"missing lib directory under {root}"]
    for path in sorted(lib.rglob("*.dart")):
        relative = path.relative_to(root).as_posix()
        hits = mutation_lines(path)
        if not hits:
            continue
        approval = APPROVED.get(relative)
        if approval is None:
            detail = ", ".join(str(line) for line, _ in hits)
            violations.append(f"{relative}:{detail}: direct filesystem mutation")
            continue
        maximum, reason = approval
        if len(hits) > maximum:
            detail = ", ".join(str(line) for line, _ in hits[maximum:])
            violations.append(
                f"{relative}:{detail}: new mutation exceeds reviewed limit "
                f"{maximum} ({reason})"
            )
    return violations


def main() -> int:
    root = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]
    violations = scan(root)
    if violations:
        print("file-mutation policy violations:", file=sys.stderr)
        for violation in violations:
            print(f"  {violation}", file=sys.stderr)
        print(
            "Route durable writes through atomic_file.dart and destructive "
            "operations through file_mutation_service.dart.",
            file=sys.stderr,
        )
        return 1
    print("file-mutation policy: clean")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
