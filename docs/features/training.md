# Training

Learning new lines and reviewing due ones from memory: `Train` at the foot of
the card in [Repertoires](repertoires.md), and the `Train` tab in
[Study](study.md). The user leaves with spaced-repetition progress saved per
line, and with no word or move of the file changed.

Code: `lib/features/trainer/` (`Trainer` scope and loading in `trainer.dart`,
`TrainingSelection` what Repertoires trains, `TrainingHead`, `TrainingHome` and
its rows between sittings, `TrainingChoices` behind the gear, `TrainingQueues`
what is due and new, `TrainingProgress` in `progress.dart`, `Lesson` the
sitting in `lesson.dart`, `LessonView`, `SittingRecap` and `RecapView` its end,
`DueToday` the counts over the list), pure rules in `lib/chess/training/`
(`schedule.dart` SM-2, `drill.dart` one line, `sitting_moves.dart` what a
sitting has covered, `sitting.dart`, `line_order.dart`), files in
`lib/storage/training_store.dart`, `training_progress.dart` and
`training_rows.dart`; the card on Train is `TrainingView` in
`lib/app/repertoire_views.dart`, the ways in and out
`lib/app/train_doors.dart`.

## Screen

The `Train` tab between sittings, top to bottom:

- **Scope** — `Chapter | Repertoire | Book`, the last being the opening book
  in use, and under it the name of what is trained (for the book its chip); in
  Study `This chapter | Whole study`, and `3 chapters need a training side.`
  with `Training sides` while some have none. A chapter that comes up on the
  board is what is trained; the wider scopes last while the same chapter stays
  up. With no chapter up, the repertoire last trained is offered whole. The
  scope and the name stand in the same place while the lines are read.
- **Counts** — `12 learned · 3 due · 40 untrained · 1 excluded`; those due are
  among the learned. With none due, when the next are: `5 due tomorrow`.
  Lines of paused chapters are counted apart (`· 8 paused`), for no button
  takes them.
- **Start** — `Review 3` and `Learn 10`, the filled one being what there is to
  do: Review while lines are due. With neither, `Nothing due. Click a line to
  practice it.` A paused scope has `Resume` instead.
- **The list** — a chapter's lines, or for a repertoire or book its chapters.
  Its controls come only with a list they are for: `Chapters | Lines` in the
  wider scopes, `Mistakes · n` once there are some, and a search over a list
  of more than 12 rows. A chapter's row says `12 of 40 learned · 3 due`; a
  click trains it alone, a right click has `Review this chapter`, `Learn this
  chapter` and its pause. A line's row has its name, the moves from where it
  leaves the line above and when it is due; a click trains it whether or not
  it is due, a right click has `Train this line`, `Read moves and notes`, `Mark
  learned` / `Mark untrained` (marked untrained and learned again, it has the
  schedule it had, until the app is closed) and `Exclude from training` /
  `Include in training`. A mistake's row says `Book: 3...a6 · You: 3...Nf6`; a
  click puts the position it was made in on the board and leaves the list up; it
  does nothing once the line's moves were changed and no longer go there.
- **Training options** (the gear after the counts) — what is seldom wanted, in
  the place of the list until the gear is pressed again or a choice is made:
  - `Choose lines` ticks lines for this sitting: the rows get boxes, the counts
    say `2 lines chosen`, `Review` and `Learn` take those among them, and
    `Cancel` goes back. An excluded or paused line and a model game have no
    box. Players → `Train these lines` starts a sitting over the book with
    those lines ticked, due or not, and they stay ticked after it.
  - `Review all learned lines`, ticked while it is on: the button is then
    `Review 12 learned`.
  - `List lines in`: the order they come up in training, `Course order`, or
    `Most likely first` when a generated chapter says how likely its lines are.
  - `Training sides` in Study; `Mark every line learned` and `Mark every line
    untrained`, which say how many lines that is and ask first; `Include
    excluded lines`; `Pause chapter training` or `Pause repertoire training`;
    `Reload progress`; `Training settings`.
- **Empty and failed states** — `Open a chapter from the list to train it.`;
  with no repertoires at all, `Import course PGN`; a list of repertoires that
  cannot be read says so with `Try again`, and the open chapter can still be
  trained.

In Repertoires the file's moves are a tab beside `Train`. An edit tried by
hand is answered
`Training does not change the file. Switch to Edit to change it.` Unsaved
changes held on Read are named:
`Unsaved changes in “X” are not in the training until you save them.`

Model games and lines with no moves to ask are there to be read and never
enter a queue. Pausing keeps a line's history; chapter and repertoire pauses
are remembered separately, cover lines added later and follow a file, folder or
chapter that is renamed or moved. Resuming a repertoire keeps a chapter's own pause.

