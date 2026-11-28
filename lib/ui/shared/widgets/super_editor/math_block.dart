import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart' show Colors;
import 'package:super_editor/super_editor.dart';
import 'package:val_latex_flutter/val_latex_flutter.dart';

enum MathSyntax { latex, typst }

class MathBlockNode extends BlockNode {
  @override
  final String id;
  final MathSyntax syntax;
  final String source;

  MathBlockNode({super.metadata, required this.id, required this.syntax, this.source = ''});

  @override
  DocumentNode copyAndReplaceMetadata(Map<String, dynamic> newMetadata) {
    return MathBlockNode(id: id, syntax: syntax, source: source, metadata: newMetadata);
  }

  @override
  String? copyContent(NodeSelection selection) {
    return source;
  }

  @override
  DocumentNode copyWithAddedMetadata(Map<String, dynamic> newProperties) {
    return MathBlockNode(id: id, syntax: syntax, source: source, metadata: {...metadata, ...newProperties});
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      super == other &&
          other is MathBlockNode &&
          id == other.id &&
          syntax == other.syntax &&
          source == other.source;

  @override
  int get hashCode => Object.hash(super.hashCode, id, syntax, source);
}

class MathBlockViewModel extends SingleColumnLayoutComponentViewModel with SelectionAwareViewModelMixin {
  final MathSyntax syntax;
  final String source;

  MathBlockViewModel({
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
    return MathBlockViewModel(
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
          other is MathBlockViewModel &&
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

class MathBlockComponentBuilder implements ComponentBuilder {
  final void Function(String nodeId, String newSource) onSourceChanged;
  final void Function(String nodeId, MathSyntax newSyntax) onSyntaxChanged;
  final VoidCallback? onFocus;

  MathBlockComponentBuilder({required this.onSourceChanged, required this.onSyntaxChanged, this.onFocus});

  @override
  Widget? createComponent(
    SingleColumnDocumentComponentContext componentContext,
    SingleColumnLayoutComponentViewModel componentViewModel,
  ) {
    if (componentViewModel is! MathBlockViewModel) return null;
    return MathBlockComponent(
      nodeId: componentViewModel.nodeId,
      syntax: componentViewModel.syntax,
      source: componentViewModel.source,
      selectionColor: componentViewModel.selectionColor,
      selection: componentViewModel.selection,
      onSourceChanged: onSourceChanged,
      onSyntaxChanged: onSyntaxChanged,
      componentKey: componentContext.componentKey,
      onFocus: onFocus,
    );
  }

  @override
  SingleColumnLayoutComponentViewModel? createViewModel(Document document, DocumentNode node) {
    if (node is! MathBlockNode) {
      return null;
    }
    return MathBlockViewModel(nodeId: node.id, syntax: node.syntax, source: node.source);
  }
}

class MathBlockSerializer extends NodeTypedDocumentNodeMarkdownSerializer<MathBlockNode> {
  const MathBlockSerializer();

  @override
  String doSerialization(Document document, MathBlockNode node, {NodeSelection? selection}) {
    if (selection != null && (selection is! UpstreamDownstreamNodeSelection || selection.isCollapsed)) {
      return '';
    }
    return '```${node.syntax.name}\n${node.source}\n```';
  }
}

class MathBlockElementToNodeConverter implements ElementToNodeConverter {
  @override
  DocumentNode? handleElement(md.Element element) {
    if (element.tag != 'code') return null;

    MathSyntax? syn;
    switch (element.attributes['class']) {
      case 'language-latex':
        syn = .latex;
        break;
      case 'language-typst':
        syn = .typst;
      default:
        syn = null;
    }

    if (syn == null) return null;
    var source = element.textContent;
    if (source.endsWith('\n')) source = source.substring(0, source.length - 1);

    return MathBlockNode(id: Editor.createNodeId(), syntax: syn, source: source);
  }
}

class MathBlockComponent extends StatefulWidget {
  final GlobalKey componentKey;
  final String nodeId;
  final MathSyntax syntax;
  final String source;
  final DocumentNodeSelection? selection;
  final Color selectionColor;
  final void Function(String nodeId, String newSource) onSourceChanged;
  final void Function(String nodeId, MathSyntax newSyntax) onSyntaxChanged;
  final VoidCallback? onFocus;

  const MathBlockComponent({
    super.key,
    required this.nodeId,
    required this.syntax,
    required this.source,
    required this.selectionColor,
    required this.onSourceChanged,
    required this.onSyntaxChanged,
    required this.componentKey,
    this.selection,
    this.onFocus,
  });

  @override
  State<MathBlockComponent> createState() => _MathBlockComponentState();
}

class _MathBlockComponentState extends State<MathBlockComponent> {
  late final TextEditingController _controller;
  late final FocusNode _codeFocusNode;
  bool _showCode = false;
  bool _isHovered = false;
  bool _isMenuOpen = false;

  @override
  void initState() {
    super.initState();
    // _showCode = widget.source.isEmpty;
    _codeFocusNode = .new();
    _codeFocusNode.addListener(_handleCodeFocusChange);
    _controller = .new(text: widget.source);
  }

  @override
  void dispose() {
    _controller.dispose();
    _codeFocusNode.removeListener(_handleCodeFocusChange);
    _codeFocusNode.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MathBlockComponent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.source != _controller.text) _controller.text = widget.source;
  }

  void _handleCodeFocusChange() {
    if (_codeFocusNode.hasFocus) {
      widget.onFocus?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    return BoxComponent(
      key: widget.componentKey,
      child: Padding(
        padding: const EdgeInsets.only(top: 14),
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
                      mainAxisAlignment: .spaceBetween,
                      children: [
                        SizedBox(
                          width: 100,
                          child: Transform.scale(
                            scale: 0.85,
                            alignment: .topLeft,
                            child: FSelect(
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
                              items: {'Latex': MathSyntax.latex, 'Typst': MathSyntax.typst},
                            ),
                          ),
                        ),
                        FButton(
                          size: .xs,
                          variant: .ghost,
                          onPress: () {
                            setState(() {
                              _showCode = !_showCode;
                            });
                            if (_showCode == true) _codeFocusNode.requestFocus();
                          },
                          child: Text(_showCode ? "Close" : "Edit"),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 8.0, right: 8.0, bottom: 32.0),
                child: widget.syntax == .latex
                    ? Math.tex(widget.source, wrap: true, displayMode: true, textStyle: .new(fontSize: 24))
                    : Text(widget.source),
              ),
              ClipRRect(
                child: AnimatedAlign(
                  alignment: .topCenter,
                  heightFactor: _showCode ? 1 : 0,
                  curve: Curves.easeOutCubic,
                  duration: const Duration(milliseconds: 250),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 0, left: 8, right: 8, bottom: 8),
                    child: FTextField(
                      focusNode: _codeFocusNode,
                      control: .managed(
                        controller: _controller,
                        onChange: (value) => widget.onSourceChanged(widget.nodeId, value.text),
                      ),
                      maxLines: null,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
