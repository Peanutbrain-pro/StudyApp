import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studyapp/ui/shared/widgets/super_editor/document_history.dart';
import 'package:studyapp/ui/shared/widgets/super_editor/editor_shortcuts.dart';
import 'package:super_editor/super_editor.dart';

void main() {
  group('DocumentHistoryManager', () {
    test('undoes and redoes after typing, selecting all, deleting, and typing again', () {
      final doc = MutableDocument(
        nodes: [
          ParagraphNode(id: 'p1', text: AttributedText('Initial text')),
        ],
      );
      final composer = MutableDocumentComposer();
      final editor = createStudyAppDocumentEditor(document: doc, composer: composer);
      final history = DocumentHistoryManager(
        initialDocument: doc,
        initialSelection: composer.selection,
        coalesceWindow: Duration.zero,
      );

      doc.addListener((changeLog) {
        history.recordChange(
          document: doc,
          selection: composer.selection,
          changeLog: changeLog,
        );
      });

      // Place caret and insert a second paragraph (newline)
      editor.execute([
        const ChangeSelectionRequest(
          DocumentSelection.collapsed(
            position: DocumentPosition(nodeId: 'p1', nodePosition: TextNodePosition(offset: 12)),
          ),
          SelectionChangeType.placeCaret,
          SelectionReason.userInteraction,
        ),
        SplitParagraphRequest(
          nodeId: 'p1',
          splitPosition: const TextPosition(offset: 12),
          newNodeId: 'p2',
          replicateExistingMetadata: false,
        ),
        const InsertPlainTextAtCaretRequest('Second line'),
      ]);

      expect(doc.length, 2);

      // Select all and delete everything, then type replacement text
      editor.execute([
        ChangeSelectionRequest(
          DocumentSelection(
            base: const DocumentPosition(nodeId: 'p1', nodePosition: TextNodePosition(offset: 0)),
            extent: DocumentPosition(
              nodeId: 'p2',
              nodePosition: TextNodePosition(offset: (doc.getNodeById('p2') as TextNode).text.length),
            ),
          ),
          SelectionChangeType.expandSelection,
          SelectionReason.userInteraction,
        ),
        const DeleteSelectionRequest(TextAffinity.downstream),
        const InsertPlainTextAtCaretRequest('GATE 2027 Preparation'),
      ]);

      expect(doc.length, 1);
      expect((doc.first as TextNode).text.toPlainText(), 'GATE 2027 Preparation');

      // Undo back through delete and newline without throwing
      expect(history.undo(editor, doc, composer), isTrue);
      expect(doc.length, 2);
      expect((doc.getNodeById('p2') as TextNode).text.toPlainText(), 'Second line');

      expect(history.undo(editor, doc, composer), isTrue);
      expect(doc.length, 1);
      expect((doc.first as TextNode).text.toPlainText(), 'Initial text');

      // Redo forward
      expect(history.redo(editor, doc, composer), isTrue);
      expect(doc.length, 2);
      expect(history.redo(editor, doc, composer), isTrue);
      expect((doc.first as TextNode).text.toPlainText(), 'GATE 2027 Preparation');
    });

    test('works cleanly with EnsureTrailingParagraphReaction when undoing around ImageNode', () {
      final doc = MutableDocument(
        nodes: [
          ParagraphNode(id: 'p1', text: AttributedText('Before image')),
        ],
      );
      final composer = MutableDocumentComposer();
      final editor = createStudyAppDocumentEditor(document: doc, composer: composer);
      editor.reactionPipeline.add(const EnsureTrailingParagraphReaction());

      final history = DocumentHistoryManager(
        initialDocument: doc,
        initialSelection: composer.selection,
        coalesceWindow: Duration.zero,
      );

      doc.addListener((changeLog) {
        history.recordChange(
          document: doc,
          selection: composer.selection,
          changeLog: changeLog,
        );
      });

      // Insert an ImageNode at the end; EnsureTrailingParagraphReaction appends a trailing ParagraphNode
      editor.execute([
        InsertNodeAfterNodeRequest(
          existingNodeId: 'p1',
          newNode: ImageNode(id: 'img1', imageUrl: '/tmp/test.png'),
        ),
      ]);

      expect(doc.length, 3);
      expect(doc.last, isA<ParagraphNode>());

      // Undo back to just the initial paragraph
      expect(history.undo(editor, doc, composer), isTrue);
      expect(doc.length, 1);
      expect(doc.getNodeById('img1'), isNull);
    });

    test('safely clears selection if restored snapshot has an out-of-bounds or missing nodeId', () {
      final doc = MutableDocument(
        nodes: [
          ParagraphNode(id: 'p1', text: AttributedText('Hi')),
        ],
      );
      final composer = MutableDocumentComposer();
      final editor = createStudyAppDocumentEditor(document: doc, composer: composer);

      final invalidSnapshot = DocumentSnapshot(
        nodes: [ParagraphNode(id: 'p1', text: AttributedText('Hi'))],
        selection: const DocumentSelection.collapsed(
          position: DocumentPosition(
            nodeId: 'missing-node',
            nodePosition: TextNodePosition(offset: 99),
          ),
        ),
      );

      editor.execute([RestoreDocumentSnapshotRequest(snapshot: invalidSnapshot)]);

      expect(composer.selection, isNull);
    });
  });
}