In Study a chapter's side comes from `TrainingSide`, else `Orientation`, and a
chapter with neither is left out until one is chosen. Players → `Train group
study` opens the group's study (creating `Prep – {group}` from the members'
prep studies when the group has none) with `Whole study` selected.

## Learn and review

- **Learn** takes new lines (10 by default). Each move new to you is shown
  with its note and the note on the reply before it, then taken back for you to
  play; the line follows as a quiz. Moves already shown in this sitting, or held
  by a line you have learned (unless its last rating was Again), are not shown
  again.
- **Review** takes due lines, or all learned or chosen ones (all by default); a
  limit takes the soonest due. They are asked a chapter at a time, the chapter
  with the soonest line first, in the file's order.

**The verdict is on the board**: a tick on the corner of the square for a right
move, a cross for a wrong one. After a right move the reply comes 0.3 s later.

**A miss stops the lesson.** The wrong move is taken back, the right one is
drawn as an arrow, and the lesson says `You played 5.Bc4. The line plays 5.Nf3.`
with the note on that move, until you play it; Space or `Next` plays it for
you. Missed moves are asked again at the end of the line unless that is turned
off.

**Hint**, under the moves while one is asked for, circles the piece to move;
then `Show move` shows the move as after a miss. A hint counts as a miss, but
not while a line is being shown for the first time.

A line is graded from its mistakes, as Chessable grades it: Good when every move
was right, Again when any was missed (a forgotten move must come back soon; Hard
would still lengthen the interval). Finished, it says what that did: `Back in 12
days.`, or `Missed 5.Nf3. This line comes round again.`, for Again returns it to
the end of the sitting. With **Rate difficulty myself** on, the line instead
waits for Again, Hard, Good or Easy, Anki's way, each showing its interval; the
mistakes' grade is the filled button and Space takes it.

Lines of a repertoire share their first moves. Within a sitting a move
answered right in a quiz plays itself, quickly, in every later line that plays
it from the same position, so you are asked from where the line becomes new;
**Space** goes straight there. A move you miss is asked again in the next line
that has it. A line whose moves were all answered already is asked its last
one. A line that comes round after Again asks what you missed in it, or, when
you called a clean line Again, all it asked the first time. **Train this line**
asks the whole line.

A line is often named after its moves, so while one is asked from memory the
lesson is headed with its chapter; the line's name appears once it is
finished. A line being learned is named from the start.

A move that is not this line's but that another line of the scope plays from
the same position, by any move order, is not a mistake. It is not logged and
changes neither the grade nor the move's streak: the lesson says
`3.Bc4 is also in your repertoire. This line plays another move.`, takes it
back and asks again, as often as it is tried. The scope is the chapter,
repertoire, book or study as its files give it now, paused lines included,
model games not.

A study's quiz markers narrow a line: the moves before the one marked
**Start quiz from this move** (`[%tstart]`) play themselves, and the drill
stops after the one marked **End quiz after this move** (`[%tend]`). A
line without markers is drilled whole; an end marked before the start is
ignored. Markers are put on with Settings ▸ Training ▸ `Quiz markers` on (see
[Study](study.md)); those a file has count either way.

