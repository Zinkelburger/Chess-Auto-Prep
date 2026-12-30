#!/usr/bin/env python3
"""Mechanical checks for lib and test, from docs/ARCHITECTURE.md.

A broken rule fails: `part`, `dynamic`, `late`, the import table (one mode
never imports another), file writes only inside storage/, and a state that
listens to its widget's owner following the widget when it changes.

Size only warns: a long file, a long function or deep nesting is a place to
look for two jobs in one, and the answer may be that there is one. Nothing is
split, squeezed or merged to quiet a warning.

    python3 scripts/check_architecture.py            # exit 1 on a broken rule
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
LIB = REPO / "lib"
TEST = REPO / "test"
# lib/debug and lib/main.dart are the entry and its debug hooks, not modes.
UNCHECKED = {"debug", "main.dart"}

LONG_FILE_LINES = 1000
LONG_FUNCTION_LINES = 80
DEEP_NESTING = 3

# What each top-level lib/ folder may import from within lib/.
# `diagnostics/` is the log facade: everything but pure `chess/` reports
# through it, and it depends on nothing else in lib/.
ALLOWED = {
    "chess": {"chess"},
    "diagnostics": {"diagnostics"},
    "storage": {"chess", "storage", "diagnostics"},
    "engines": {"chess", "engines", "diagnostics"},
    "net": {"chess", "net", "diagnostics"},
    "ui": {"ui", "diagnostics"},
    "workspace": {"chess", "storage", "engines", "net", "ui", "workspace", "diagnostics"},
    "features": {"chess", "storage", "engines", "net", "ui", "workspace", "features", "diagnostics"},
    "app": {"chess", "storage", "engines", "net", "ui", "workspace", "features", "app", "diagnostics"},
}
# engines/ stays pure Dart so a test can run an engine outside Flutter.
FLUTTER_FREE = {"chess", "engines", "diagnostics"}
# net/ holds sockets as well as HTTP clients: the Lichess login listens on
# a loopback port for the browser. Files are still written only in storage/.
IO_ALLOWED = {"storage", "engines", "net", "app"}
# Writers outside storage/: only the engine installers, which write binaries, not user data.
WRITERS_ALLOWED = {"engines/stockfish_install.dart", "engines/hivemind_install.dart"}

FUNCTION_START = re.compile(
    r"^(\s*)(?:static\s+)?(?:@\w+\s+)*[\w<>?,\s\[\]()]+\s+_?\w+\s*\([^;]*\)\s*(?:async\*?\s*)?\{\s*$"
)
IMPORT = re.compile(r"^import\s+'([^']+)'")
# Visual values live in ui/theme.dart so the look can change in one place.
# A size written on one line of an `Icon(...)` is caught; one spread over
# several lines is not, which is the limit of a line-by-line check.
LITERAL_STYLE = re.compile(r"Color\(0x|fontSize:|fontFamily:\s*'|Icon\([^)]*\bsize:\s*[\d.]")
# Room is a named value too: Space or a token beside it. Zero needs no name.
THEME_FILE = "ui/theme.dart"
EDGE_INSETS = re.compile(r"\bEdgeInsets(?:Directional)?\.\w+\(")
NUMBER = re.compile(r"(?<![\w.])\.?\d[\w.]*")
ZERO = re.compile(r"0*\.?0*")
WIDGET_IMPORT = re.compile(r"^import 'package:flutter/(?:material|widgets|cupertino)\.dart'")
WRITE_CALL = re.compile(r"\b(writeAsString|writeAsBytes|openWrite|\.create\(|\.delete\(|rename\()")
# A file that builds a `File(` is one that could write outside the store; a
# method that only has File in its name, such as `importFile(`, is not.
FILE_CONSTRUCTOR = re.compile(r"\bFile\(")
# One symbol per verb: every Material icon is named once, in ui/app_icons.dart.
ICONS_FILE = "ui/app_icons.dart"
MATERIAL_ICON = re.compile(r"\bIcons\.")
# One shape per control: outside ui/ these Material widgets come through the
# shared controls (FormDialog, ProgressLine, ListMessage.loading, Segments,
# CheckRow, ToggleChip, ToolButton, AppMenu).
RAW_CONTROL = re.compile(
    r"\b(?:AlertDialog\(|LinearProgressIndicator\(|CircularProgressIndicator\("
    r"|SegmentedButton<|CheckboxListTile\(|FilterChip\(|ChoiceChip\(|IconButton\("
    r"|MenuAnchor\()"
)
# Files that still build one, each for its reason.
RAW_CONTROL_ALLOWED = {
    # The window before any of the app exists.
    "app/app.dart": "CircularProgressIndicator(",
    # Three answers, not a form: Save, Don't save, Cancel.
    "app/exit_guard.dart": "AlertDialog(",
    # A list or a report with Close, not a form.
    "features/databases/storage_list.dart": "AlertDialog(",
    "features/players/person_games.dart": "AlertDialog(",
    "features/study/study_recovery_dialog.dart": "AlertDialog(",
    "features/tournaments/engine_manager.dart": "AlertDialog(",
    "workspace/document/study_picker.dart": "AlertDialog(",
    # A browser login and an update that run while the dialog waits.
    "features/settings/lichess_login_dialog.dart": "AlertDialog(",
    "features/settings/update_prompt.dart": "AlertDialog(",
    # Remove from the group or delete everywhere: two destructive answers.
    "features/players/player_dialogs.dart": "AlertDialog(",
    # lila's pocket +/- chips, drawn on the board.
    "features/bughouse/pocket.dart": "IconButton(",
    # The engine header's coloured toggles.
    "workspace/analysis/engine_pane.dart": "IconButton(",
    # A line's chevron, flush in a gutter as tall as the row.
    "workspace/board/move_line_row.dart": "IconButton(",
}


def relative_folder(path: Path) -> str:
    return path.relative_to(LIB).parts[0]


def check_imports(path: Path, lines: list[str], findings: list[str]) -> None:
    folder = relative_folder(path)
    is_widget = folder != "app" and any(WIDGET_IMPORT.match(line) for line in lines)
    for n, line in enumerate(lines, 1):
        m = IMPORT.match(line)
        if not m:
            continue
        target = m.group(1)
        where = f"{path.relative_to(REPO)}:{n}"
        if is_widget and (target == "dart:io" or "/net/" in target or target.startswith("../net/")):
            findings.append(f"{where}: a widget file imports {target}; widgets take owners and values")
        if target.startswith("package:flutter") and folder in FLUTTER_FREE:
            findings.append(f"{where}: {folder}/ must stay free of Flutter")
        if target == "dart:io" and folder not in IO_ALLOWED:
            findings.append(f"{where}: dart:io outside {sorted(IO_ALLOWED)}")
        package = "package:chess_auto_prep/"
        if target.startswith(package):
            resolved = (LIB / target[len(package):]).resolve()
        elif target.startswith(("package:", "dart:")):
            continue
        else:
            resolved = (path.parent / target).resolve()
        if LIB not in resolved.parents:
            findings.append(f"{where}: imports outside lib ({target})")
            continue
        other = resolved.relative_to(LIB).parts[0]
        if other not in ALLOWED.get(folder, set()):
            findings.append(f"{where}: {folder}/ may not import {other}/")
        if folder == "features" and other == "features":
            mine = path.relative_to(LIB).parts[1]
            theirs = resolved.relative_to(LIB).parts[1]
            if mine != theirs:
                findings.append(f"{where}: feature {mine} imports feature {theirs}")


def check_functions(path: Path, lines: list[str], warnings: list[str], lengths: bool = True) -> None:
    """Nesting in each function whose signature is on one line, and its
    length where [lengths]: in a test, whose cases are closures rather than
    members. A lib file's lengths are its members', from check_members."""
    where = path.relative_to(REPO)
    i = 0
    while i < len(lines):
        m = FUNCTION_START.match(lines[i])
        if not m or lines[i].lstrip().startswith(("if ", "for ", "while ", "switch ", "return ")):
            i += 1
            continue
        # A test file's main() and its group(...) bodies are lists of cases,
        # not functions to read; each test(...) inside is still checked.
        if TEST in path.parents and re.match(r"^(void main\(|\s*group\()", lines[i]):
            i += 1
            continue
        indent = len(m.group(1))
        depth, deepest, end = 0, 0, i
        for j in range(i, len(lines)):
            depth += lines[j].count("{") - lines[j].count("}")
            deepest = max(deepest, depth)
            if depth == 0:
                end = j
                break
        length = end - i + 1
        if lengths and length > LONG_FUNCTION_LINES:
            warnings.append(f"{where}:{i + 1}: function is {length} lines (over {LONG_FUNCTION_LINES})")
        # Braces on the function line itself count as depth 1.
        if deepest - 1 > DEEP_NESTING and indent <= 2:
            warnings.append(f"{where}:{i + 1}: nesting depth {deepest - 1} (over {DEEP_NESTING})")
        i = end + 1


# ---------------------------------------------------------------------------
# Classes. A line-by-line look cannot tell a field from a method or a brace
# in a string from a block, so the class checks read the file with comments
# and string contents blanked, then split each class body into members.


def blank_literals(src: str) -> str:
    """[src] with comments and the insides of string literals turned to
    spaces, newlines kept: braces in them no longer count and every offset
    is still on its line. An interpolation `${...}` is skipped as code."""
    out: list[str] = []
    i = 0
    while i < len(src):
        end = _literal_end(src, i)
        if end is None:
            out.append(src[i])
            i += 1
            continue
        out.append(re.sub(r"[^\n]", " ", src[i:end]))
        i = end
    return "".join(out)


def _literal_end(src: str, i: int) -> int | None:
    """Where the comment or string starting at [i] ends; None when none
    starts there."""
    if src.startswith("//", i):
        end = src.find("\n", i)
        return len(src) if end < 0 else end
    if src.startswith("/*", i):
        end = src.find("*/", i + 2)
        return len(src) if end < 0 else end + 2
    raw = src[i] in "rR" and src[i + 1 : i + 2] in ("'", '"')
    if raw and i > 0 and (src[i - 1].isalnum() or src[i - 1] == "_"):
        return None
    if raw or src[i] in "'\"":
        return _string_end(src, i + 1 if raw else i, raw)
    return None


def _string_end(src: str, i: int, raw: bool) -> int:
    quote = src[i] * 3 if src.startswith(src[i] * 3, i) else src[i]
    i += len(quote)
    while i < len(src) and not src.startswith(quote, i):
        if len(quote) == 1 and src[i] == "\n":
            return i
        if not raw and src[i] == "\\":
            i += 2
        elif not raw and src.startswith("${", i):
            i = _interpolation_end(src, i + 2)
        else:
            i += 1
    return min(len(src), i + len(quote))


def _interpolation_end(src: str, i: int) -> int:
    depth = 0
    while i < len(src):
        end = _literal_end(src, i)
        if end is not None:
            i = end
            continue
        if src[i] == "{":
            depth += 1
        elif src[i] == "}":
            if depth == 0:
                return i + 1
            depth -= 1
        i += 1
    return i


CLASS = re.compile(
    r"^(?:(?:abstract|final|base|sealed|interface|mixin)\s+)*class\s+(\w+)([^{;]*)\{",
    re.M,
)
ASSIGN = re.compile(r"(?<![=!<>])=(?![=>])")


def dart_classes(clean: str) -> list[tuple[str, str, str, int]]:
    """(name, header, body, line) of each class in blanked source."""
    found = []
    for m in CLASS.finditer(clean):
        depth, i = 1, m.end()
        while i < len(clean) and depth:
            depth += {"{": 1, "}": -1}.get(clean[i], 0)
            i += 1
        line = clean.count("\n", 0, m.start()) + 1
        found.append((m.group(1), m.group(2), clean[m.end() : i - 1], line))
    return found


def flatten(text: str) -> str:
    """[text] with what is inside (), [] and {} blanked, so a search finds
    only its own level: the `=` of a default parameter is not a field's."""
    out, depth = [], 0
    for c in text:
        if c in ")]}":
            depth = max(depth - 1, 0)
        out.append(c if depth == 0 else " ")
        if c in "([{":
            depth += 1
    return "".join(out)


