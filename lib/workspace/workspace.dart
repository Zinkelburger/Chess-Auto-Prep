import '../storage/settings_store.dart';
import 'analysis/engine_analysis.dart';
import 'analysis/engine_jobs.dart';
import 'book/board_book.dart';
import 'book/books.dart';
import 'book/gap_hunt.dart';
import 'book/gap_round.dart';
import 'book/repertoire_shelf.dart';
import 'book/repertoire_tree.dart';
import 'book/replies.dart';
import 'document/collection_analysis.dart';
import 'document/document_saver.dart';
import 'document/document_session.dart';
import 'explorer/explorer.dart';
import 'explorer/game_fetcher.dart';
import 'explorer/local_games.dart';
import 'explorer/opening_names.dart';
import 'review/chapter_audit.dart';
import 'review/game_review.dart';
import 'review/solitaire.dart';
import 'search/board_search.dart';
import 'search/chessdb_scores.dart';
import 'search/finds.dart';

/// The owners of the one workspace every mode shares: the document and its
/// saver, and what is worked out from where the cursor is.
///
/// Handed as one value to what lays the workspace out — the window, the
/// workspace view, the menus — so a new owner is one field here, not
/// one more parameter on each of them. A panel inside still takes only the
/// one or two owners it reads. This holds them and does not own them:
/// whoever built them disposes them.
final class Workspace {
  const Workspace({
    required this.session,
    this.inspection,
    this.jobs,
    this.review,
    this.solitaire,
    this.audit,
    this.boardBook,
    this.chessDb,
    required this.saver,
    required this.settings,
    required this.analysis,
    required this.explorer,
    required this.games,
    required this.replies,
    required this.gaps,
    required this.round,
    required this.shelf,
    required this.books,
    required this.tree,
    required this.search,
    required this.finds,
    required this.myGamesTree,
    required this.openings,
    required this.coresAvailable,
  });

  final DocumentSession session;
  final EngineJobs? jobs;
  final GameReview? review;

  /// The viewer's guess-the-move replay of the game on the board.
  final Solitaire? solitaire;

  /// The chapter's own moves checked against the engine: the Audit tab.
  final ChapterAudit? audit;

  /// What the book in use says about the game on the board.
  final BoardBook? boardBook;
  final CollectionAnalysis? inspection;

  /// ChessDB's word on the moves at the board, for the Expectimax table.
  final ChessDbScores? chessDb;

  /// The same workspace while the collection's scratch tab owns the board.
  /// Only its document views are shown; source explorer/book owners stay parked.
  Workspace get inspecting => inspection == null
      ? this
      : Workspace(
          session: inspection!.session,
          saver: inspection!.saver,
          analysis: inspection!.engine,
          settings: settings,
          jobs: jobs,
          explorer: explorer,
          games: games,
          replies: replies,
          gaps: gaps,
          round: round,
          shelf: shelf,
          books: books,
          tree: tree,
          search: search,
          finds: finds,
          myGamesTree: myGamesTree,
          openings: openings,
          coresAvailable: coresAvailable,
        );
  final DocumentSaver saver;
  final SettingsStore settings;
  final EngineAnalysis analysis;
  final Explorer explorer;

  /// Keeps a game the explorer lists as a file, to open it.
  final GameFetcher games;
  final Replies replies;
  final GapHunt gaps;

  /// The guided way through those gaps.
  final GapRound round;

  /// Every repertoire file, indexed by position: the explorer's Book and My games
  /// read the same one.
  final RepertoireShelf shelf;

  /// The user's books: what the explorer's Book, My games and the trainer
  /// read the repertoires through.
  final Books books;

  /// The user's own repertoires, looked up by position: the explorer's Book.
  final RepertoireTree tree;
  final BoardSearch search;

  /// What the searches have pointed out: the Traps list.
  final Finds finds;

  /// The user's saved games as one opening tree: the explorer's
  /// `My games`, read again when their games change.
  final LocalGames myGamesTree;

  /// The bundled opening names: the reading header's and the explorer's.
  final OpeningNames openings;

  /// The cores this computer has: the most the engine pane offers.
  final int coresAvailable;
}
