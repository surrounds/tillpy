import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:url_launcher/url_launcher.dart';

/// Renders provider HTML (descriptions, comments) as native text: paragraphs,
/// headings, bold and italic, code, lists, task lists, quotes and links.
/// Images show as links that open in the browser, because provider files
/// usually need the web session to load. Nothing runs: no web view, no
/// scripts, no remote loading.
class HtmlView extends StatefulWidget {
  const HtmlView(this.html, {super.key, this.baseUrl, this.style});

  final String html;

  /// Resolves relative links and image paths, e.g. `/api/assets/…`.
  final Uri? baseUrl;
  final TextStyle? style;

  @override
  State<HtmlView> createState() => _HtmlViewState();
}

class _HtmlViewState extends State<HtmlView> {
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final theme = Theme.of(context);
    final base = widget.style ?? theme.textTheme.bodyMedium!.copyWith(height: 1.5);
    final doc = html_parser.parseFragment(widget.html);
    final blocks = <Widget>[];
    _Builder(
      context: context,
      base: base,
      linkColor: theme.colorScheme.primary,
      codeBg: theme.colorScheme.surfaceContainerHighest,
      resolve: _resolve,
      recognizer: (url) {
        final r = TapGestureRecognizer()..onTap = () => launchUrl(url, mode: LaunchMode.externalApplication);
        _recognizers.add(r);
        return r;
      },
    ).blocks(doc.nodes, blocks, depth: 0);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: blocks);
  }

  /// Only web and mail links; anything else (javascript:, file:, custom
  /// schemes) is shown as plain text.
  Uri? _resolve(String? href) {
    if (href == null || href.trim().isEmpty) return null;
    var uri = Uri.tryParse(href.trim());
    if (uri == null) return null;
    if (!uri.hasScheme) {
      final base = widget.baseUrl;
      if (base == null || !(base.isScheme('http') || base.isScheme('https'))) return null;
      uri = base.resolveUri(uri);
    }
    return (uri.isScheme('http') || uri.isScheme('https') || uri.isScheme('mailto')) ? uri : null;
  }
}

class _Builder {
  _Builder({
    required this.context,
    required this.base,
    required this.linkColor,
    required this.codeBg,
    required this.resolve,
    required this.recognizer,
  });

  final BuildContext context;
  final TextStyle base;
  final Color linkColor;
  final Color codeBg;
  final Uri? Function(String?) resolve;
  final TapGestureRecognizer Function(Uri) recognizer;

  static const _blockTags = {
    'p', 'div', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'ul', 'ol', 'li', 'blockquote', 'pre', 'hr', 'table',
    'tr', 'img', 'image-component',
  };

  /// Walks block-level content. Runs of inline nodes become one paragraph.
  void blocks(List<dom.Node> nodes, List<Widget> out, {required int depth}) {
    var inline = <dom.Node>[];
    void flush() {
      if (inline.isEmpty) return;
      final spans = <InlineSpan>[];
      for (final n in inline) {
        spans.addAll(_inline(n, base));
      }
      if (_hasText(spans)) out.add(_paragraph(spans));
      inline = [];
    }

    for (final node in nodes) {
      if (node is dom.Element && _blockTags.contains(node.localName)) {
        flush();
        _block(node, out, depth: depth);
      } else {
        inline.add(node);
      }
    }
    flush();
  }