def class_members(body: str) -> list[tuple[str, bool]]:
    """Each member of a class body with whether it ends in a block: a
    method, constructor or getter with a body. A member ending in `;` is a
    field, or a method, getter or constructor without one."""
    members: list[tuple[str, bool]] = []
    current, braces, parens, block = "", 0, 0, False
    for c in body:
        current += c
        if c in "([":
            parens += 1
        elif c in ")]":
            parens -= 1
        elif c == "{":
            if braces == 0 and parens == 0:
                block = not _starts_expression(current[:-1])
            braces += 1
        elif c == "}":
            braces -= 1
            if braces == 0 and parens == 0 and block:
                members.append((current.strip(), True))
                current, block = "", False
        elif c == ";" and braces == 0 and parens == 0:
            members.append((current.strip(), False))
            current = ""
    return members


def _starts_expression(head: str) -> bool:
    """Whether a `{` after [head] opens a value (a map, a set, a closure in
    an initializer) rather than a body. A constructor's `: x = y {` is a
    body: its `=` comes after the colon."""
    head = flatten(head)
    assign = ASSIGN.search(head)
    colon = head.find(":")
    return "=>" in head or (assign is not None and (colon < 0 or assign.start() < colon))




DECLARATION = re.compile(r"^(?:(?:abstract|final|base|sealed|interface|mixin)\s+)*(?:class|mixin|enum|extension)\b")
CALL_HEAD = re.compile(r"\w\s*(?:<[\w\s,<>?]*>)?\s*\(|\bget\s+\w+\s*$")


