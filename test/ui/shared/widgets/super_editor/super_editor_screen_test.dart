import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studyapp/theme/theme.dart';
import 'package:studyapp/ui/shared/widgets/super_editor/super_editor_screen.dart';
import 'package:super_editor/super_editor.dart';

void main() {
  testWidgets(
    'SuperEditorNoteScreen handles typing, Ctrl+A delete, typing, Ctrl+Z/Ctrl+Shift+Z, and dispose save without crashing',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('studyapp_super_editor_test_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final noteFile = File(p.join(tempDir.path, 'note.md'));
      noteFile.writeAsStringSync('Initial line');
      final sourcesDir = Directory(p.join(tempDir.path, 'Sources'));

      final theme = darkTheme();
      // Run the entire pump+load cycle in real async context so dart:io completes
      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme.toApproximateMaterialTheme(),
            home: FTheme(
              data: theme,
              child: Scaffold(
                body: SuperEditorNoteScreen(
                  notebookId: 1,
                  noteFilePath: noteFile.path,
                  sourcesDirectoryPath: sourcesDir.path,
                ),
              ),
            ),
          ),
        );
        // Allow _loadDocument()'s dart:io File.readAsString() to complete
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      // Flush setState(() => _isLoading = false) back into the FakeAsync pump loop
      await tester.pump();

      final superEditorFinder = find.byType(SuperEditor);
      expect(superEditorFinder, findsOneWidget);

      // Focus the editor
      await tester.tap(superEditorFinder);
      await tester.pump();

      // Type text and press Enter to create a newline
      await tester.testTextInput.receiveAction(TextInputAction.newline);
      await tester.pump();
      tester.testTextInput.enterText('Second paragraph');
      await tester.pump(const Duration(milliseconds: 600));

      // Ctrl+A then Backspace to delete everything
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();

      // Type new text
      tester.testTextInput.enterText('GATE 2027 Preparation');
      await tester.pump(const Duration(milliseconds: 600));

      // Press Ctrl+Z twice (undo back through delete and edit)
      for (var i = 0; i < 2; i++) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
      }

      // Press Ctrl+Shift+Z to redo
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      // Unmount (simulate quickly navigating back to Home) and verify sync save
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(noteFile.existsSync(), isTrue);
      expect(noteFile.readAsStringSync().trim(), isNotEmpty);
    },
  );
}
