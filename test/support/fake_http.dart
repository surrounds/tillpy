import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// One canned answer.
class FakeResponse {
  const FakeResponse(this.status, {this.body, this.headers = const {}});
  final int status;
  final Object? body;
  final Map<String, String> headers;
}

typedef FakeRoute = FakeResponse Function(RequestOptions request);

/// Dio adapter that answers from a route table and records requests.
class FakeHttpAdapter implements HttpClientAdapter {
  FakeHttpAdapter(this.routes);

  /// Keyed by path (without query). Value is a function so tests can vary
  /// answers by query or call count.
  final Map<String, FakeRoute> routes;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    final route = routes[options.uri.path];
    final res = route?.call(options) ?? const FakeResponse(404, body: {'detail': 'Not found.'});
    final body = res.body;
    final bytes = body is String ? utf8.encode(body) : utf8.encode(jsonEncode(body));
    final isJson = body is! String;
    return ResponseBody.fromBytes(bytes, res.status, headers: {
      HttpHeaders.contentTypeHeader: [isJson ? 'application/json' : 'text/html'],
      for (final e in res.headers.entries) e.key: [e.value],
    });
  }

  @override
  void close({bool force = false}) {}
}

Object fixture(String name) => jsonDecode(File('test/fixtures/plane/1.5.1/$name').readAsStringSync());
