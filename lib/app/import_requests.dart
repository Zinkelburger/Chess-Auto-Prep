part of 'workspace_requests.dart';

/// The requests that make a repertoire of a file or of the clipboard and
/// open it on its first chapter.
///
/// A complete part of [WorkspaceRequests], whose tickets and status bar they
/// go through like every other request.
final class ImportRequests {
  ImportRequests._(this._requests);

  final WorkspaceRequests _requests;

  /// The desktop's file dialog, then the file as a new repertoire named
  /// after it, opened on its first chapter. No form: the name is changed
  /// from the list, and the side is asked when the chapter opens if the
  /// file did not say.
  Future<RequestResult> importFile() async {
    final ticket = _requests._nextRequest();
    final result = await _requests._library.importFile();
    if (ticket.overtaken) return const RequestDropped();
    if (result == null) return _requests._nothingUp(const RequestDropped());
    return _imported(ticket, result, name: 'that file');
  }

  /// The clipboard as a new repertoire, the same way.
  Future<RequestResult> pasteRepertoire() async {
    final ticket = _requests._nextRequest();
    final text = await _requests._input.clipboard() ?? '';
    if (ticket.overtaken) return const RequestDropped();
    return _importPasted(ticket, text.trim());
  }

  Future<RequestResult> _importPasted(Ticket ticket, String text) async {
    if (text.isEmpty) {
      return _requests._nothingUp(
        _requests._refused('Nothing to paste: copy a PGN first.'),
      );
    }
    final result = await _requests._library.importText(
      text,
      name: Library.pastedName,
    );
    if (ticket.overtaken) return const RequestDropped();
    return _imported(ticket, result, name: Library.pastedName);
  }

  Future<RequestResult> _imported(
    Ticket ticket,
    LibraryResult result, {
    required String name,
  }) {
    if (result is LibraryAdded) {
      return _requests._inLibrary
          ? _requests._open(ticket, result.first)
          : _requests._openIn(Mode.repertoires, ticket, result.first);
    }
    final sentence = libraryMessage(
      result,
      thing: 'repertoire',
      name: name,
      failed: 'Could not import the repertoire.',
    );
    if (sentence != null) {
      return _requests._nothingUp(_requests._refused(sentence));
    }
    _requests.say(null);
    return _requests._nothingUp(const RequestDropped());
  }
}
