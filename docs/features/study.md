# Study

Study keeps annotated chess material in named chapters: someone imports or
writes lines, annotates them, and drills them as line practice. It uses the
shared board, move tree, engine, document session and autosave system.

Code: `lib/features/study/` (`Studies` owner in `studies.dart`, renames,
restores and deletes in `study_file_changes.dart`, `StudyPanel`, what is done
to a study in `study_actions.dart` (`StudyCommands`) and to a chapter in
`study_chapter_edits.dart`, their menus in `study_menu.dart`, the send to
Lichess in `study_sender.dart` and `study_send_dialog.dart`), study training
controls in `lib/features/trainer/study_training_controls.dart`, PGN rules in
`lib/chess/pgn/study.dart`, `study_edits.dart`, `study_training.dart` and
`study_lichess.dart`, Lichess download in `lib/net/lichess_studies.dart` and
upload in `lib/net/lichess_study_writes.dart`, the shared picker in
`lib/workspace/document/study_picker.dart`.

## Navigate and organize

The sidebar has two views. **Your studies**: `Search studies` and a `+` (**New
study**), then the studies; with none yet, `No studies yet.` and the filled
**New study**. A study: the back arrow (**Back to studies**), its name and, at
the end of the line, **Train** (every chapter), `Search chapters` and a `+`
(**New chapter**), then the chapters by ordinal. A chapter that is a
game has two lines: both players and the result, over the event with its round
and the day. In a study of one player's games (four in five are theirs) the row
has their colour as a dot and the opponent, and a game outside the year most
are of says its year. The search takes words in any order and looks through the
chapter's name, the players, event, round, day (`jul 4`, `2026.07`), result and
opening (`carter najdorf`). A right click on a study or a
chapter has what is done to that one, and the File and Study menus have it for
the open study and the chapter on the board. Chapter names have full-name
tooltips, the active chapter is highlighted and revealed on selection, and
filtering preserves the original chapter ordinals. Drag an ordinal to reorder
when the search is empty; **Move to position** in the chapter's menu and Study
▸ **Move chapter** move one a long way without dragging. Reordering keeps the
current chapter selected and is undoable.

