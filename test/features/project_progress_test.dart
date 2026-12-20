import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tillpy/app/theme.dart';
import 'package:tillpy/domain/entities/tasks.dart';
import 'package:tillpy/features/projects/projects_screen.dart';

void main() {
  testWidgets('progress bar segments are visible and sized by count', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light(),
      home: const Scaffold(
        body: SizedBox(
          width: 300,
          child: ProjectProgress(
            identifier: 'WEB',
            stats: {TaskCategory.done: 1, TaskCategory.todo: 3, TaskCategory.cancelled: 5},
          ),
        ),
      ),
    ));
    expect(find.text('WEB · 3 open · 1 done'), findsOneWidget);
    final boxes = tester.renderObjectList<RenderBox>(find.descendant(of: find.byType(ProjectProgress), matching: find.byType(ColoredBox))).toList();
    expect(boxes, hasLength(2), reason: 'cancelled tasks are not drawn');
    expect(boxes.every((b) => b.size.height == 5), isTrue);
    expect(boxes[1].size.width, closeTo(boxes[0].size.width * 3, 1));
  });
}
