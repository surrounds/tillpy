import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tillpy/core/network/request_scheduler.dart';
import 'package:tillpy/domain/adapters/provider_adapter.dart';
import 'package:tillpy/domain/entities/tasks.dart';
import 'package:tillpy/integrations/plane/plane_adapter.dart';
import 'package:tillpy/integrations/plane/plane_client.dart';
import 'package:tillpy/integrations/plane/plane_mappers.dart';

import '../support/fake_http.dart';

const ws = 'acme';
const pid = '00000000-0000-0000-0000-000000000002';
const base = '/api/v1/workspaces/acme/projects/$pid';

void main() {
  late FakeHttpAdapter http;
  late RequestScheduler scheduler;

  PlaneAdapter adapter(Map<String, FakeRoute> routes, {int attempts = 1}) {
    http = FakeHttpAdapter(routes);
    scheduler = RequestScheduler(maxAttempts: attempts, baseBackoff: Duration.zero);
    return PlaneAdapter(PlaneClient(
      baseUrl: Uri.parse('http://plane.test:8088'),
      apiKey: 'secret-token',
      scheduler: scheduler,
      dio: Dio()..httpClientAdapter = http,
    ));
  }

  tearDown(() => scheduler.dispose());

  Map<String, dynamic> body(RequestOptions r) => r.data is String ? jsonDecode(r.data as String) : r.data as Map<String, dynamic>;

  test('project meta maps state groups to categories', () async {
    final a = adapter({
      '$base/states/': (_) => FakeResponse(200, body: fixture('states_page.json')),
      '$base/labels/': (_) => FakeResponse(200, body: fixture('labels_page.json')),
      '$base/project-members/': (_) => FakeResponse(200, body: fixture('project_members.json')),
    });
    final meta = await a.projectMeta(ws, pid);
    expect(meta.states.map((s) => s.category), [
      TaskCategory.backlog,
      TaskCategory.todo,
      TaskCategory.inProgress,
      TaskCategory.done,
      TaskCategory.cancelled,
    ]);
    expect(meta.states.first.isDefault, isTrue);
    expect(meta.labels.single.name, 'Bug');
    expect(meta.members.map((m) => m.displayName), ['tester', 'other']);
  });

  test('triage counts as backlog', () {
    expect(PlaneMappers.category('triage'), TaskCategory.backlog);
  });

  test('delta asks for newest changes first and stops at the cursor', () async {
    final a = adapter({'$base/work-items/': (_) => FakeResponse(200, body: fixture('work_items_page.json'))});
    // Cursor between "Middle task" (Dec 8) and "Old task" (Dec 1).
    final pages = await a.tasksChangedSince(ws, pid, DateTime.utc(2026, 12, 5)).toList();
    final names = pages.expand((p) => p.items).map((t) => t.name).toList();
    expect(names, ['Newest task', 'Middle task']);
    final q = http.requests.single.uri.queryParameters;
    expect(q['order_by'], '-updated_at');
    expect(q['fields'], contains('description_html'));
    expect(q['fields'], isNot(contains('description_binary')));
  });

  test('delta keeps a margin for clock skew', () async {
    final a = adapter({'$base/work-items/': (_) => FakeResponse(200, body: fixture('work_items_page.json'))});
    // "Middle task" changed at 15:00 UTC; a cursor one minute later must still include it.
    final pages = await a.tasksChangedSince(ws, pid, DateTime.utc(2026, 12, 8, 15, 1)).toList();
    expect(pages.expand((p) => p.items).map((t) => t.name), contains('Middle task'));
  });

  test('task fields: dates stay dates, ids and HTML are kept', () async {
    final a = adapter({'$base/work-items/': (_) => FakeResponse(200, body: fixture('work_items_page.json'))});
    final t = (await a.tasksChangedSince(ws, pid, null).first).items.first;
    expect(t.dueDate, const LocalDate(2026, 12, 12));
    expect(t.priority, TaskPriority.high);
    expect(t.assigneeIds, ['00000000-0000-0000-0000-000000000001']);
    expect(t.labelIds, ['00000000-0000-0000-0000-000000000201']);
    expect(t.descriptionHtml, '<p>About newest task.</p>');
    expect(t.updatedAt.isUtc, isTrue);
  });

  test('sweep leaves descriptions out and pages by 1000', () async {
    final a = adapter({'$base/work-items/': (_) => FakeResponse(200, body: fixture('work_items_page.json'))});
    final tasks = (await a.taskSweep(ws, pid).toList()).expand((p) => p.items).toList();
    expect(tasks, hasLength(3));
    expect(tasks.every((t) => !t.descriptionLoaded && t.descriptionHtml == null), isTrue);
    final q = http.requests.single.uri.queryParameters;
    expect(q['per_page'], '1000');
    expect(q['fields'], isNot(contains('description_html')));
  });

  test('update sends only the changed fields', () async {
    final item = (fixture('work_items_page.json') as Map)['results'][0];
    final a = adapter({'$base/work-items/${item['id']}/': (_) => FakeResponse(200, body: item)});
    await a.updateTask(ws, pid, item['id'] as String,
        const TaskPatch(priority: Change(TaskPriority.urgent), dueDate: Change(null)));
    final r = http.requests.single;
    expect(r.method, 'PATCH');
    expect(body(r), {'priority': 'urgent', 'target_date': null});
  });

  test('create is not retried after a network error', () async {
    var calls = 0;
    final a = adapter({
      '$base/work-items/': (_) {
        calls++;
        throw DioException.connectionError(requestOptions: RequestOptions(), reason: 'reset');
      },
    }, attempts: 4);
    await expectLater(
      a.createTask(ws, const CreateTaskInput(projectId: pid, name: 'New')),
      throwsA(isA<ProviderException>().having((e) => e.kind, 'kind', ProviderErrorKind.network)),
    );
    expect(calls, 1);
  });

  test('create turns plain text into escaped HTML paragraphs', () async {
    final item = (fixture('work_items_page.json') as Map)['results'][0];
    final a = adapter({'$base/work-items/': (_) => FakeResponse(201, body: item)});
    await a.createTask(
      ws,
      const CreateTaskInput(
        projectId: pid,
        name: '  Fix <script>  ',
        descriptionText: 'Line one\nline two\n\nSecond & last',
        dueDate: LocalDate(2027, 1, 5),
        assigneeIds: ['u1'],
      ),
    );
    final b = body(http.requests.single);
    expect(b['name'], 'Fix <script>');
    expect(b['description_html'], '<p>Line one<br>line two</p><p>Second &amp; last</p>');
    expect(b['target_date'], '2027-01-05');
    expect(b['assignees'], ['u1']);
    expect(b.containsKey('state'), isFalse);
  });

  test('a validation error is reported as rejected, without echoing values', () async {
    final a = adapter({
      '$base/work-items/': (_) => const FakeResponse(400, body: {'name': ['This field may not be blank.']}),
    });
    await expectLater(
      a.createTask(ws, const CreateTaskInput(projectId: pid, name: 'x')),
      throwsA(isA<ProviderException>()
          .having((e) => e.kind, 'kind', ProviderErrorKind.rejected)
          .having((e) => e.message, 'message', 'Rejected fields: name')),
    );
  });

  test('comments: list and add', () async {
    const tid = '00000000-0000-0000-0000-000000000300';
    final created = (fixture('comments_page.json') as Map)['results'][0];
    final a = adapter({
      '$base/work-items/$tid/comments/': (r) =>
          r.method == 'POST' ? FakeResponse(201, body: created) : FakeResponse(200, body: fixture('comments_page.json')),
    });
    final list = await a.comments(ws, pid, tid);
    expect(list.single.bodyHtml, '<p>Looks good &amp; ready.</p>');
    expect(list.single.authorId, '00000000-0000-0000-0000-000000000001');
    await a.addComment(ws, pid, tid, 'Hi <b>');
    expect(body(http.requests.last), {'comment_html': '<p>Hi &lt;b&gt;</p>'});
  });

  test('web link to a task uses its key', () {
    final a = adapter({});
    expect(a.webUrlForTask(ws, pid, 'id', 'WEB-7').toString(), 'http://plane.test:8088/acme/browse/WEB-7/');
  });
}
