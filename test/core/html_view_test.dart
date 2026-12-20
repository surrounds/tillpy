import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tillpy/core/text/html_view.dart';

void main() {
  Future<String> render(WidgetTester tester, String html) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: HtmlView(html, baseUrl: Uri.parse('http://plane.test:8088')))),
    ));
    return tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((t) => t.data ?? t.textSpan!.toPlainText())
        .join('\n');
  }

  List<TextSpan> linkSpans(WidgetTester tester) {
    final spans = <TextSpan>[];
    for (final t in tester.widgetList<SelectableText>(find.byType(SelectableText))) {
      t.textSpan?.visitChildren((s) {
        if (s is TextSpan && s.recognizer is TapGestureRecognizer) spans.add(s);
        return true;
      });
    }
    return spans;
  }

  testWidgets('paragraphs, headings, lists and task lists', (tester) async {
    final text = await render(tester, '''
      <h2>Plan</h2><p>First <strong>bold</strong> and <em>soft</em>.</p>
      <ul><li><p>one</p></li><li><p>two</p><ol><li><p>nested</p></li></ol></li></ul>
      <ul data-type="taskList"><li data-checked="true"><p>done item</p></li><li data-checked="false"><p>open item</p></li></ul>
    ''');
    expect(text, contains('Plan'));
    expect(text, contains('First bold and soft.'));
    expect(find.text('•'), findsNWidgets(2));
    expect(find.text('1.'), findsOneWidget);
    expect(find.text('☑'), findsOneWidget);
    expect(find.text('☐'), findsOneWidget);
    expect(text, contains('nested'));
  });

  testWidgets('web links are tappable; script links are plain text', (tester) async {
    await render(tester, '<p><a href="https://example.com/x">site</a> <a href="javascript:alert(1)">bad</a> '
        '<a href="/acme/browse/WEB-1/">rel</a></p>');
    final links = linkSpans(tester).map((s) => s.text).toList();
    expect(links, ['site', 'rel']);
  });

  testWidgets('images become a link to open in the browser', (tester) async {
    final text = await render(tester, '<p>See</p><img src="/api/assets/v2/x.png" alt="Screenshot">');
    expect(text, contains('Screenshot (open)'));
    expect(linkSpans(tester).single.text, contains('Screenshot'));
  });

  testWidgets('escaped text stays text', (tester) async {
    final text = await render(tester, '<p>a &lt;b&gt; &amp; c</p>');
    expect(text, contains('a <b> & c'));
  });
}
