import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tillpy/core/network/request_scheduler.dart';
import 'package:tillpy/domain/adapters/provider_adapter.dart';

void main() {
  final start = DateTime.utc(2026, 1, 1, 12);

  RequestScheduler make(FakeAsync fa, {int limit = 60, int maxConcurrent = 3}) => RequestScheduler(
        limitPerWindow: limit,
        maxConcurrent: maxConcurrent,
        now: () => start.add(fa.elapsed),
        random: Random(1),
      );

  test('never sends more than the limit inside one window', () {
    fakeAsync((fa) {
      final s = make(fa, limit: 5, maxConcurrent: 10);
      final sentAt = <Duration>[];
      for (var i = 0; i < 12; i++) {
        s.run(() async => sentAt.add(fa.elapsed));
      }
      fa.elapse(const Duration(minutes: 3));
      expect(sentAt, hasLength(12));
      for (var i = 5; i < sentAt.length; i++) {
        expect(sentAt[i] - sentAt[i - 5], greaterThanOrEqualTo(const Duration(minutes: 1)));
      }
    });
  });

  test('user actions jump ahead of queued background work', () {
    fakeAsync((fa) {
      final s = make(fa, limit: 1);
      final order = <String>[];
      s.run(() async => order.add('first'));
      s.run(() async => order.add('bg1'));
      s.run(() async => order.add('bg2'));
      s.run(() async => order.add('tap'), priority: RequestPriority.userAction);
      fa.elapse(const Duration(minutes: 5));
      expect(order, ['first', 'tap', 'bg1', 'bg2']);
    });
  });

  test('429 pauses the queue for Retry-After, then retries', () {
    fakeAsync((fa) {
      final s = make(fa);
      var calls = 0;
      Duration? succeededAt;
      s.run(() async {
        calls++;
        if (calls == 1) {
          throw const ProviderException(ProviderErrorKind.rateLimited, 'slow down', retryAfter: Duration(seconds: 20));
        }
        succeededAt = fa.elapsed;
      });
      fa.elapse(const Duration(seconds: 19));
      expect(calls, 1);
      expect(s.blockedUntil, isNotNull);
      fa.elapse(const Duration(seconds: 2));
      expect(calls, 2);
      expect(succeededAt, greaterThanOrEqualTo(const Duration(seconds: 20)));
    });
  });

  test('rate-limit headers with nothing remaining block until reset', () {
    fakeAsync((fa) {
      final s = make(fa);
      s.observeRateLimit(remaining: 0, resetAt: start.add(const Duration(seconds: 30)));
      var ran = false;
      s.run(() async => ran = true);
      fa.elapse(const Duration(seconds: 29));
      expect(ran, isFalse);
      fa.elapse(const Duration(seconds: 2));
      expect(ran, isTrue);
    });
  });

  test('network errors are retried with backoff, then give up', () {
    fakeAsync((fa) {
      final s = make(fa);
      var calls = 0;
      Object? error;
      s.run(() async {
        calls++;
        throw const ProviderException(ProviderErrorKind.network, 'down');
      }).then<void>((_) {}, onError: (Object e) => error = e);
      fa.elapse(const Duration(minutes: 2));
      expect(calls, s.maxAttempts);
      expect(error, isA<ProviderException>());
    });
  });

  test('non-idempotent requests are not retried after a network error', () {
    fakeAsync((fa) {
      final s = make(fa);
      var calls = 0;
      s.run(() async {
        calls++;
        throw const ProviderException(ProviderErrorKind.network, 'down');
      }, idempotent: false).then<void>((_) {}, onError: (Object _) {});
      fa.elapse(const Duration(minutes: 2));
      expect(calls, 1);
    });
  });

  test('non-idempotent requests are retried after 429, which the server did not run', () {
    fakeAsync((fa) {
      final s = make(fa);
      var calls = 0;
      s.run(() async {
        calls++;
        if (calls == 1) throw const ProviderException(ProviderErrorKind.rateLimited, 'x', retryAfter: Duration(seconds: 1));
      }, idempotent: false);
      fa.elapse(const Duration(seconds: 5));
      expect(calls, 2);
    });
  });

  test('auth errors fail at once', () {
    fakeAsync((fa) {
      final s = make(fa);
      var calls = 0;
      s.run(() async {
        calls++;
        throw const ProviderException(ProviderErrorKind.unauthorized, 'bad token');
      }).then<void>((_) {}, onError: (Object _) {});
      fa.elapse(const Duration(minutes: 1));
      expect(calls, 1);
    });
  });

  test('respects max concurrency', () {
    fakeAsync((fa) {
      final s = make(fa, maxConcurrent: 2);
      var running = 0, peak = 0;
      for (var i = 0; i < 6; i++) {
        s.run(() async {
          running++;
          peak = max(peak, running);
          await Future<void>.delayed(const Duration(seconds: 1));
          running--;
        });
      }
      fa.elapse(const Duration(seconds: 10));
      expect(peak, 2);
    });
  });
}
