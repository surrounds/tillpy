import 'dart:io';

import 'package:dio/dio.dart';

import '../../core/network/request_scheduler.dart';
import '../../domain/adapters/provider_adapter.dart';

/// Thin HTTP layer for Plane: auth header, rate-limit pacing, paging and
/// error mapping. Knows nothing about the domain model.
class PlaneClient {
  PlaneClient({
    required Uri baseUrl,
    required String apiKey,
    required this.scheduler,
    Dio? dio,
  })  : _apiKey = apiKey,
        _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 30),
              sendTimeout: const Duration(seconds: 30),
            )) {
    _dio.options
      ..baseUrl = baseUrl.toString()
      ..responseType = ResponseType.json
      ..validateStatus = (_) => true;
    _dio.options.headers['Accept'] = 'application/json';
  }

  final Dio _dio;
  final String _apiKey;
  final RequestScheduler scheduler;

  Uri get baseUrl => Uri.parse(_dio.options.baseUrl);

  /// GET a JSON object. [authEndpoint] marks calls whose 401/403 means the
  /// token itself is bad, rather than "no access to this workspace".
  Future<Map<String, dynamic>> getObject(
    String path, {
    Map<String, dynamic>? query,
    RequestPriority priority = RequestPriority.foreground,
    bool authEndpoint = false,
    bool anonymous = false,
  }) async {
    final data = await _send('GET', path,
        query: query, priority: priority, authEndpoint: authEndpoint, anonymous: anonymous);
    if (data is Map<String, dynamic>) return data;
    throw const ProviderException(ProviderErrorKind.notThisProvider, 'Expected a JSON object');
  }

  /// POST or PATCH a JSON body and return the JSON object the server sends
  /// back. Creating is not idempotent: it is never retried after a network
  /// error, because the first request may have reached the server.
  Future<Map<String, dynamic>> sendObject(
    String method,
    String path,
    Map<String, dynamic> body, {
    bool idempotent = false,
  }) async {
    final data = await _send(method, path,
        body: body, priority: RequestPriority.userAction, idempotent: idempotent);
    if (data is Map<String, dynamic>) return data;
    throw const ProviderException(ProviderErrorKind.notThisProvider, 'Expected a JSON object');
  }

  /// GET a list endpoint. Plane answers either with a plain JSON array or with
  /// a cursor page `{results, next_cursor, next_page_results, …}`.
  Stream<({List<Map<String, dynamic>> items, String? nextCursor})> getPaged(
    String path, {
    Map<String, dynamic>? query,
    int perPage = 100,
    RequestPriority priority = RequestPriority.background,
  }) async* {
    String? cursor;
    var guard = 0;
    do {
      final q = {...?query, 'per_page': perPage, 'cursor': ?cursor};
      final data = await _send('GET', path, query: q, priority: priority);
      if (data is List) {
        yield (items: data.cast<Map<String, dynamic>>(), nextCursor: null);
        return;
      }
      if (data is! Map<String, dynamic> || data['results'] is! List) {
        throw const ProviderException(ProviderErrorKind.notThisProvider, 'Expected a paged list');
      }
      final more = data['next_page_results'] == true;
      final next = more ? data['next_cursor'] as String? : null;
      yield (items: (data['results'] as List).cast<Map<String, dynamic>>(), nextCursor: next);
      if (next == cursor) break; // server did not advance; avoid an endless loop
      cursor = next;
    } while (cursor != null && ++guard < 10000);
  }

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Object? body,
    RequestPriority priority = RequestPriority.foreground,
    bool authEndpoint = false,
    bool anonymous = false,
    bool idempotent = true,
  }) {
    return scheduler.run(() async {
      final Response<Object?> res;
      try {
        res = await _dio.request<Object?>(
          path,
          queryParameters: query,
          data: body,
          options: Options(
            method: method,
            headers: anonymous ? null : {'X-API-Key': _apiKey},
          ),
        );
      } on DioException catch (e) {
        throw _mapDioError(e);
      }
      _observeRateLimit(res.headers);
      return _checkResponse(res, authEndpoint: authEndpoint);
    }, priority: priority, idempotent: idempotent);
  }

  void _observeRateLimit(Headers headers) {
    final remaining = int.tryParse(headers.value('x-ratelimit-remaining') ?? '');
    final reset = int.tryParse(headers.value('x-ratelimit-reset') ?? '');
    scheduler.observeRateLimit(
      remaining: remaining,
      resetAt: reset == null ? null : DateTime.fromMillisecondsSinceEpoch(reset * 1000),
    );
  }

  Object? _checkResponse(Response<Object?> res, {required bool authEndpoint}) {
    final code = res.statusCode ?? 0;
    if (code >= 200 && code < 300) {
      final data = res.data;
      if (data is String) {
        // Something answered with HTML or text: wrong address or a proxy page.
        throw ProviderException(ProviderErrorKind.notThisProvider, 'Non-JSON response', statusCode: code);
      }
      return data;
    }
    final detail = _detail(res.data);
    switch (code) {
      case 400:
      case 422:
        throw ProviderException(ProviderErrorKind.rejected, detail, statusCode: code);
      case 401:
        throw ProviderException(ProviderErrorKind.unauthorized, detail, statusCode: code);
      case 403:
        throw ProviderException(
          authEndpoint ? ProviderErrorKind.unauthorized : ProviderErrorKind.forbidden,
          detail,
          statusCode: code,
        );
      case 404:
        throw ProviderException(ProviderErrorKind.notFound, detail, statusCode: code);
      case 429:
        throw ProviderException(ProviderErrorKind.rateLimited, detail,
            statusCode: code, retryAfter: _retryAfter(res.headers));
    }
    if (code >= 500) throw ProviderException(ProviderErrorKind.server, detail, statusCode: code);
    throw ProviderException(ProviderErrorKind.unexpected, detail, statusCode: code);
  }

  Duration? _retryAfter(Headers headers) {
    final seconds = int.tryParse(headers.value('retry-after') ?? '');
    if (seconds != null) return Duration(seconds: seconds);
    final reset = int.tryParse(headers.value('x-ratelimit-reset') ?? '');
    if (reset != null) {
      final d = DateTime.fromMillisecondsSinceEpoch(reset * 1000).difference(DateTime.now());
      if (d > Duration.zero) return d + const Duration(milliseconds: 500);
    }
    return null;
  }

  static String _detail(Object? data) {
    if (data is Map && data['detail'] is String) return data['detail'] as String;
    if (data is Map && data['error'] is String) return data['error'] as String;
    // Validation errors: {"field": ["message"]}. Field names only, values may
    // echo user content.
    if (data is Map && data.isNotEmpty) return 'Rejected fields: ${data.keys.join(', ')}';
    return 'HTTP error';
  }

  static ProviderException _mapDioError(DioException e) {
    switch (e.type) {
      case DioExceptionType.badCertificate:
        return const ProviderException(ProviderErrorKind.certificate, 'Certificate not trusted');
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return const ProviderException(ProviderErrorKind.network, 'Timed out');
      case DioExceptionType.connectionError:
      case DioExceptionType.unknown:
        final inner = e.error;
        if (inner is HandshakeException || inner is TlsException) {
          return const ProviderException(ProviderErrorKind.certificate, 'TLS handshake failed');
        }
        if (inner is FormatException) {
          return const ProviderException(ProviderErrorKind.notThisProvider, 'Response is not JSON');
        }
        final text = inner?.toString() ?? '';
        if (text.contains('Insecure HTTP is not allowed')) {
          return const ProviderException(ProviderErrorKind.insecureTransport, 'Plain http blocked by platform');
        }
        return ProviderException(ProviderErrorKind.network, inner?.runtimeType.toString() ?? 'Connection failed');
      case DioExceptionType.cancel:
      case DioExceptionType.badResponse:
        return ProviderException(ProviderErrorKind.unexpected, e.type.name);
    }
  }
}