# A composition root lists every part it builds in one call: one job,
# however long. `// long: <why>` on the line before it says so.
LONG_WAIVER = re.compile(r"^\s*// long: \S")


def check_members(where: str, source: str, warnings: list[str]) -> None:
    """Warns of each function, method, getter and constructor at the top
    level or in a class, enum, mixin or extension over LONG_FUNCTION_LINES,
    an `=>` body and a signature over several lines included."""
    lines = source.split("\n")
    for line, text in _members(blank_literals(source), 1):
        waived = line > 1 and LONG_WAIVER.match(lines[line - 2])
        # An annotation line is the member's label, not its length.
        while re.match(r"@\w+\s*\n", text):
            text = text.split("\n", 1)[1].lstrip(" ")
            line += 1
        length = text.count("\n") + 1
        if length > LONG_FUNCTION_LINES and not waived and _is_function(text):
            warnings.append(f"{where}:{line}: function is {length} lines (over {LONG_FUNCTION_LINES})")


def _members(body: str, first_line: int) -> list[tuple[int, str]]:
    """(line, text) of each member of [body], the members of the
    declarations in it in place of the declarations."""
    found: list[tuple[int, str]] = []
    at = 0
    for text, block in class_members(body):
        start = body.find(text, at)
        at = start + len(text)
        line = first_line + body.count("\n", 0, start)
        if block and DECLARATION.match(flatten(text)):
            open_brace = flatten(text).index("{")
            found += _members(text[open_brace + 1 : -1], line + text.count("\n", 0, open_brace))
        else:
            found.append((line, text))
    return found


