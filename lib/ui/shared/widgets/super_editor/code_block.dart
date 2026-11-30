import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart' show Colors;
import 'package:super_editor/super_editor.dart';
import 'package:val_highlight_flutter/val_highlight_flutter.dart';
import 'package:val_latex_flutter/val_latex_flutter.dart';
import 'package:val_highlight/languages/all.dart';

final _registry = allLanguagesRegistry();
String resolveCodeLanguage(String? raw) {
  if (raw == null || raw.isEmpty) return 'plaintext';
  if (raw == 'typst') return 'typst';
  return _registry.lookup(raw)?.name ?? 'plaintext';
}

class CodeBlockNode extends BlockNode {
  @override
  final String id;
  final String syntax;
  final String source;

  CodeBlockNode({super.metadata, required this.id, required this.syntax, this.source = ''});

  @override
  DocumentNode copyAndReplaceMetadata(Map<String, dynamic> newMetadata) {
    return CodeBlockNode(id: id, syntax: syntax, source: source, metadata: newMetadata);
  }

  @override
  String? copyContent(NodeSelection selection) {
    return source;
  }

  @override
  DocumentNode copyWithAddedMetadata(Map<String, dynamic> newProperties) {
    return CodeBlockNode(id: id, syntax: syntax, source: source, metadata: {...metadata, ...newProperties});
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      super == other &&
          other is CodeBlockNode &&
          id == other.id &&
          syntax == other.syntax &&
          source == other.source;

  @override
  int get hashCode => Object.hash(super.hashCode, id, syntax, source);
}

class CodeBlockViewModel extends SingleColumnLayoutComponentViewModel with SelectionAwareViewModelMixin {
  final String syntax;
  final String source;

  CodeBlockViewModel({
    required super.nodeId,
    required this.syntax,
    required this.source,
    DocumentNodeSelection? selection,
    Color selectionColor = Colors.transparent,
    super.padding = .zero,
    super.maxWidth,
    super.opacity = 1.0,
    super.createdAt,
  }) {
    this.selection = selection;
    this.selectionColor = selectionColor;
  }