Sittings fix their set when started; a line paused meanwhile is passed over.
What each line asks is what its file gives: a move corrected on Edit, in the
middle of a sitting or while it is paused, is the move asked for from then on.
A line whose moves are the same goes on where it was, one whose moves changed
starts again keeping its misses in the moves it still has, and one that is no
longer there is not asked. Play on the board or type the move in SAN or
UCI ([typing a move](workspace.md#actions)); the next move may be typed while the reply is on its way. On Train the
board is as large as the window's height allows, in what the card leaves of the width, and
keeps that size and place from one sitting to the next.
While a lesson has the board nothing done by hand changes the document behind
it or moves its cursor, in every mode that trains ([the
rule](workspace.md#actions)). The board faces your side and engine analysis
pauses while the sitting holds it. Nothing beyond the shown moves is printed
in the lesson move list. Other answer-bearing panes start concealed, the
Traps in the list column too, and the outline has the chapters' names
alone. **Study position**, or **Reveal help and study** in an adjacent pane,
suspends the lesson and opens a scratch copy of its line at the current
position on the Analysis tab, with the engine on; exploring there never edits
the repertoire. **Read** or **Edit** at the card's foot pauses the lesson and
opens the file at its position ([Repertoires](repertoires.md#actions)).
**Resume** restores the lesson where it was and conceals answers again.

A sitting is paused, never dropped, by going to another mode, another side of
the card or closing the Train tab, and resumes with the scope it had. It goes
on over an edit, a rename or a move of its files, and a new sitting is not
started over it unasked. One that is over is left, not paused. An unfinished
line starts again after an app restart.

A line is graded and saved as soon as its last answer is given. The moves that
still play and the finished line on the board are only shown, so skipping them,
pausing or leaving there loses nothing. **Restart** does not wipe a miss:
the line stays graded Again however well the next run goes.

**The end of a sitting** says how it went (`12 lines, 9 without a mistake`) and
what is next (`Nothing more due today. 12 tomorrow.`, named for the chapter,
repertoire or study when that is all that was counted), and lists the moves
missed, `Book: 5.Nf3 · You: 5.Bc4`: a click puts the position on the board with
the right move drawn. The other tabs are open again, the engine on the position
shown. A step in the file gives the board back to it. `Review 8` is the filled
button while more is due (`Review 12 learned` when reviews take every learned
line), else `Back to lines`, with `Learn 10` beside it.

A tab picked from `+` while the card is one pane opens under the lesson, as in
the PGN Viewer. The lesson fits that half of the card: the heading, prompt,
control and footer keep their places, the moves so far take the height left
and keep the latest move in view, and a short pane drops the rating question
over the four buttons. A pane too short for even that scrolls whole.

**Space** goes on from whatever is being shown, however long it would stay by
itself: a move to learn, a correction, moves playing themselves, a finished
line; or it takes the offered grade. **1–4** rate, **↓** skips, **Escape**
leaves the lesson. Its foot has `Skip`, `Restart`, `Show line` and `Stop for
now`. `Show line` puts the whole line with its comments, read-only, over the
moves so far, with `Hide` and `Exclude`, which takes the line out through the
normal training records and goes on to the next (`Excluded “X” from training.`
with `Undo`). Leaving before a line's last answer, or before rating it
yourself, leaves its schedule unchanged; accepted writes remain owned by the
app.

## Settings and progress

**Training options → Training settings** opens the **Training** group of
Settings. **New lines per sitting** (default 10) and **Reviews per sitting**
(default 0) accept 0–1000, 0 meaning all lines; **Move delay**, how long your
move stands before the reply, is 200–2000 ms (default 300). Replay missed moves
and Rate difficulty myself are optional. They are captured for a sitting, so
changing them does not alter an active lesson. The repertoire last trained,
`Review all learned lines` and the pauses are kept in the settings too; ticked
lines are not.

The progress is four files in Documents: `repertoire_reviews.csv`,
`repertoire_review_history.csv`, `repertoire_move_progress.csv`,
`repertoire_move_attempts.jsonl`. Scheduling is SM-2 per line, in days on your
own clock that turn at four in the morning, so what is trained after midnight
belongs to the evening before: a line due on a day is due from the start of
that day, whatever the hour it was last reviewed, and one rated Again is due
at once. Training a line before it is due grows its interval only from the
days since its last review; it never shortens it or brings the due day
forward, unless that is more than a year away, as only a wrong clock leaves
it. So a second Good or Hard the same evening leaves an interval as it was,
while Easy gives one under three days its three days. The files hold due times
in UTC. Due counts are taken again when a sitting ends or is paused, when the
window is returned to and when a chapter with due lines is saved. A line whose row cannot be read is left as it
is; the others are marked, graded and counted. Line IDs are stable across
edits. The trainer binds progress to the persisted PGN revision and native
file identity from which its moves were loaded. Externally changed or replaced
files must be reopened before training; reloading progress alone cannot
authorize stale moves. A chapter with changes held on Read is trained as its
file has it, without them. Local unsaved edits retain their persisted
baseline, and an accepted workspace save advances that baseline. The store
validates that baseline before accepting each new rating or answer; already
accepted commands survive later saves and follow file moves. Study edits,
reorders and deletions pin surviving line IDs when needed, so their ratings
follow the same chapters. Writes are serialized and conflict checked; a rating
that did not save offers `Try again` on the lesson, which works the grade out
on the row as it now stands when another program changed it, and never holds up
the next sitting, a reload or a save of the chapter being trained. Saving, renaming or
deleting a chapter never waits on training: the trainer follows every change
to the files in scope, reading those that changed and the progress again under
the sitting. A chapter that cannot be read is left out of a repertoire or book
scope. Chapter/line moves retain progress through the shared document mutation
workflow. Progress, the chosen repertoire and pauses also survive [Documents
moving as a whole](../DATA_INTEGRITY.md#when-documents-moves).