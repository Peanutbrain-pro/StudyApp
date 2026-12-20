import 'package:super_editor/super_editor.dart';

/// An immutable point-in-time snapshot of a [Document] and its [DocumentSelection].
class DocumentSnapshot {
  final List<DocumentNode> nodes;
  final DocumentSelection? selection;

  const DocumentSnapshot({
    required this.nodes,
    required this.selection,
  });
}

/// Snapshot-based undo/redo history for [SuperEditor].
///
/// Replaces [SuperEditor]'s built-in command-replay history (`isHistoryEnabled: true`),
/// which can throw `No such position in document` or `Null check operator used on a null value`
/// when replaying structural edits or reactions against stale selections.
class DocumentHistoryManager {
  final int maxEntries;
  final Duration coalesceWindow;

  final List<DocumentSnapshot> _undoStack = [];
  final List<DocumentSnapshot> _redoStack = [];
  DateTime? _lastEditTime;
  bool _lastEditWasCoalesceable = false;
  bool _isRestoring = false;

  DocumentHistoryManager({
    required Document initialDocument,
    DocumentSelection? initialSelection,
    this.maxEntries = 100,
    this.coalesceWindow = const Duration(milliseconds: 500),
  }) {
    _undoStack.add(
      DocumentSnapshot(
        nodes: _cloneNodes(initialDocument),
        selection: initialSelection,
      ),
    );
  }

  bool get canUndo => _undoStack.length > 1;
  bool get canRedo => _redoStack.isNotEmpty;

  /// Records a new document state after a non-history edit.
  void recordChange({
    required Document document,
    required DocumentSelection? selection,
    required DocumentChangeLog changeLog,
  }) {
    if (_isRestoring) return;

    // Ignore no-op notifications that didn't change document content.
    if (changeLog.changes.isEmpty) return;

    final now = DateTime.now();
    final isCoalesceable = _isSingleNodeTextEdit(changeLog);
    final snapshot = DocumentSnapshot(
      nodes: _cloneNodes(document),
      selection: selection,
    );

    final shouldCoalesce =
        isCoalesceable &&
        _lastEditWasCoalesceable &&
        _lastEditTime != null &&
        now.difference(_lastEditTime!) <= coalesceWindow &&
        _undoStack.length > 1;

    if (shouldCoalesce) {
      _undoStack[_undoStack.length - 1] = snapshot;
    } else {
      _undoStack.add(snapshot);
      if (_undoStack.length > maxEntries) {
        _undoStack.removeAt(0);
      }
    }

    _redoStack.clear();
    _lastEditTime = now;
    _lastEditWasCoalesceable = isCoalesceable;
  }

  /// Updates the latest snapshot's selection when the user moves the caret
  /// or changes selection without editing the document.
  void updateSelection(DocumentSelection? selection) {
    if (_isRestoring || selection == null || _undoStack.isEmpty) return;

    final latest = _undoStack.last;
    _undoStack[_undoStack.length - 1] = DocumentSnapshot(
      nodes: latest.nodes,
      selection: selection,
    );
  }

  /// Restores the previous snapshot onto [editor].
  bool undo(Editor editor, MutableDocument document, MutableDocumentComposer composer) {
    if (!canUndo) return false;

    final current = _undoStack.removeLast();
    _redoStack.add(current);
    _restore(_undoStack.last, editor);
    _lastEditWasCoalesceable = false;
    return true;
  }

  /// Re-applies the most recently undone snapshot onto [editor].
  bool redo(Editor editor, MutableDocument document, MutableDocumentComposer composer) {
    if (!canRedo) return false;

    final next = _redoStack.removeLast();
    _undoStack.add(next);
    _restore(next, editor);
    _lastEditWasCoalesceable = false;
    return true;
  }

  void _restore(DocumentSnapshot snapshot, Editor editor) {
    _isRestoring = true;
    try {
      editor.execute([
        RestoreDocumentSnapshotRequest(snapshot: snapshot),
      ]);
    } finally {
      _isRestoring = false;
    }
  }

  static bool _isSingleNodeTextEdit(DocumentChangeLog changeLog) {
    var textEditCount = 0;
    for (final change in changeLog.changes) {
      if (change is NodeInsertedEvent || change is NodeRemovedEvent || change is NodeMovedEvent) {
        return false;
      }
      if (change is NodeChangeEvent) {
        textEditCount++;
      }
    }
    return textEditCount == 1;
  }

  static List<DocumentNode> _cloneNodes(Document document) {
    return [
      for (final node in document)
        node is TextNode ? node.copy() : node.copyWithAddedMetadata(const {}),
    ];
  }
}

/// Request to replace the entire document's nodes and selection with a [DocumentSnapshot].
class RestoreDocumentSnapshotRequest implements EditRequest {
  final DocumentSnapshot snapshot;

  const RestoreDocumentSnapshotRequest({required this.snapshot});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RestoreDocumentSnapshotRequest &&
          runtimeType == other.runtimeType &&
          snapshot == other.snapshot;

  @override
  int get hashCode => snapshot.hashCode;
}

/// Command that atomically applies a [DocumentSnapshot] and validates its selection.
class RestoreDocumentSnapshotCommand extends EditCommand {
  final DocumentSnapshot snapshot;

  const RestoreDocumentSnapshotCommand({required this.snapshot});

  @override
  void execute(EditContext context, CommandExecutor executor) {
    final document = context.document;
    final composer = context.composer;

    final oldNodes = List<DocumentNode>.from(document);
    final oldSelection = composer.selection;

    document.clear();
    final clonedNodes = [
      for (final node in snapshot.nodes)
        node is TextNode ? node.copy() : node.copyWithAddedMetadata(const {}),
    ];
    for (final node in clonedNodes) {
      document.add(node);
    }

    final events = <EditEvent>[
      for (final oldNode in oldNodes) DocumentEdit(NodeRemovedEvent(oldNode.id, oldNode)),
      for (var i = 0; i < clonedNodes.length; i++)
        DocumentEdit(NodeInsertedEvent(clonedNodes[i].id, i)),
    ];

    final targetSelection = _validateSelection(document, snapshot.selection);
    if (targetSelection != null) {
      composer.setSelectionWithReason(targetSelection, SelectionReason.userInteraction);
    } else {
      composer.clearSelection();
    }

    if (oldSelection != composer.selection) {
      events.add(
        SelectionChangeEvent(
          oldSelection: oldSelection,
          newSelection: composer.selection,
          changeType: SelectionChangeType.placeCaret,
          reason: SelectionReason.userInteraction,
        ),
      );
    }

    executor.logChanges(events);
  }

  static DocumentSelection? _validateSelection(
    Document document,
    DocumentSelection? selection,
  ) {
    if (selection == null) return null;
    if (_isValidPosition(document, selection.base) &&
        _isValidPosition(document, selection.extent)) {
      return selection;
    }
    return null;
  }

  static bool _isValidPosition(Document document, DocumentPosition position) {
    final node = document.getNodeById(position.nodeId);
    return node != null && node.containsPosition(position.nodePosition);
  }
}

/// Registers [RestoreDocumentSnapshotRequest] on an [Editor] created with [createDefaultDocumentEditor].
Editor createStudyAppDocumentEditor({
  required MutableDocument document,
  required MutableDocumentComposer composer,
}) {
  final editor = createDefaultDocumentEditor(
    document: document,
    composer: composer,
    isHistoryEnabled: false,
  );
  editor.requestHandlers.insert(
    0,
    (editor, request) => request is RestoreDocumentSnapshotRequest
        ? RestoreDocumentSnapshotCommand(snapshot: request.snapshot)
        : null,
  );
  return editor;
}
