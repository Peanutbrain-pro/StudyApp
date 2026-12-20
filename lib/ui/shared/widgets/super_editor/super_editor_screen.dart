import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as p;
import 'package:studyapp/ui/shared/widgets/super_editor/code_block.dart';
import 'package:super_editor/super_editor.dart';

import 'document_history.dart';
import 'editor_shortcuts.dart';
import 'editor_theme.dart';
import 'editor_toolbar.dart';
import 'resizable_image.dart';

/// A native Flutter rich text document editor screen using [SuperEditor].
class SuperEditorNoteScreen extends StatefulWidget {
  final int notebookId;
  final String noteFilePath;
  final String sourcesDirectoryPath;
  final String? fontFamily;
  final ValueChanged<String>? onContentChanged;

  const SuperEditorNoteScreen({
    super.key,
    required this.notebookId,
    required this.noteFilePath,
    required this.sourcesDirectoryPath,
    this.fontFamily,
    this.onContentChanged,
  });

  @override
  State<SuperEditorNoteScreen> createState() => _SuperEditorNoteScreenState();
}

class _SuperEditorNoteScreenState extends State<SuperEditorNoteScreen> {
  final _documentLayoutKey = GlobalKey();
  MutableDocument? _document;
  late MutableDocumentComposer _composer;
  late Editor _editor;
  late CommonEditorOperations _commonOps;
  DocumentHistoryManager? _historyManager;
  bool _isLoading = true;
  Timer? _debounceSaveTimer;
  String _lastSavedMarkdown = '';
  final Map<String, void Function({required bool fromBottom})> _codeBlockFocusHandlers = {};
  // String? _lastSelectedNodeId;
  final FocusNode _editorFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _loadDocument();
  }

  @override
  void didUpdateWidget(SuperEditorNoteScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.noteFilePath != widget.noteFilePath) {
      _debounceSaveTimer?.cancel();
      _saveCurrentDocumentSync();
      _loadDocument();
    }
  }

  @override
  void dispose() {
    _debounceSaveTimer?.cancel();
    _saveCurrentDocumentSync();
    if (_document != null) {
      _document!.removeListener(_onDocumentChanged);
    }
    _editor.dispose();
    _composer.selectionNotifier.removeListener(_handleComposerSelectionChanged);
    _composer.dispose();
    _editorFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadDocument() async {
    setState(() => _isLoading = true);

    String markdownContent = '';
    if (widget.noteFilePath.isNotEmpty) {
      final file = File(widget.noteFilePath);
      if (await file.exists()) {
        try {
          markdownContent = await file.readAsString();
        } catch (e) {
          debugPrint('Error reading note markdown file: $e');
        }
      }
    }

    _lastSavedMarkdown = markdownContent;

    // Parse markdown to MutableDocument
    MutableDocument doc;
    if (markdownContent.trim().isEmpty) {
      doc = MutableDocument(
        nodes: [ParagraphNode(id: Editor.createNodeId(), text: AttributedText())],
      );
    } else {
      try {
        doc = deserializeMarkdownToDocument(
          markdownContent,
          customElementToNodeConverters: [CodeBlockElementToNodeConverter()],
        );
        if (doc.isEmpty) {
          doc = MutableDocument(
            nodes: [ParagraphNode(id: Editor.createNodeId(), text: AttributedText())],
          );
        } else {
          // Restore image alignment from URL hash fragments if present
          for (int i = 0; i < doc.nodeCount; i++) {
            final node = doc.getNodeAt(i);
            if (node is ImageNode) {
              String align = 'center';
              if (node.imageUrl.contains('#left')) {
                align = 'left';
              } else if (node.imageUrl.contains('#right')) {
                align = 'right';
              }
              final meta = Map<String, dynamic>.from(node.metadata);
              meta['textAlign'] = align;
              doc.replaceNodeById(
                node.id,
                ImageNode(
                  id: node.id,
                  imageUrl: node.imageUrl,
                  altText: node.altText,
                  expectedBitmapSize: node.expectedBitmapSize,
                  metadata: meta,
                ),
              );
            }
          }
        }
      } catch (e) {
        debugPrint('Error deserializing markdown: $e. Falling back to plain text.');
        doc = MutableDocument(
          nodes: [ParagraphNode(id: Editor.createNodeId(), text: AttributedText(markdownContent))],
        );
      }
    }

    // Ensure document never ends on a non-text block (such as an image)
    if (doc.isNotEmpty && doc.last is! TextNode) {
      doc.insertNodeAt(doc.nodeCount, ParagraphNode(id: Editor.createNodeId(), text: AttributedText()));
    }

    _document = doc;
    _composer = MutableDocumentComposer();
    _composer.selectionNotifier.addListener(_handleComposerSelectionChanged);
    _editor = createStudyAppDocumentEditor(document: _document!, composer: _composer);
    _editor.reactionPipeline.add(const CodeBlockConversionReaction());
    // _editor.reactionPipeline.add(const MathBlockConversionReaction());
    _editor.reactionPipeline.add(const EnsureTrailingParagraphReaction());
    _historyManager = DocumentHistoryManager(
      initialDocument: _document!,
      initialSelection: _composer.selection,
    );
    _commonOps = CommonEditorOperations(
      editor: _editor,
      document: _document!,
      composer: _composer,
      documentLayoutResolver: () => _documentLayoutKey.currentState as DocumentLayout,
    );

    // Listen for changes to auto-save with debounce
    _document!.addListener(_onDocumentChanged);

    // Let any active route entrance transition finish before mounting the editor tree.
    final routeAnimation = mounted ? ModalRoute.of(context)?.animation : null;
    if (routeAnimation != null && routeAnimation.status == AnimationStatus.forward) {
      final completer = Completer<void>();
      void onStatus(AnimationStatus status) {
        if (status != AnimationStatus.forward && !completer.isCompleted) {
          routeAnimation.removeStatusListener(onStatus);
          completer.complete();
        }
      }

      routeAnimation.addStatusListener(onStatus);
      await completer.future;
    }

    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  void _handleComposerSelectionChanged() {
    final selection = _composer.selection;
    if (selection == null) {
      // _lastSelectedNodeId = null;
      return;
    }

    _historyManager?.updateSelection(selection);

    // final nodeId = selection.extent.nodeId;
    // final node = _document?.getNodeById(nodeId);

    // if (selection.isCollapsed &&
    //     node is CodeBlockNode &&
    //     _lastSelectedNodeId != null &&
    //     _lastSelectedNodeId != nodeId) {
    //   final prevIndex = _lastSelectedNodeId != null ? _document!.getNodeIndexById(_lastSelectedNodeId!) : -1;
    //   final blockIndex = _document!.getNodeIndexById(nodeId);
    //   final fromBottom = prevIndex != -1 && prevIndex > blockIndex;
    //   _lastSelectedNodeId = nodeId;
    //
    //   WidgetsBinding.instance.addPostFrameCallback((_) {
    //     _codeBlockFocusHandlers[nodeId]?.call(fromBottom: fromBottom);
    //   });
    //   return;
    // }

    // _lastSelectedNodeId = nodeId;
  }

  void _onDocumentChanged(DocumentChangeLog changeLog) {
    if (_document != null) {
      _historyManager?.recordChange(
        document: _document!,
        selection: _composer.selection,
        changeLog: changeLog,
      );
    }
    _debounceSaveTimer?.cancel();
    _debounceSaveTimer = Timer(const Duration(milliseconds: 750), _triggerSave);
  }

  void _triggerSave() {
    if (_document == null) return;

    try {
      final markdown = serializeDocumentToMarkdown(
        _document!,
        customNodeSerializers: [const CodeBlockSerializer()],
      );
      if (markdown != _lastSavedMarkdown) {
        _lastSavedMarkdown = markdown;
        _saveMarkdownToFile(markdown);
        widget.onContentChanged?.call(markdown);
      }
    } catch (e) {
      debugPrint('Error serializing document to markdown: $e');
    }
  }

  void _saveMarkdownToFile(String markdown) async {
    if (widget.noteFilePath.isEmpty) return;

    try {
      final file = File(widget.noteFilePath);
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }
      await file.writeAsString(markdown);
    } catch (e) {
      debugPrint('Error writing markdown note file: $e');
    }
  }

  void _saveCurrentDocumentSync() {
    if (_document == null || widget.noteFilePath.isEmpty) return;

    try {
      final markdown = serializeDocumentToMarkdown(
        _document!,
        customNodeSerializers: [const CodeBlockSerializer()],
      );
      if (markdown != _lastSavedMarkdown) {
        _lastSavedMarkdown = markdown;
        final file = File(widget.noteFilePath);
        if (!file.parent.existsSync()) {
          file.parent.createSync(recursive: true);
        }
        file.writeAsStringSync(markdown);
        widget.onContentChanged?.call(markdown);
      }
    } catch (e) {
      debugPrint('Error sync-saving markdown note file: $e');
    }
  }

  void _handleResizeImage(String nodeId, int? width, int? height) {
    if (_document == null) return;
    final oldNode = _document!.getNodeById(nodeId);
    if (oldNode is! ImageNode) return;

    final newNode = ImageNode(
      id: oldNode.id,
      imageUrl: oldNode.imageUrl,
      altText: oldNode.altText,
      expectedBitmapSize: width != null ? ExpectedSize(width, height) : null,
      metadata: Map<String, dynamic>.from(oldNode.metadata),
    );

    _editor.execute([ReplaceNodeRequest(existingNodeId: oldNode.id, newNode: newNode)]);
  }

  void _handleAlignmentChanged(String nodeId, String alignment) {
    if (_document == null) return;
    final oldNode = _document!.getNodeById(nodeId);
    if (oldNode is! ImageNode) return;

    final cleanUrl = oldNode.imageUrl.replaceAll(RegExp(r'#(left|right|center)$'), '');
    final newUrl = alignment == 'center' ? cleanUrl : '$cleanUrl#$alignment';

    final updatedMetadata = Map<String, dynamic>.from(oldNode.metadata);
    updatedMetadata['textAlign'] = alignment;

    final newNode = ImageNode(
      id: oldNode.id,
      imageUrl: newUrl,
      altText: oldNode.altText,
      expectedBitmapSize: oldNode.expectedBitmapSize,
      metadata: updatedMetadata,
    );

    _editor.execute([ReplaceNodeRequest(existingNodeId: oldNode.id, newNode: newNode)]);
  }

  void _selectImageNode(String nodeId) {
    _editor.execute([
      ChangeSelectionRequest(
        DocumentSelection(
          base: DocumentPosition(
            nodeId: nodeId,
            nodePosition: const UpstreamDownstreamNodePosition.upstream(),
          ),
          extent: DocumentPosition(
            nodeId: nodeId,
            nodePosition: const UpstreamDownstreamNodePosition.downstream(),
          ),
        ),
        SelectionChangeType.placeCaret,
        SelectionReason.userInteraction,
      ),
    ]);
  }

  void _deselectNode() {
    _editor.execute([const ClearSelectionRequest()]);
  }

  void _handleDeleteImage(String nodeId) {
    if (_document == null) return;
    if (_document!.nodeCount <= 1) {
      _editor.execute([ReplaceNodeWithEmptyParagraphWithCaretRequest(nodeId: nodeId)]);
    } else {
      _editor.execute([DeleteNodeRequest(nodeId: nodeId)]);
    }
  }

  ExecutionInstruction _handleUndoRedoShortcut({
    required SuperEditorContext editContext,
    required KeyEvent keyEvent,
  }) {
    if (_document == null || _historyManager == null) {
      return ExecutionInstruction.continueExecution;
    }
    if (keyEvent is! KeyDownEvent && keyEvent is! KeyRepeatEvent) {
      return ExecutionInstruction.continueExecution;
    }
    if (!keyEvent.isPrimaryShortcutKeyPressed || HardwareKeyboard.instance.isAltPressed) {
      return ExecutionInstruction.continueExecution;
    }

    final isShift = HardwareKeyboard.instance.isShiftPressed;
    if (keyEvent.logicalKey == LogicalKeyboardKey.keyZ) {
      if (isShift) {
        _historyManager!.redo(_editor, _document!, _composer);
      } else {
        _historyManager!.undo(_editor, _document!, _composer);
      }
      return ExecutionInstruction.haltExecution;
    }

    if (!isShift &&
        (keyEvent.logicalKey == LogicalKeyboardKey.keyR || keyEvent.logicalKey == LogicalKeyboardKey.keyY)) {
      _historyManager!.redo(_editor, _document!, _composer);
      return ExecutionInstruction.haltExecution;
    }

    return ExecutionInstruction.continueExecution;
  }

  ExecutionInstruction _handleCodeBlockArrowEntry({
    required SuperEditorContext editContext,
    required KeyEvent keyEvent,
  }) {
    if (_document == null || _historyManager == null) {
      return ExecutionInstruction.continueExecution;
    }
    if (keyEvent is! KeyDownEvent && keyEvent is! KeyRepeatEvent) {
      return ExecutionInstruction.continueExecution;
    }
    if (keyEvent.isPrimaryShortcutKeyPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isShiftPressed) {
      return ExecutionInstruction.continueExecution;
    }

    final selection = editContext.composer.selection;
    if (selection == null || !selection.isCollapsed) {
      return .continueExecution;
    }
    final node = editContext.document.getNodeById(selection.extent.nodeId);
    if (node is! CodeBlockNode) {
      return .continueExecution;
    }
    final pos = selection.extent.nodePosition;
    if (keyEvent.logicalKey == LogicalKeyboardKey.arrowRight &&
        pos == const UpstreamDownstreamNodePosition.upstream()) {
      _codeBlockFocusHandlers[node.id]?.call(fromBottom: false);
      return .haltExecution;
    }
    if (keyEvent.logicalKey == LogicalKeyboardKey.arrowLeft &&
        pos == const UpstreamDownstreamNodePosition.downstream()) {
      _codeBlockFocusHandlers[node.id]?.call(fromBottom: true);
      return .haltExecution;
    }
    return .continueExecution;
  }

  void _moveCaretAroundBlock(String nodeId, bool isBefore) {
    if (_document == null) return;
    final nodeIndex = _document!.getNodeIndexById(nodeId);
    if (nodeIndex == -1) return;

    if (isBefore) {
      if (nodeIndex > 0) {
        final prevNode = _document!.getNodeAt(nodeIndex - 1);
        if (prevNode is CodeBlockNode) {
          // _codeBlockFocusHandlers[prevNode.id]?.call(fromBottom: true);
          _editor.execute([
            ChangeSelectionRequest(
              DocumentSelection.collapsed(
                position: DocumentPosition(
                  nodeId: prevNode.id,
                  nodePosition: const UpstreamDownstreamNodePosition.upstream(),
                ),
              ),
              .placeCaret,
              SelectionReason.userInteraction,
            ),
          ]);
          _editorFocusNode.requestFocus();
          return;
        }
        if (prevNode is TextNode) {
          _placeCaretAtEndOfTextNode(prevNode.id);
          return;
        }
      }
      final newParagraph = ParagraphNode(id: Editor.createNodeId(), text: AttributedText());
      _editor.execute([
        InsertNodeBeforeNodeRequest(existingNodeId: nodeId, newNode: newParagraph),
        ChangeSelectionRequest(
          DocumentSelection.collapsed(
            position: DocumentPosition(
              nodeId: newParagraph.id,
              nodePosition: const TextNodePosition(offset: 0),
            ),
          ),
          SelectionChangeType.placeCaret,
          SelectionReason.userInteraction,
        ),
      ]);
      _editorFocusNode.requestFocus();
    } else {
      if (nodeIndex < _document!.nodeCount - 1) {
        final nextNode = _document!.getNodeAt(nodeIndex + 1);
        if (nextNode is CodeBlockNode) {
          // _codeBlockFocusHandlers[nextNode.id]?.call(fromBottom: false);
          _editor.execute([
            ChangeSelectionRequest(
              DocumentSelection.collapsed(
                position: DocumentPosition(
                  nodeId: nextNode.id,
                  nodePosition: const UpstreamDownstreamNodePosition.upstream(),
                ),
              ),
              .placeCaret,
              SelectionReason.userInteraction,
            ),
          ]);
          _editorFocusNode.requestFocus();
          return;
        }
        if (nextNode is TextNode) {
          _placeCaretAtStartOfTextNode(nextNode.id);
          return;
        }
      }
      final newParagraph = ParagraphNode(id: Editor.createNodeId(), text: AttributedText());
      _editor.execute([
        InsertNodeAfterNodeRequest(existingNodeId: nodeId, newNode: newParagraph),
        ChangeSelectionRequest(
          DocumentSelection.collapsed(
            position: DocumentPosition(
              nodeId: newParagraph.id,
              nodePosition: const TextNodePosition(offset: 0),
            ),
          ),
          SelectionChangeType.placeCaret,
          SelectionReason.userInteraction,
        ),
      ]);
      _editorFocusNode.requestFocus();
    }
  }

  void _placeCaretAtStartOfTextNode(String nodeId) {
    _editor.execute([
      ChangeSelectionRequest(
        DocumentSelection.collapsed(
          position: DocumentPosition(nodeId: nodeId, nodePosition: const TextNodePosition(offset: 0)),
        ),
        SelectionChangeType.placeCaret,
        SelectionReason.userInteraction,
      ),
    ]);

    _editorFocusNode.requestFocus();
  }

  void _placeCaretAtEndOfTextNode(String nodeId) {
    final node = _document?.getNodeById(nodeId);
    final textLength = node is TextNode ? node.text.length : 0;
    _editor.execute([
      ChangeSelectionRequest(
        DocumentSelection.collapsed(
          position: DocumentPosition(
            nodeId: nodeId,
            nodePosition: TextNodePosition(offset: textLength),
          ),
        ),
        SelectionChangeType.placeCaret,
        SelectionReason.userInteraction,
      ),
    ]);

    _editorFocusNode.requestFocus();
  }

  ExecutionInstruction _customPasteKeyboardAction({
    required SuperEditorContext editContext,
    required KeyEvent keyEvent,
  }) {
    if (keyEvent is! KeyDownEvent && keyEvent is! KeyRepeatEvent) {
      return ExecutionInstruction.continueExecution;
    }

    if (!keyEvent.isPrimaryShortcutKeyPressed || keyEvent.logicalKey != LogicalKeyboardKey.keyV) {
      return ExecutionInstruction.continueExecution;
    }

    if (editContext.composer.selection == null) {
      return ExecutionInstruction.continueExecution;
    }

    _handlePaste(editContext);
    return ExecutionInstruction.haltExecution;
  }

  Future<void> _handlePaste(SuperEditorContext editContext) async {
    // 1. Check for raw image bytes (e.g. screenshot or copied image from browser)
    try {
      final imageBytes = await Pasteboard.image;
      if (imageBytes != null && imageBytes.isNotEmpty) {
        await _insertImageBytes(imageBytes);
        return;
      }
    } catch (e) {
      debugPrint('Pasteboard image read error: $e');
    }

    // 2. Check for copied files from file manager
    try {
      final files = await Pasteboard.files();
      if (files.isNotEmpty) {
        final imageExtensions = {'.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp', '.svg'};
        final imageFile = files.firstWhere(
          (f) => imageExtensions.contains(p.extension(f).toLowerCase()),
          orElse: () => '',
        );
        if (imageFile.isNotEmpty) {
          await _insertImageFromFile(File(imageFile));
          return;
        }
      }
    } catch (e) {
      debugPrint('Pasteboard files read error: $e');
    }

    // 3. Check for text that might be an image path or URL
    try {
      final text = await Pasteboard.text;
      if (text != null && text.trim().isNotEmpty) {
        final trimmed = text.trim();
        final imageExtensions = {'.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp', '.svg'};

        if (File(trimmed).existsSync() && imageExtensions.contains(p.extension(trimmed).toLowerCase())) {
          await _insertImageFromFile(File(trimmed));
          return;
        }

        if (trimmed.startsWith('file://')) {
          final uri = Uri.tryParse(trimmed);
          if (uri != null) {
            final file = File(uri.toFilePath());
            if (file.existsSync() && imageExtensions.contains(p.extension(file.path).toLowerCase())) {
              await _insertImageFromFile(file);
              return;
            }
          }
        }

        if ((trimmed.startsWith('http://') || trimmed.startsWith('https://')) &&
            imageExtensions.contains(p.extension(Uri.tryParse(trimmed)?.path ?? '').toLowerCase())) {
          _insertImageNode(trimmed);
          return;
        }
      }
    } catch (e) {
      debugPrint('Pasteboard text inspection error: $e');
    }

    // 4. Default: delegate to standard text paste
    editContext.commonOps.paste();
  }

  Future<void> _insertImageBytes(Uint8List bytes) async {
    final sourcesDir = Directory(widget.sourcesDirectoryPath);
    if (!await sourcesDir.exists()) {
      await sourcesDir.create(recursive: true);
    }

    final fileName = 'pasted_img_${DateTime.now().millisecondsSinceEpoch}.png';
    final destinationFile = File(p.join(sourcesDir.path, fileName));
    await destinationFile.writeAsBytes(bytes);
    _insertImageNode(destinationFile.path);
  }

  Future<void> _insertImageFromFile(File file) async {
    final sourcesDir = Directory(widget.sourcesDirectoryPath);
    if (!await sourcesDir.exists()) {
      await sourcesDir.create(recursive: true);
    }

    final fileName = p.basename(file.path);
    final destinationFile = File(p.join(sourcesDir.path, fileName));
    try {
      await file.copy(destinationFile.path);
    } catch (e) {
      debugPrint('Error copying image file: $e');
    }
    _insertImageNode(destinationFile.path);
  }

  void _insertImageNode(String imagePath) {
    final selection = _composer.selection;
    String targetNodeId;
    if (selection != null) {
      targetNodeId = selection.extent.nodeId;
    } else if (_document != null && _document!.isNotEmpty) {
      targetNodeId = _document!.last.id;
    } else {
      return;
    }

    final imageNode = ImageNode(id: Editor.createNodeId(), imageUrl: imagePath);
    final trailingParagraph = ParagraphNode(id: Editor.createNodeId(), text: AttributedText());

    _editor.execute([
      InsertNodeAfterNodeRequest(existingNodeId: targetNodeId, newNode: imageNode),
      InsertNodeAfterNodeRequest(existingNodeId: imageNode.id, newNode: trailingParagraph),
      ChangeSelectionRequest(
        DocumentSelection.collapsed(
          position: DocumentPosition(
            nodeId: trailingParagraph.id,
            nodePosition: const TextNodePosition(offset: 0),
          ),
        ),
        SelectionChangeType.insertContent,
        SelectionReason.userInteraction,
      ),
    ]);
  }

  Future<void> _handleImageInsert() async {
    final result = await FilePicker.pickFile(type: FileType.image);
    if (result == null || result.path == null) return;
    await _insertImageFromFile(File(result.path!));
  }

  Widget _buildCustomImage(BuildContext context, String imageUrl) {
    final effectivePath = imageUrl.replaceAll(RegExp(r'#(left|right|center)$'), '');
    Widget imageWidget;
    if (effectivePath.startsWith('http://') || effectivePath.startsWith('https://')) {
      imageWidget = Image.network(
        effectivePath,
        fit: BoxFit.contain,
        errorBuilder: (context, error, stackTrace) => _buildImageError(effectivePath),
      );
    } else {
      // Local file image
      final file = File(effectivePath);
      if (file.existsSync()) {
        imageWidget = Image.file(
          file,
          fit: BoxFit.contain,
          errorBuilder: (context, error, stackTrace) => _buildImageError(effectivePath),
        );
      } else {
        // Try relative to sourcesDirectoryPath
        final relativeFile = File(p.join(widget.sourcesDirectoryPath, p.basename(effectivePath)));
        if (relativeFile.existsSync()) {
          imageWidget = Image.file(
            relativeFile,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stackTrace) => _buildImageError(effectivePath),
          );
        } else {
          imageWidget = _buildImageError(effectivePath);
        }
      }
    }

    return ClipRRect(borderRadius: BorderRadius.circular(8), child: imageWidget);
  }

  Widget _buildImageError(String path) {
    final colors = context.theme.colors;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.card,
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(FLucideIcons.imageOff, size: 18, color: colors.mutedForeground),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              'Image not found: ${p.basename(path)}',
              style: TextStyle(fontSize: 12, color: colors.mutedForeground),
            ),
          ),
        ],
      ),
    );
  }

  void _handleMathSourceChanged(String nodeId, String newSource) {
    if (_document == null) return;
    final oldNode = _document!.getNodeById(nodeId);
    if (oldNode is! CodeBlockNode || oldNode.source == newSource) return;

    final newNode = CodeBlockNode(
      id: oldNode.id,
      source: newSource,
      syntax: oldNode.syntax,
      metadata: Map<String, dynamic>.from(oldNode.metadata),
    );
    _editor.execute([ReplaceNodeRequest(existingNodeId: oldNode.id, newNode: newNode)]);
  }

  void _handleMathSyntaxChanged(String nodeId, String newSyntax) {
    if (_document == null) return;
    final oldNode = _document!.getNodeById(nodeId);
    if (oldNode is! CodeBlockNode || oldNode.syntax == newSyntax) return;

    final newNode = CodeBlockNode(
      id: oldNode.id,
      source: oldNode.source,
      syntax: newSyntax,
      metadata: Map<String, dynamic>.from(oldNode.metadata),
    );
    _editor.execute([ReplaceNodeRequest(existingNodeId: oldNode.id, newNode: newNode)]);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final isReady = !_isLoading && _document != null;

    // Component builders supporting resizable local & network images
    final customComponentBuilders = isReady
        ? <ComponentBuilder>[
            const BlockquoteComponentBuilder(),
            const ParagraphComponentBuilder(),
            const ListItemComponentBuilder(),
            ResizableImageComponentBuilder(
              imageBuilder: _buildCustomImage,
              onResize: _handleResizeImage,
              onAlignmentChanged: _handleAlignmentChanged,
              onSelect: _selectImageNode,
              onDeselect: _deselectNode,
              onTapEmptySpace: _moveCaretAroundBlock,
              onDelete: _handleDeleteImage,
            ),
            CodeBlockComponentBuilder(
              onSourceChanged: _handleMathSourceChanged,
              onSyntaxChanged: _handleMathSyntaxChanged,
              onExitBlock: _moveCaretAroundBlock,
              onRegisterFocus: (nodeId, handler) {
                if (handler == null) {
                  _codeBlockFocusHandlers.remove(nodeId);
                } else {
                  _codeBlockFocusHandlers[nodeId] = handler;
                }
              },
              onFocus: () => _editor.execute([const ClearSelectionRequest()]),
            ),
            const HorizontalRuleComponentBuilder(),
          ]
        : const <ComponentBuilder>[];

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      switchInCurve: Curves.easeOut,
      child: !isReady
          ? const Center(key: ValueKey('loading'), child: CircularProgressIndicator.adaptive())
          : Container(
              key: const ValueKey('editor'),
              color: colors.card,
              child: Column(
                children: [
                  // Formatting toolbar
                  ForuiEditorToolbar(
                    editor: _editor,
                    composer: _composer,
                    commonOps: _commonOps,
                    onInsertImage: _handleImageInsert,
                  ),

                  // SuperEditor
                  Expanded(
                    child: SuperEditor(
                      focusNode: _editorFocusNode,
                      editor: _editor,
                      documentLayoutKey: _documentLayoutKey,
                      stylesheet: createForuiEditorStylesheet(
                        context: context,
                        fontFamily: widget.fontFamily,
                      ),
                      selectionStyle: createForuiSelectionStyles(context),
                      documentOverlayBuilders: createForuiDocumentOverlayBuilders(context),
                      androidHandleColor: colors.primary,
                      iOSHandleColor: colors.primary,
                      componentBuilders: customComponentBuilders,
                      selectionPolicies: const SuperEditorSelectionPolicies(
                        restorePreviousSelectionOnGainFocus: false,
                        placeCaretAtEndOfDocumentOnGainFocus: false,
                      ),
                      keyboardActions: [
                        _handleUndoRedoShortcut,
                        _customPasteKeyboardAction,
                        ...customEditorKeyboardActions,
                        _handleCodeBlockArrowEntry,
                        ...defaultKeyboardActions,
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