  @override
  SingleColumnLayoutComponentViewModel copy() {
    return CodeBlockViewModel(
      nodeId: nodeId,
      createdAt: createdAt,
      syntax: syntax,
      source: source,
      selection: selection,
      selectionColor: selectionColor,
      padding: padding,
      maxWidth: maxWidth,
      opacity: opacity,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      super == other &&
          other is CodeBlockViewModel &&
          nodeId == other.nodeId &&
          createdAt == other.createdAt &&
          syntax == other.syntax &&
          source == other.source &&
          selection == other.selection &&
          selectionColor == other.selectionColor;

  @override
  int get hashCode =>
      Object.hash(super.hashCode, nodeId, createdAt, syntax, source, selection, selectionColor);
}

class CodeBlockComponentBuilder implements ComponentBuilder {
  final void Function(String nodeId, String newSource) onSourceChanged;
  final void Function(String nodeId, String newSyntax) onSyntaxChanged;
  final void Function(String nodeId, bool isBefore) onExitBlock;
  final void Function(String nodeId, void Function({required bool fromBottom})? handler) onRegisterFocus;
  final VoidCallback? onFocus;

  CodeBlockComponentBuilder({
    required this.onSourceChanged,
    required this.onSyntaxChanged,
    this.onFocus,
    required this.onExitBlock,
    required this.onRegisterFocus,
  });

  @override
  Widget? createComponent(
    SingleColumnDocumentComponentContext componentContext,
    SingleColumnLayoutComponentViewModel componentViewModel,
  ) {
    if (componentViewModel is! CodeBlockViewModel) return null;
    return CodeBlockComponent(
      nodeId: componentViewModel.nodeId,
      syntax: componentViewModel.syntax,
      source: componentViewModel.source,
      selectionColor: componentViewModel.selectionColor,
      selection: componentViewModel.selection,
      onSourceChanged: onSourceChanged,
      onSyntaxChanged: onSyntaxChanged,
      componentKey: componentContext.componentKey,
      onFocus: onFocus,
      onExitBlock: onExitBlock,
      onRegisterFocus: onRegisterFocus,
    );
  }

  @override
  SingleColumnLayoutComponentViewModel? createViewModel(Document document, DocumentNode node) {
    if (node is! CodeBlockNode) {
      return null;
    }
    return CodeBlockViewModel(nodeId: node.id, syntax: node.syntax, source: node.source);
  }
}

class CodeBlockSerializer extends NodeTypedDocumentNodeMarkdownSerializer<CodeBlockNode> {
  const CodeBlockSerializer();

  @override
  String doSerialization(Document document, CodeBlockNode node, {NodeSelection? selection}) {
    if (selection != null && (selection is! UpstreamDownstreamNodeSelection || selection.isCollapsed)) {
      return '';
    }
    return '```${node.syntax}\n${node.source}\n```';
  }
}

class CodeBlockElementToNodeConverter implements ElementToNodeConverter {
  @override
  DocumentNode? handleElement(md.Element element) {
    if (element.tag != 'code') return null;

    String syn = 'plaintext';
    // switch (element.attributes['class']) {
    //   case 'language-latex':
    //     syn = 'latex';
    //     break;
    //   case 'language-typst':
    //     syn = 'typst';
    //   default:
    //     syn = null;
    // }

    final cls = element.attributes['class'];
    if (cls != null && cls.startsWith('language-')) {
      syn = cls.substring('language-'.length);
      syn = resolveCodeLanguage(syn);
    }

    var source = element.textContent;
    if (source.endsWith('\n')) source = source.substring(0, source.length - 1);

    return CodeBlockNode(id: Editor.createNodeId(), syntax: syn, source: source);
  }
}

class CodeBlockComponent extends StatefulWidget {
  final GlobalKey componentKey;
  final String nodeId;
  final String syntax;
  final String source;
  final DocumentNodeSelection? selection;
  final Color selectionColor;
  final void Function(String nodeId, String newSource) onSourceChanged;
  final void Function(String nodeId, String newSyntax) onSyntaxChanged;
  final void Function(String nodeId, bool isBefore) onExitBlock;
  final void Function(String nodeId, void Function({required bool fromBottom})? handler) onRegisterFocus;
  final VoidCallback? onFocus;

  const CodeBlockComponent({
    super.key,
    required this.nodeId,
    required this.syntax,
    required this.source,
    required this.selectionColor,
    required this.onSourceChanged,
    required this.onSyntaxChanged,
    required this.componentKey,
    required this.onExitBlock,
    required this.onRegisterFocus,
    this.selection,
    this.onFocus,
  });

  @override
  State<CodeBlockComponent> createState() => _CodeBlockComponentState();
}

class _CodeBlockComponentState extends State<CodeBlockComponent> {
  late final HighlightTextController _controller;
  late final FocusNode _codeFocusNode;
  bool _isHovered = false;
  bool _isMenuOpen = false;

  @override
  void initState() {
    super.initState();
    widget.onRegisterFocus(widget.nodeId, ({required bool fromBottom}) {
      _codeFocusNode.requestFocus();
      _controller.selection = TextSelection.collapsed(offset: fromBottom ? _controller.text.length : 0);
    });

    _codeFocusNode = .new(
      onKeyEvent: (focusnode, event) {
        if (event is KeyDownEvent && _controller.selection.isCollapsed) {
          final offset = _controller.selection.baseOffset;
          if (event.logicalKey == .arrowUp && !_controller.text.substring(0, offset).contains('\n')) {
            widget.onExitBlock(widget.nodeId, true);
            return .handled;
          } else if (event.logicalKey == .arrowDown && !_controller.text.substring(offset).contains('\n')) {
            widget.onExitBlock(widget.nodeId, false);
            return .handled;
          } else if (event.logicalKey == .escape) {
            widget.onExitBlock(widget.nodeId, false);
            return .handled;
          }
        }

        return .ignored;
      },
    );
    _codeFocusNode.addListener(_handleCodeFocusChange);
    _controller = .new(
      text: widget.source,
      language: _registry.lookup(widget.syntax) ?? plainTextLanguage,
      registry: _registry,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    _codeFocusNode.removeListener(_handleCodeFocusChange);
    _codeFocusNode.dispose();
    widget.onRegisterFocus(widget.nodeId, null);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CodeBlockComponent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.syntax != oldWidget.syntax) {
      _controller.language = _registry.lookup(widget.syntax) ?? plainTextLanguage;
    }
    if (widget.source != _controller.text) _controller.text = widget.source;
  }

  void _handleCodeFocusChange() {
    if (_codeFocusNode.hasFocus) {
      widget.onFocus?.call();
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final isMath = widget.syntax == 'latex' || widget.syntax == 'typst';

    return BoxComponent(
      key: widget.componentKey,
      child: Padding(
        padding: const EdgeInsets.only(top: 14),
        child: TextFieldTapRegion(
          child: GestureDetector(
            onTap: () {
              if (!_codeFocusNode.hasFocus) _codeFocusNode.requestFocus();
            },
            behavior: HitTestBehavior.opaque,
            child: FCard(
              style: .delta(decoration: .boxDelta(borderRadius: .circular(10))),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 4, left: 4, right: 4),

                    // Header of math block
                    child: MouseRegion(
                      onHover: (hoverEvent) {
                        setState(() {
                          _isHovered = true;
                        });
                      },
                      onExit: (exitEvent) {
                        setState(() {
                          _isHovered = false;
                        });
                      },
                      child: AnimatedOpacity(
                        opacity: (_isHovered || _isMenuOpen) ? 1 : 0,
                        duration: const Duration(milliseconds: 100),
                        child: Row(
                          crossAxisAlignment: .start,
                          mainAxisAlignment: .start,
                          children: [
                            SizedBox(
                              width: 110,
                              child: FSelect<String>.search(
                                style: .delta(
                                  searchStyle: .delta(
                                    fieldStyles: .delta([
                                      .all(
                                        .delta(
                                          constraints: const BoxConstraints(minHeight: 24),
                                          contentPadding: const .value(
                                            .symmetric(horizontal: 8, vertical: 4),
                                          ),
                                          iconStyle: .delta([.all(const .delta(size: 14))]),
                                          contentTextStyle: .delta([.all(const .delta(fontSize: 12))]),
                                          hintTextStyle: .delta([.all(const .delta(fontSize: 12))]),
                                        ),
                                      ),
                                    ]),
                                  ),
                                  contentStyle: .delta(
                                    sectionStyle: .delta(
                                      itemStyle: .delta(
                                        contentStyle: .delta(
                                          titleTextStyle: .delta([.all(const .delta(fontSize: 12))]),
                                          suffixedPadding: const .value(
                                            .symmetric(horizontal: 8, vertical: 3),
                                          ),
                                          unsuffixedPadding: const .value(
                                            .symmetric(horizontal: 8, vertical: 3),
                                          ),
                                          suffixIconStyle: .delta([.all(const .delta(size: 14))]),
                                        ),
                                      ),
                                    ),
                                  ),
                                  fieldStyles: .delta([
                                    .match(
                                      {.sm},
                                      .delta(
                                        constraints: const BoxConstraints(minHeight: 24),
                                        contentPadding: const .value(.symmetric(vertical: 4, horizontal: 4)),
                                        contentTextStyle: .delta([.all(const .delta(fontSize: 12))]),
                                      ),
                                    ),
                                  ]),
                                ),
                                clearable: false,
                                popoverControl: .managed(
                                  onChange: (shown) {
                                    setState(() {
                                      _isMenuOpen = shown;
                                    });
                                  },
                                ),
                                control: .lifted(
                                  value: widget.syntax,
                                  onChange: (value) {
                                    if (value != null) widget.onSyntaxChanged(widget.nodeId, value);
                                  },
                                ),
                                size: .sm,
                                items: {
                                  for (final grammar in _registry.languages) grammar.name: grammar.name,
                                  'typst': 'typst',
                                },
                              ),
                            ),
                            // if (isMath)
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (isMath)
                    Padding(
                      padding: const EdgeInsets.only(left: 8.0, right: 8.0, bottom: 32.0),
                      child: widget.syntax == 'latex'
                          ? Math.tex(
                              widget.source,
                              wrap: true,
                              displayMode: true,
                              textStyle: const .new(fontSize: 24),
                            )
                          : Text(widget.source),
                    ),
                  ClipRRect(
                    child: AnimatedAlign(
                      alignment: .topCenter,
                      heightFactor: (!isMath || _codeFocusNode.hasFocus || _isMenuOpen) ? 1 : 0,
                      curve: Curves.easeOutCubic,
                      duration: const Duration(milliseconds: 200),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 0, left: 8, right: 8, bottom: 22),
                        child: CodeField(
                          focusNode: _codeFocusNode,
                          controller: _controller,
                          onChanged: (value) => widget.onSourceChanged(widget.nodeId, value),
                          maxLines: null,
                          style: const .new(fontSize: 16, fontFamily: "JetBrainsMono Nerd Font"),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
