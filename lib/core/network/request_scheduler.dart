import 'dart:async';
import 'dart:math';

import '../../domain/adapters/provider_adapter.dart';

/// Higher runs first. A user tapping something should not wait behind a sync.
enum RequestPriority { background, foreground, userAction }

/// Paces requests for one connection so it stays inside the server's rate
/// limit (Plane CE: 60 requests per minute per API key by default).
///
/// Three inputs decide when the next request may go:
/// * its own sliding window of requests sent in the last minute;
/// * `X-RateLimit-Remaining` / `X-RateLimit-Reset` headers, via [observeRateLimit];
/// * a 429 answer, which blocks the queue for `Retry-After` (or a backoff).
///
/// Failed requests are retried with exponential backoff and jitter when the
/// error is transient. Requests marked `idempotent: false` (creating things)
/// are only retried after a 429, because the server did not run them.
class RequestScheduler {
  RequestScheduler({
    this.limitPerWindow = 60,
    this.window = const Duration(minutes: 1),
    this.maxConcurrent = 3,
    this.maxAttempts = 4,
    this.baseBackoff = const Duration(seconds: 1),
    this.maxBackoff = const Duration(seconds: 30),
    DateTime Function()? now,
    Random? random,
  })  : _now = now ?? DateTime.now,
        _random = random ?? Random();

  final int limitPerWindow;
  final Duration window;
  final int maxConcurrent;
  final int maxAttempts;
  final Duration baseBackoff;
  final Duration maxBackoff;
  final DateTime Function() _now;
  final Random _random;

  final List<_Job<Object?>> _queue = [];
  final List<DateTime> _sent = [];
  DateTime? _blockedUntil;
  Timer? _timer;
  int _active = 0;
  int _seq = 0;
  bool _disposed = false;

  /// Requests waiting to be sent.
  int get pending => _queue.length;

  /// When the queue is paused because of the rate limit, until when.
  DateTime? get blockedUntil {
    final b = _blockedUntil;
    return b != null && b.isAfter(_now()) ? b : null;
  }

  Future<T> run<T>(
    Future<T> Function() task, {
    RequestPriority priority = RequestPriority.background,
    bool idempotent = true,
  }) {
    if (_disposed) return Future.error(StateError('RequestScheduler disposed'));
    final job = _Job<T>(task, priority, idempotent, _seq++);
    _enqueue(job);
    _schedule();
    return job.completer.future;
  }

  /// Feed rate-limit headers from every response.
  void observeRateLimit({int? remaining, DateTime? resetAt}) {
    if (remaining != null && remaining <= 0 && resetAt != null) {
      _blockUntil(resetAt);
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    for (final job in _queue) {
      job.completer.completeError(StateError('RequestScheduler disposed'));
    }
    _queue.clear();
  }

  void _enqueue(_Job<Object?> job) {
    final i = _queue.indexWhere((q) =>
        q.priority.index < job.priority.index || (q.priority == job.priority && q.seq > job.seq));
    if (i == -1) {
      _queue.add(job);
    } else {
      _queue.insert(i, job);
    }
  }

  void _blockUntil(DateTime until) {
    final current = _blockedUntil;
    if (current == null || until.isAfter(current)) _blockedUntil = until;
  }

  Duration _waitTime() {
    final now = _now();
    _sent.removeWhere((t) => !t.isAfter(now.subtract(window)));
    var wait = Duration.zero;
    final blocked = _blockedUntil;
    if (blocked != null && blocked.isAfter(now)) wait = blocked.difference(now);
    if (_sent.length >= limitPerWindow) {
      final free = _sent.first.add(window).difference(now);
      if (free > wait) wait = free;
    }
    return wait;
  }

  void _schedule() {
    if (_disposed) return;
    _timer?.cancel();
    _timer = null;
    while (_queue.isNotEmpty && _active < maxConcurrent) {
      final wait = _waitTime();
      if (wait > Duration.zero) {
        _timer = Timer(wait, _schedule);
        return;
      }
      final job = _queue.removeAt(0);
      _sent.add(_now());
      _active++;
      _execute(job);
    }
  }

  Future<void> _execute(_Job<Object?> job) async {
    try {
      job.completer.complete(await job.task());
    } on ProviderException catch (e, st) {
      final retry = _retryDelay(job, e);
      if (retry == null) {
        job.completer.completeError(e, st);
      } else {
        job.attempt++;
        if (e.kind == ProviderErrorKind.rateLimited) {
          _blockUntil(_now().add(retry));
          _enqueue(job);
        } else {
          Timer(retry, () {
            if (_disposed) {
              job.completer.completeError(StateError('RequestScheduler disposed'));
              return;
            }
            _enqueue(job);
            _schedule();
          });
        }
      }
    } catch (e, st) {
      job.completer.completeError(e, st);
    } finally {
      _active--;
      _schedule();
    }
  }

  /// Null means do not retry.
  Duration? _retryDelay(_Job<Object?> job, ProviderException e) {
    if (job.attempt + 1 >= maxAttempts) return null;
    switch (e.kind) {
      case ProviderErrorKind.rateLimited:
        return e.retryAfter ?? _backoff(job.attempt);
      case ProviderErrorKind.network:
      case ProviderErrorKind.server:
        return job.idempotent ? _backoff(job.attempt) : null;
      default:
        return null;
    }
  }

  Duration _backoff(int attempt) {
    final ms = baseBackoff.inMilliseconds * pow(2, attempt);
    final capped = min(ms.toDouble(), maxBackoff.inMilliseconds.toDouble());
    // Full jitter in the upper half keeps clients from retrying in lockstep.
    final jittered = capped / 2 + _random.nextDouble() * capped / 2;
    return Duration(milliseconds: jittered.round());
  }
}

class _Job<T> {
  _Job(this.task, this.priority, this.idempotent, this.seq);
  final Future<T> Function() task;
  final RequestPriority priority;
  final bool idempotent;
  final int seq;
  final Completer<T> completer = Completer<T>();
  int attempt = 0;
}