def _is_function(text: str) -> bool:
    """Whether a member has a body to read: a block or `=>` after a
    parameter list or `get`, not a field holding a value."""
    flat = flatten(text)
    ends = [i for i in (flat.find("{"), flat.find("=>")) if i >= 0]
    if not ends:
        return False
    head = flat[: min(ends)]
    assign = ASSIGN.search(head)
    colon = head.find(":")
    if assign is not None and (colon < 0 or assign.start() < colon):
        return False
    return CALL_HEAD.search(head.rstrip()) is not None


LISTENS_TO_WIDGET = re.compile(r"\bwidget\.[\w.?!]+\s*\.\.?\s*addListener\s*\(")


def check_classes(where: str, source: str, findings: list[str]) -> None:
    for name, header, body, line in dart_classes(blank_literals(source)):
        if re.search(r"\bextends\s+State<", header):
            _check_listening(where, name, header, class_members(body), line, findings)


def _check_listening(where, name, header, members, line, findings) -> None:
    """A state that joins its widget's listenable in initState must leave
    it for the new one when the widget is rebuilt with another, or it
    listens to an owner nobody shows any more."""
    init = [text for text, block in members if block and re.search(r"\binitState\s*\(", text)]
    if not init or not LISTENS_TO_WIDGET.search(init[0]):
        return
    if "ListeningState" in header:
        return
    if any(re.search(r"\bdidUpdateWidget\s*\(", text) for text, _ in members):
        return
    findings.append(
        f"{where}:{line}: {name} listens to widget.… in initState without "
        "ListeningState or didUpdateWidget"
    )


