part of 'remote_post_reader.dart';

class _PressSelectionDelegate extends StaticSelectionContainerDelegate {
  Offset? origin;
  @override
  SelectedContent? getSelectedContent() {
    final parts = <String>[
      for (final selectable in selectables)
        if (selectable.getSelectedContent() case final content?)
          if (content.plainText.isNotEmpty) content.plainText,
    ];
    if (parts.isEmpty) return null;
    final text = parts.join('\n');
    return SelectedContent(
      plainText: text.endsWith('\n')
          ? text.substring(0, text.length - 1)
          : text,
    );
  }

  @override
  SelectionResult dispatchSelectionEvent(SelectionEvent event) {
    final point = origin;
    return super.dispatchSelectionEvent(
      event is SelectAllSelectionEvent && point != null
          ? SelectWordSelectionEvent(globalPosition: point)
          : event,
    );
  }
}

class _ParagraphSelectionDelegate extends StaticSelectionContainerDelegate {
  @override
  SelectedContent? getSelectedContent() {
    final content = super.getSelectedContent();
    return content == null || content.plainText.isEmpty
        ? content
        : SelectedContent(plainText: '${content.plainText}\n');
  }
}

class _ForumText extends StatefulWidget {
  const _ForumText({
    required this.spans,
    required this.onLink,
    this.onMovieCode,
    this.compact = false,
    this.quoted = false,
    this.article = false,
    this.onTap,
    this.onLongPress,
  });
  final VoidCallback? onTap;
  final ValueChanged<Offset>? onLongPress;
  final bool compact;
  final bool quoted, article;
  final List<ForumInline> spans;
  final ValueChanged<String> onLink;
  final ValueChanged<String>? onMovieCode;
  @override
  State<_ForumText> createState() => _ForumTextState();
}

class _ForumTextState extends State<_ForumText> {
  final recognizers = <TapGestureRecognizer>[];
  final selectionDelegate = _ParagraphSelectionDelegate();
  void clear() {
    for (final r in recognizers) {
      r.dispose();
    }
    recognizers.clear();
  }

  @override
  void dispose() {
    clear();
    selectionDelegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    clear();
    TextSpan part(ForumInline span, String text, VoidCallback? onTap) {
      TapGestureRecognizer? recognizer;
      if (onTap != null) {
        recognizer = TapGestureRecognizer()..onTap = onTap;
        recognizers.add(recognizer);
      }
      return TextSpan(
        text: text,
        style: TextStyle(
          fontWeight: span.bold ? FontWeight.w600 : null,
          color: onTap != null ? context.theme.colors.primary : null,
          decoration: onTap != null ? TextDecoration.underline : null,
        ),
        recognizer: recognizer,
      );
    }

    Iterable<TextSpan> inline(ForumInline span) sync* {
      if (span.link != null || span.magnet != null) {
        yield part(
          span,
          span.text,
          () => widget.onLink(span.magnet ?? span.link!.toString()),
        );
        return;
      }
      var start = 0;
      if (widget.onMovieCode != null) {
        for (final code in movieCodeRanges(span.text)) {
          if (start < code.start) {
            yield part(span, span.text.substring(start, code.start), null);
          }
          yield part(
            span,
            span.text.substring(code.start, code.end),
            () => widget.onMovieCode!(code.query),
          );
          start = code.end;
        }
      }
      if (start < span.text.length) {
        yield part(span, span.text.substring(start), null);
      }
    }

    final text = Text.rich(
      TextSpan(children: [for (final span in widget.spans) ...inline(span)]),
      style: TextStyle(
        fontSize: widget.compact
            ? 12
            : widget.quoted
            ? 13
            : 15,
        height: widget.compact
            ? 1.5
            : widget.quoted
            ? 1.6
            : widget.article
            ? 1.7
            : 1.5,
        color: widget.compact || widget.quoted
            ? context.theme.colors.mutedForeground
            : context.theme.colors.foreground,
      ),
    );
    final selectable = SelectionContainer(
      delegate: selectionDelegate,
      child: text,
    );
    return widget.onTap == null && widget.onLongPress == null
        ? selectable
        : Semantics(
            button: widget.onTap != null,
            label: widget.onTap == null ? null : '回复这条评论',
            child: GestureDetector(
              onLongPressStart: widget.onLongPress == null
                  ? null
                  : (details) => widget.onLongPress!(details.globalPosition),
              child: widget.onTap == null
                  ? selectable
                  : InkWell(onTap: widget.onTap, child: selectable),
            ),
          );
  }
}