  void _block(dom.Element e, List<Widget> out, {required int depth}) {
    final theme = Theme.of(context).textTheme;
    switch (e.localName) {
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        final style = (switch (e.localName) {
          'h1' => theme.titleLarge,
          'h2' => theme.titleMedium,
          _ => theme.titleSmall,
        })!
            .copyWith(fontWeight: FontWeight.w600);
        out.add(_paragraph(e.nodes.expand((n) => _inline(n, style)).toList(), top: 8));
      case 'ul' || 'ol':
        final ordered = e.localName == 'ol';
        final taskList = e.attributes['data-type'] == 'taskList';
        var index = int.tryParse(e.attributes['start'] ?? '') ?? 1;
        for (final li in e.children.where((c) => c.localName == 'li')) {
          final checked = li.attributes['data-checked'];
          final marker = taskList || checked != null
              ? (checked == 'true' ? '☑' : '☐')
              : (ordered ? '${index++}.' : (depth.isEven ? '•' : '◦'));
          final inner = <Widget>[];
          blocks(li.nodes, inner, depth: depth + 1);
          out.add(Padding(
            padding: EdgeInsets.only(left: 4.0 + depth * 16, bottom: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 22, child: Text(marker, style: base)),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: inner)),
              ],
            ),
          ));
        }
      case 'li':
        blocks(e.nodes, out, depth: depth);
      case 'blockquote':
        final inner = <Widget>[];
        blocks(e.nodes, inner, depth: depth);
        out.add(Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.only(left: 12),
          decoration: BoxDecoration(border: Border(left: BorderSide(color: codeBg, width: 3))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: inner),
        ));
      case 'pre':
        out.add(Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: codeBg, borderRadius: BorderRadius.circular(8)),
          child: SelectableText(e.text, style: base.copyWith(fontFamily: 'monospace', fontSize: (base.fontSize ?? 14) - 1)),
        ));
      case 'hr':
        out.add(const Divider(height: 16));
      case 'table':
        for (final row in e.querySelectorAll('tr')) {
          final cells = row.children.map((c) => c.text.trim()).where((t) => t.isNotEmpty).join('  ·  ');
          if (cells.isNotEmpty) out.add(_paragraph([TextSpan(text: cells, style: base)]));
        }
      case 'tr':
        out.add(_paragraph([TextSpan(text: e.text.trim(), style: base)]));
      case 'img' || 'image-component':
        final url = resolve(e.attributes['src']);
        final alt = e.attributes['alt']?.trim();
        out.add(_paragraph([
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Icon(Icons.image_outlined, size: (base.fontSize ?? 14) + 4, color: url == null ? null : linkColor),
          ),
          TextSpan(
            text: ' ${alt == null || alt.isEmpty ? 'Image' : alt}${url == null ? '' : ' (open)'}',
            style: url == null ? base : base.copyWith(color: linkColor, decoration: TextDecoration.underline),
            recognizer: url == null ? null : recognizer(url),
          ),
        ]));
      default:
        blocks(e.nodes, out, depth: depth);
    }
  }

  List<InlineSpan> _inline(dom.Node node, TextStyle style) {
    if (node is dom.Text) {
      final text = node.text.replaceAll(RegExp(r'\s+'), ' ');
      return text.isEmpty ? const [] : [TextSpan(text: text, style: style)];
    }
    if (node is! dom.Element) return const [];
    List<InlineSpan> children(TextStyle s) => node.nodes.expand((n) => _inline(n, s)).toList();
    switch (node.localName) {
      case 'br':
        return [TextSpan(text: '\n', style: style)];
      case 'strong' || 'b':
        return children(style.copyWith(fontWeight: FontWeight.w600));
      case 'em' || 'i':
        return children(style.copyWith(fontStyle: FontStyle.italic));
      case 'u':
        return children(style.copyWith(decoration: TextDecoration.underline));
      case 's' || 'del' || 'strike':
        return children(style.copyWith(decoration: TextDecoration.lineThrough));
      case 'code':
        return children(style.copyWith(fontFamily: 'monospace', backgroundColor: codeBg));
      case 'a':
        final url = resolve(node.attributes['href']);
        if (url == null) return children(style);
        final linkStyle = style.copyWith(color: linkColor, decoration: TextDecoration.underline);
        final r = recognizer(url);
        final spans = node.nodes.expand((n) => _inline(n, linkStyle)).toList();
        if (!_hasText(spans)) return [TextSpan(text: url.toString(), style: linkStyle, recognizer: r)];
        return [
          for (final s in spans)
            if (s is TextSpan) TextSpan(text: s.text, style: s.style, recognizer: r, children: s.children) else s,
        ];
      case 'script' || 'style':
        return const [];
      default:
        // Unknown inline elements (mentions, spans, marks): keep their text.
        return children(style);
    }
  }

  Widget _paragraph(List<InlineSpan> spans, {double top = 0}) => Padding(
        padding: EdgeInsets.only(top: top, bottom: 6),
        child: SelectableText.rich(TextSpan(children: _trim(spans))),
      );

  static bool _hasText(List<InlineSpan> spans) =>
      spans.any((s) => s is WidgetSpan || (s is TextSpan && (s.text ?? '').trim().isNotEmpty));

  /// Drops leading and trailing blank text left by HTML indentation.
  static List<InlineSpan> _trim(List<InlineSpan> spans) {
    final list = [...spans];
    while (list.isNotEmpty && list.first is TextSpan && ((list.first as TextSpan).text ?? '').trim().isEmpty) {
      list.removeAt(0);
    }
    while (list.isNotEmpty && list.last is TextSpan && ((list.last as TextSpan).text ?? '').trim().isEmpty) {
      list.removeLast();
    }
    if (list.isNotEmpty && list.first is TextSpan) {
      final f = list.first as TextSpan;
      list[0] = TextSpan(text: f.text?.trimLeft(), style: f.style, recognizer: f.recognizer);
    }
    return list;
  }
}