TYPE_BODY = re.compile(
    r"^(?:(?:abstract|final|base|sealed|interface|mixin)\s+)*"
    r"(?:class|mixin|enum|extension)\b[^{;]*\{",
    re.M,
)
ISOLATE_RUN = re.compile(r"\bIsolate\.run\s*(?:<[^>]*>)?\s*\(")
SQLITE_CALLS_DART = re.compile(r"\.create(?:Aggregate|Window)?Function\s*(?:<[^>]*>)?\s*\(|\.createCollation\s*\(")
STATIC_MEMBER = re.compile(r"^(?:@[\w.]+(?:\([^)]*\))?\s*)*(?:static|factory)\b")


def check_isolates(where: str, source: str, findings: list[str]) -> None:
    """No `Isolate.run` in an instance member of a class, mixin, enum or
    extension. Its closure shares the member's context with every closure
    there, so one that uses `this` sends the whole owner with it, and an
    owner holding a future, port or socket cannot be sent at all. Call a
    top-level function that takes only plain data instead.

    No Dart function for SQLite to call either: it aborts the app when its
    isolate is killed meanwhile."""
    clean = blank_literals(source)
    for m in SQLITE_CALLS_DART.finditer(clean):
        line = clean.count("\n", 0, m.start()) + 1
        findings.append(
            f"{where}:{line}: a Dart function for SQLite to call aborts the "
            "app when its isolate is killed; ask Dart about the rows instead"
        )
    for m in TYPE_BODY.finditer(clean):
        depth, end = 1, m.end()
        while end < len(clean) and depth:
            depth += {"{": 1, "}": -1}.get(clean[end], 0)
            end += 1
        body, at = clean[m.end() : end - 1], 0
        for text, _ in class_members(body):
            start = body.find(text, at)
            at = start + len(text)
            run = ISOLATE_RUN.search(text)
            if run is None or STATIC_MEMBER.match(text):
                continue
            line = clean.count("\n", 0, m.end() + start + run.start()) + 1
            findings.append(
                f"{where}:{line}: Isolate.run in an instance member sends "
                "what its closures share, `this` included; call a top-level "
                "function that takes plain data"
            )


def check_parts(path: Path, source: str, findings: list[str]) -> None:
    """Allow whole collaborator classes, not methods split out of an owner.

    A part shares its library's imports, so keep it beside that library to
    preserve the same dependency boundary. Extensions and mixins cannot move a class's methods elsewhere.
    """
    clean = blank_literals(source)
    directives = list(re.finditer(r"^\s*part\b[^;]*;", clean, re.M))
    if not directives:
        return
    where = path.relative_to(REPO)
    is_part = False
    for directive in directives:
        raw = source[directive.start():directive.end()]
        parsed = re.fullmatch(r"\s*part\s+(of\s+)?['\"]([^'\"]+)['\"]\s*;", raw)
        if not parsed:
            findings.append(f"{where}: part must name a file in the same directory")
            continue
        is_part |= parsed.group(1) is not None
        target = (path.parent / parsed.group(2)).resolve()
        if target.parent != path.parent.resolve() or not target.is_file():
            findings.append(f"{where}: part must name a file in the same directory")
    if not is_part:
        return
    # Dart does not permit a class declaration to span source files. Requiring
    # complete declarations also rejects the extension/mixin pattern that hides
    # one large State class across many small files.
    remaining = list(clean)
    for directive in directives:
        remaining[directive.start():directive.end()] = " " * (directive.end() - directive.start())
    for match in CLASS.finditer(clean):
        depth, end = 1, match.end()
        while end < len(clean) and depth:
            depth += {"{": 1, "}": -1}.get(clean[end], 0)
            end += 1
        if depth == 0:
            remaining[match.start():end] = " " * (end - match.start())
    if "".join(remaining).strip() or not CLASS.search(clean):
        findings.append(f"{where}: a part may contain only complete collaborator classes")


def check_icons(relative: str, lines: list[str], findings: list[str]) -> None:
    """[relative] is the path under lib/; only the icon file names `Icons.`."""
    if relative == ICONS_FILE:
        return
    for n, line in enumerate(lines, 1):
        if MATERIAL_ICON.search(line.split("//")[0]):
            findings.append(f"lib/{relative}:{n}: `Icons.` outside {ICONS_FILE} (use AppIcons)")


