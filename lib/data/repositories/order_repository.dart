import 'dart:async';
import 'dart:developer' as developer;

import '../../core/data/cache_store.dart';
import '../../core/data/memory_cache_store.dart';
import '../../core/data/request_policy.dart';
import '../../core/data/retry.dart';
import '../models/purchase.dart';
import '../services/purchase_service.dart';

class OrderRepository {
  OrderRepository({
    PurchaseService? service,
    CacheStore<String, List<Purchase>>? cache,
  }) : _service = service ?? PurchaseService.instance,
       _cache = cache ?? MemoryCacheStore<String, List<Purchase>>();

  static final OrderRepository instance = OrderRepository();

  final PurchaseService _service;
  final CacheStore<String, List<Purchase>> _cache;
  final _inflight = <String, Future<List<Purchase>>>{};
  final _optimistic = <String, Map<String, Purchase>>{};
  final _tails = <(String, String), Future<void>>{};
  final _revisions = <String, int>{};
  int _session = 0;
  int _mutationSequence = 0;
  final _counts = <String, int>{};

  Map<String, int> get runtimeCounts => Map.unmodifiable(_counts);

  void _record(String event) {
    _counts.update(event, (value) => value + 1, ifAbsent: () => 1);
    developer.log(event, name: 'OrderRepository');
  }

  String _identity(Purchase order) => order.docPath ?? order.id ?? '';
  String _cacheKey(String uid) => 'orders:$uid';
  int _revision(String uid) => _revisions[uid] ?? 0;

  void _invalidate(String uid) {
    _revisions[uid] = _revision(uid) + 1;
    _cache.invalidate(_cacheKey(uid));
    _inflight.remove(_cacheKey(uid));
  }

  /// Called when the authenticated application shell is disposed.
  /// An already submitted server write cannot be cancelled, but its result
  /// cannot repopulate the next session's cache.
  void clearSession() {
    _session++;
    _cache.clear();
    _inflight.clear();
    _optimistic.clear();
    _revisions.clear();
    _counts.clear();
  }

  Stream<List<Purchase>> watchOrders(
    String uid, {
    RequestPolicy policy = const RequestPolicy(),
  }) {
    final session = _session;
    return _service.userOrders(uid).where((_) => session == _session).map((items) {
      _cache.set(_cacheKey(uid), items, ttl: policy.ttl);
      return _mergeOptimistic(uid, items);
    });
  }

  Future<List<Purchase>> fetchOrders(
    String uid, {
    bool forceRefresh = false,
    RequestPolicy policy = const RequestPolicy(),
  }) async {
    final key = _cacheKey(uid);
    if (!forceRefresh) {
      final cached = _cache.get(key);
      if (cached != null) return _mergeOptimistic(uid, cached);
    }
    final running = _inflight[key];
    if (running != null) return running;

    final session = _session;
    final revision = _revision(uid);
    final future = withRetry(() async {
      final items = await _service.fetchUserOrders(uid);
      if (session != _session) throw StateError('order-session-changed');
      if (revision != _revision(uid)) {
        _record('read_superseded');
        throw StateError('order-read-superseded');
      }
      _cache.set(key, items, ttl: policy.ttl);
      return _mergeOptimistic(uid, items);
    }, policy: policy, canRetry: (error) => error is! StateError);
    _inflight[key] = future;
    try {
      return await future;
    } finally {
      if (identical(_inflight[key], future)) _inflight.remove(key);
    }
  }

  Future<Purchase> updateOrderOptimistic({
    required String uid,
    required Purchase previous,
    required Purchase next,
  }) => _updateOptimistic(
    uid: uid,
    next: next,
    save: () => _service.updateOrder(
      uid: uid,
      purchase: next,
      previous: previous,
      mutationId: '${DateTime.now().microsecondsSinceEpoch}-${_mutationSequence++}',
    ),
  );

  Future<void> updateProposalOptimistic({
    required String uid,
    required Purchase previous,
    required Purchase next,
  }) async {
    await _updateOptimistic(
      uid: uid,
      next: next,
      save: () async {
        await _service.updateOrderProposal(
          uid: uid, purchase: next, previous: previous,
        );
        return next;
      },
    );
  }

  Future<Purchase> _updateOptimistic({
    required String uid,
    required Purchase next,
    required Future<Purchase> Function() save,
  }) async {
    final id = _identity(next);
    final session = _session;
    final key = (uid, id);
    final prior = _tails[key];
    final done = Completer<void>();
    _tails[key] = done.future;
    try {
      if (prior != null) {
        if (session == _session) _record('mutation_queued');
        await prior;
      }
      if (session != _session) throw StateError('order-session-changed');
      final pending = _optimistic.putIfAbsent(uid, () => <String, Purchase>{});
      if (id.isNotEmpty) pending[id] = next;
      _invalidate(uid);
      try {
        final result = await save();
        if (session == _session) _record('mutation_committed');
        return result;
      } catch (_) {
        if (session == _session) _record('mutation_failed');
        rethrow;
      } finally {
        // Only this serialized operation owns this overlay. Never restore a
        // previously cached full snapshot over a newer server result.
        if (session == _session) {
          pending.remove(id);
          if (pending.isEmpty) _optimistic.remove(uid);
          _invalidate(uid);
        }
      }
    } finally {
      done.complete();
      if (identical(_tails[key], done.future)) _tails.remove(key);
    }
  }

  List<Purchase> _mergeOptimistic(String uid, List<Purchase> source) {
    final pending = _optimistic[uid];
    return List.unmodifiable(
      source.map((item) => pending?[_identity(item)] ?? item),
    );
  }
}