**New study** creates a file with one chapter. **New chapter** starts from
`Initial`, `Position` (the shared position editor), `Game` or `PGN`, and opens on
`Game` in a study that is mostly games. `Game` asks for the players, event (the
last game's, ready), date (today), round and result, and its moves are then
entered on the board. `PGN` takes one or more pasted games, each a chapter; what
cannot be read says so and stays typed. Both are named by their players and face
the study's own player, where it is one player's games. **PGN tags…** lists the game's
own tags first, `White`, `Black`, `Result`, `Date`, `Event`, `Round`, ready to
fill in from a scoresheet, then any others; a tag left empty is not written,
and the study's own tags and the training `LineID` are not shown. A chapter
still called `Chapter N` takes its players' names (`White - Black`) once both
are entered, as Lichess names an imported game. A game
without a chapter name is called by its players before its event, which every
round of a tournament has alike. A chapter name is any one
line of text: unlike a study's file name it may hold `:`, `?` or a final dot,
as in `Sicilian Defense: Najdorf Variation`. 
A chapter's menu (right click) has **Rename**, **PGN tags**, **Set starting
position**, **Face White/Black**, **Move to position**, **Move up/down**,
**Copy chapter PGN**, **Add to another study** (the chapter on the board),
**Clear chapter** and **Delete chapter**. A study with one chapter keeps it, so
its row has no **Delete chapter** and nothing to move. Changing a starting
position or clearing asks for confirmation; **Clear chapter** first asks
whether it is `Comments, glyphs and shapes` or `Variations` that go. A study's
menu in the list has **Rename study**, **Delete study** and, for the open one,
**Copy study PGN**.

The **Study** menu does the same to what is open: **Analyze game**, **Rename**
and **Delete** (each asks which: `Chapter: Rook endings` or `Study: Endgames`),
**PGN tags**, **Set starting position**, **Face White/Black**, **Move chapter**
and **Clear chapter**; **Retry save** stands in the place of **Rename** when a
write failed. With a file that is no study on the board it has **Analyze game**
and **Add game to study**. A new study, an import or a rename that was not
saved also says so with **Retry save** beside the sentence, in the status bar
or the dialog that asked, whatever the sidebar lists; asked for another study
first, it saves both. The **File** menu has **New study**, **Open PGN file**,
**Import chapters** and **Deleted studies** and, with a study open, **Export
study PGN**, **Copy study PGN**, **Send to Lichess** and **Open in PGN
Viewer**. Ctrl+W or the tab's ✕ closes the study.

## Import and export

**Import chapters…** has three sources: **PGN file**, **Paste PGN** and **Lichess URL**
(a study or chapter link). Reading a source produces a chapter-count preview before any write. Choose
**New study** or **Current study**; the destination is captured when the dialog
opens. Failures retain the typed source and explain how to retry. A replacement
file read clears the previous actionable preview.

New-study import preserves the original PGN text and chooses a free filename;
a game with no `Event` tag, or moves with no tags at all, gets
`[Event "?"]`, since a file is cut into chapters at that tag.
Appending adds complete games through the open document session, preserving
unsaved edits and making the addition undoable. It selects the first appended
chapter. An appended import keeps its Lichess chapter link if no earlier
chapter in the destination or the same import already claims it. A chapter
copied with **Add to study** starts without its source's link.
Partially parsed PGN can be preserved as a new file when it contains
at least one complete game; it cannot be appended through a lossy rewrite.
A study whose last chapter has a comment nobody closed takes no chapter after
it: the new one would be read as more of the comment.

**Send to Lichess…** asks one question, **New study** or **Existing study**
(a study link; prefilled, and chosen, when the chapters' `ChapterURL` tags name
one Lichess study), and **Send N chapters**. A new study is private, named
after this one. Each chapter goes as its own request with its name and side:
the tags Lichess keeps (players, ratings, titles, event, site, date, round,
result, time control and so on, without the study's own generated `Event`),
the starting FEN when set up, and every move, comment, glyph and shape. A
chapter whose `ChapterURL` names the destination has its moves and tags put in
place of Lichess's, keeping its id and place (one Lichess no longer has is
added again, and a later chapter naming the same one is added rather than
written over it). A chapter this window already sent just as it is now is left
alone while Lichess still has it, because replacing a chapter clears the
computer analysis Lichess keeps for it; when nothing went the dialog says
`lichess.org/study/… is up to date`. Every other chapter is added, the first one into a new study
taking the place of its empty chapter. The link of each chapter Lichess makes
is written back as `ChapterURL`, one undoable edit, so the next send updates
instead of duplicating. A study left before Lichess answered takes its links on
disk; a chapter moved or changed during the send takes none. When any link is
not written the dialog says the chapters went but sending again adds them
again. The dialog shows `Sending chapter 3 of 7…`, then
`Sent to lichess.org/study/<id> · 2 added · 5 updated`, **Open on Lichess**,
and a line saying Lichess keeps moves, comments, glyphs and arrows but not
engine evaluations (its graph comes from its own computer analysis). Not
logged in (`Log in to Lichess to send a study.`) or logged in without write
permission (`… Log in again to give it.`) offers **Log in to Lichess**, which
sends once the login completes. A refused chapter stops the send with Lichess's
reason and how many went; **Send again** then goes to the study already made.
Closing the app waits for a send in progress until its chapter links are in
the study. A new study holds at most 64 chapters.

**Copy study PGN** and **Copy chapter PGN** export the respective material.
**Export study PGN…** writes a captured snapshot to a chosen folder and never
overwrites an existing file. Other modes use the shared **Add to study** picker
and the same append command.

## Annotate and train

A chapter is read and written on the PGN Viewer's card, with its rule (see
[pgn-viewer](pgn-viewer.md#actions), **Read and edit**): `Read | Edit` at the
card's foot, Study opening on **Edit**, where every change autosaves, and
**Read** holding what is done on the board until saved. A change to the
study itself — a chapter renamed, moved, tagged, given a start or a training
side, chapters imported, the links a send writes — is written on Read too,
with any moves held so far. A chapter is headed by the name the list and the tab
give it, with its players, result, event and year under that; it opens on its
moves alone; **Train**,
**Game review**, **Solitaire**, **My books**, **Explorer** and **Analysis**
open under them from the card's `+`. File ▸ **Open in PGN Viewer**
shows the chapter among the study's games in the viewer; its **Open in
Study** comes back.

On Edit the strip under the moves has the glyphs and the comment field.
A move's menu includes **Add line to study…**, and can be opened by right-click, Shift+F10, or
the context-menu key while its move token is focused. Move-quality glyphs and
positional evaluations are separate groups, so choosing `±` keeps an existing
`!`. Comments retain embedded clocks, engine values and shapes. With Settings ▸ Training ▸
**Quiz markers** on (off by default), a move's menu offers **Start quiz from
this move** and **End quiz after this move**, and the strip has **Quiz starts
here** and **Quiz ends here**: `[%tstart]` / `[%tend]` in the move's comment.
With it off, a move that has a marker still shows its flag, training still
keeps to it, and the move's menu offers only **Remove quiz start** or **Remove
quiz end**.

**Game review** is the viewer's (see [pgn-viewer](pgn-viewer.md)), with
`Annotate PGN` on, so the review's marks and lines go into the chapter.
**Analyze all N games**, in the review, goes through every chapter without a
review, one after another, while the user clicks through them.

**Train** opens the shared trainer inside Study. Choose **This chapter**
or **Whole study**. **Training sides**, behind the gear and beside the count of
chapters that have none, assigns each chapter's practice side,
with **Set missing to White/Black** for bulk setup and individual overrides.
These choices are one undoable document edit and do not flip the board.
Configured chapters remain trainable when other chapters lack a side. Incomplete
games are excluded from study training.

Practice side comes from `[TrainingSide "white|black"]`, falling back to a valid
imported `[Orientation "white|black"]`. Missing or invalid metadata requires a
choice; the board's visual default is not silently treated as a training side.
Training honors quiz ranges and retains the selected scope after edits.
This is line practice, not Lichess interactive-lesson authoring.

## Save and recover

Edits use the shared session and autosave owner (held on Read). A change that
saves says nothing; a failure is in the edit strip, with the existing retry,
copy or reload paths. Save and status
messages expose live-region semantics. Chapter selection is exposed semantically
as well as visually.

Deleting a study moves its PGN into `.cap-pgn-history` below the studies
folder. **Deleted studies** is in the File menu, also when there are none
listed; while a restore is unconfirmed it stands at the foot of the sidebar as
**Deleted studies · restore pending**. It lists recoverable files with
**Restore** and **Restore as…**. Name collisions never overwrite a current
study. Unconfirmed restores retain the original operation/revision and offer
**Retry save**, even when the source recovery file has already moved. Restoring
refreshes the study list without taking the user away from the current
document.
A delete that could not finish is finished by recovery; the open
study is closed then, unless something was typed in it since.

Rename preserves the file's PGN bytes. Players' study links and prep files,
and group study links, must be updated before a linked study can be renamed
or deleted. Restoration, rename, deletion
and imports use the document store, shared recovery gate and pending-write
tracking; widgets do not write files directly.

## Data

A study is one PGN under `Documents/studies/`, with one game per chapter.
Study metadata uses `Event`, `StudyName`, `ChapterName`, `Orientation`, and
`FEN`/`SetUp` for custom starts. `Event` is written as `Study: Chapter` only
for a chapter without an event of its own; a game's real event (typed in, or
brought by an added game) is the chapter's and is kept, as on Lichess. Explicit practice choices add `TrainingSide`.
`ChapterURL` (as Lichess's export writes it) links a chapter to its Lichess
chapter; Send to Lichess reads and writes it.
Unchanged chapters keep their original text, while edits refuse incomplete
content that cannot be safely rewritten. Undo and recovery use the shared
storage system ([architecture](../ARCHITECTURE.md)). Training progress for
study lines goes to the same files as a repertoire's
([training.md](training.md)); Players links prep and group studies by path.