def check_controls(relative: str, lines: list[str], findings: list[str]) -> None:
    """[relative] is the path under lib/; ui/ builds the shared controls."""
    if relative.startswith("ui/"):
        return
    allowed = RAW_CONTROL_ALLOWED.get(relative)
    for n, line in enumerate(lines, 1):
        for found in RAW_CONTROL.findall(line.split("//")[0]):
            if found != allowed:
                findings.append(f"lib/{relative}:{n}: `{found}` outside ui/ (use the shared control)")


def check_insets(relative: str, source: str, findings: list[str]) -> None:
    """No number in an `EdgeInsets` outside the theme, however many lines
    the call is spread over."""
    if relative == THEME_FILE:
        return
    clean = blank_literals(source)
    for match in EDGE_INSETS.finditer(clean):
        depth, end = 1, match.end()
        while depth and end < len(clean):
            depth += {"(": 1, ")": -1}.get(clean[end], 0)
            end += 1
        if any(not ZERO.fullmatch(n) for n in NUMBER.findall(clean[match.end():end])):
            line = clean.count("\n", 0, match.start()) + 1
            findings.append(f"lib/{relative}:{line}: number in EdgeInsets (use Space or a token in ui/theme.dart)")


def check_file(path: Path, findings: list[str], warnings: list[str]) -> None:
    lines = path.read_text().splitlines()
    where = path.relative_to(REPO)
    if len(lines) > LONG_FILE_LINES:
        warnings.append(f"{where}: {len(lines)} lines (over {LONG_FILE_LINES})")
    check_parts(path, "\n".join(lines), findings)
    is_lib = LIB in path.parents
    folder = relative_folder(path) if is_lib else None
    for n, line in enumerate(lines, 1):
        code = line.split("//")[0]
        if re.search(r"\bdynamic\b", code):
            findings.append(f"{where}:{n}: `dynamic`")
        if is_lib and folder != "ui" and LITERAL_STYLE.search(code):
            findings.append(f"{where}:{n}: literal colour, font or icon size outside ui/ (add a token to ui/theme.dart)")
        if is_lib and re.search(r"\blate\b", code) and "late final" not in code:
            findings.append(f"{where}:{n}: `late` that is not `late final`")
        writer = is_lib and (folder == "storage" or str(path.relative_to(LIB)) in WRITERS_ALLOWED)
        if is_lib and not writer and WRITE_CALL.search(code) and FILE_CONSTRUCTOR.search("".join(lines)):
            findings.append(f"{where}:{n}: file write outside storage/")
    if is_lib:
        check_icons(path.relative_to(LIB).as_posix(), lines, findings)
        check_controls(path.relative_to(LIB).as_posix(), lines, findings)
        check_insets(path.relative_to(LIB).as_posix(), "\n".join(lines), findings)
        check_imports(path, lines, findings)
        check_classes(str(where), "\n".join(lines), findings)
        check_isolates(str(where), "\n".join(lines), findings)
        check_members(str(where), "\n".join(lines), warnings)
    check_functions(path, lines, warnings, lengths=not is_lib)


def check_layout(root: Path) -> list[str]:
    findings = []
    for retired in ("lib/main_v2.dart", "lib/v2", "test/v2"):
        if (root / retired).exists():
            findings.append(f"{retired}: retired layout; use lib/main.dart, lib/ and test/")
    lib = root / "lib"
    if lib.is_dir():
        for folder in lib.iterdir():
            if folder.is_dir() and folder.name not in ALLOWED and folder.name not in UNCHECKED:
                findings.append(f"lib/{folder.name}: outside the application architecture")
    return findings


def main() -> int:
    findings = check_layout(REPO)
    warnings: list[str] = []
    for root in (LIB, TEST):
        for path in sorted(root.rglob("*.dart")):
            if root == LIB and path.relative_to(LIB).parts[0] in UNCHECKED:
                continue
            check_file(path, findings, warnings)
    total = sum(1 for _ in LIB.rglob("*.dart"))
    lib_lines = sum(len(p.read_text().splitlines()) for p in LIB.rglob("*.dart"))
    print(f"lib: {total} files, {lib_lines} lines")
    for warning in warnings:
        print(f"size, for review: {warning}")
    for finding in findings:
        print(finding)
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main())
