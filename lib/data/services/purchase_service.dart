import 'dart:convert';
import 'dart:developer' as developer;

import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/purchase.dart';
import '../models/order_contract.dart';
import '../../domain/order_workflow.dart';

class BatchUpdateSkip {
  BatchUpdateSkip({
    required this.orderId,
    required this.planName,
    required this.userId,
    required this.reason,
  });

  final String orderId;
  final String planName;
  final String userId;
  final String reason;
}

class BatchUpdateReport {
  BatchUpdateReport({
    required this.selectedCount,
    required this.updatedCount,
    required this.skipped,
  });

  final int selectedCount;
  final int updatedCount;
  final List<BatchUpdateSkip> skipped;

  int get skippedCount => skipped.length;
}

/// Query-boundary adapter for pagination. Production uses the SDK value
/// cursor; tests can verify the exact cursor without relying on fake SDK
/// support for collection-group document-key cursors.
typedef AdminOrderCursorApplier =
    Query<Map<String, dynamic>> Function(
      Query<Map<String, dynamic>> query,
      List<Object?> values,
    );

class PurchaseService {
  PurchaseService({
    FirebaseFirestore? firestore,
    AdminOrderCursorApplier? adminOrderCursorApplier,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _adminOrderCursorApplier =
           adminOrderCursorApplier ?? ((query, values) => query.startAfter(values));

  static final PurchaseService instance = PurchaseService();

  final FirebaseFirestore _firestore;
  final AdminOrderCursorApplier _adminOrderCursorApplier;

  CollectionReference<Map<String, dynamic>> get _users =>
      _firestore.collection('users');

  /// Read-only diagnostic used by the admin console.
  Future<void> verifyAdminOrderQuery() async {
    await _firestore
        .collectionGroup('orders')
        .orderBy(FieldPath.documentId)
        .limit(1)
        .get();
  }

  /// Legacy fixture/import entry point. New checkout must use
  /// createOrRecoverCheckout with a stable attempt ID.
  Future<Purchase> createOrder({
    required String uid,
    required Purchase purchase,
  }) async {
    final normalized = purchase
        .copyWith(userId: uid, schemaVersion: Purchase.currentSchemaVersion)
        .normalizedForStorage();
    final doc = await _users
        .doc(uid)
        .collection('orders')
        .add(normalized.toMap());
    return normalized.copyWith(id: doc.id, userId: uid, docPath: doc.path);
  }

  /// Allocate before the first network write; retries use the same ID.
  String newCheckoutAttemptId(String uid) =>
      _users.doc(uid).collection('orders').doc().id;

  Future<Purchase> createOrRecoverCheckout({
    required String uid,
    required CheckoutPlan plan,
    required String attemptId,
  }) async {
    if (!validOperationId(attemptId)) {
      throw ArgumentError('Invalid checkout attempt ID.');
    }
    final ref = _users.doc(uid).collection('orders').doc(attemptId);
    final initial = Purchase(
      id: attemptId,
      userId: uid,
      docPath: ref.path,
      planName: plan.label,
      priceLabel: plan.priceLabel,
      priceAmount: plan.amountTwd,
      status: CaseStatus.pending.name,
      paymentProvider: 'stripe',
      paymentStatus: OrderPaymentStatus.awaitingCheckout.wire,
      paymentCurrency: 'twd',
    );
    return _firestore.runTransaction((tx) async {
      final snapshot = await tx.get(ref);
      final data = snapshot.data();
      if (data == null) {
        tx.set(ref, initial.toMap());
        return initial;
      }
      final order = Purchase.fromMap(data, id: ref.id, docPath: ref.path);
      if (order.userId != uid ||
          order.planName != plan.label ||
          order.priceLabel != plan.priceLabel ||
          order.priceAmount != plan.amountTwd ||
          order.paymentProvider != 'stripe' ||
          order.paymentCurrency != 'twd') {
        throw StateError('checkout-attempt-conflict');
      }
      return order;
    });
  }

  Stream<List<Purchase>> userOrders(String uid) {
    return _users
        .doc(uid)
        .collection('orders')
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map(
          (snapshot) => snapshot.docs
              .map(
                (doc) => Purchase.fromMap(
                  doc.data(),
                  id: doc.id,
                  docPath: doc.reference.path,
                ),
              )
              .toList(),
        );
  }

  Future<List<Purchase>> fetchUserOrders(String uid, {int? limit}) async {
    Query<Map<String, dynamic>> query = _users
        .doc(uid)
        .collection('orders')
        .orderBy('createdAt', descending: true);
    if (limit != null) {
      query = query.limit(limit);
    }
    final snapshot = await query.get();
    return snapshot.docs
        .map(
          (doc) => Purchase.fromMap(
            doc.data(),
            id: doc.id,
            docPath: doc.reference.path,
          ),
        )
        .toList();
  }

  Stream<List<Purchase>> adminOrders() {
    return _firestore
        .collectionGroup('orders')
        .snapshots()
        .map((snapshot) => _readAdminOrders(snapshot));
  }

  List<Purchase> _readAdminOrders(
    QuerySnapshot<Map<String, dynamic>> snapshot,
  ) {
    final items = <Purchase>[];
    var invalidCount = 0;
    for (final doc in snapshot.docs) {
      final order = _readAdminOrder(doc, doc.data());
      if (order == null) {
        invalidCount++;
      } else {
        items.add(order);
      }
    }
    if (invalidCount > 0) {
      developer.log(
        'Skipped $invalidCount malformed order documents.',
        name: 'PurchaseService',
      );
    }
    return items;
  }

  Purchase? _readAdminOrder(
    DocumentSnapshot<Map<String, dynamic>> doc,
    Map<String, dynamic> data,
  ) {
    try {
      return Purchase.fromMap(
        data,
        id: doc.id,
        userId: doc.reference.parent.parent?.id,
        docPath: doc.reference.path,
      );
    } on TypeError {
      return null;
    } on UnsupportedError {
      return null; // Firestore can store non-finite numbers that cannot become ints.
    }
  }

  /// Bounded server reads. Legacy scan uses document path order so records
  /// lacking createdAt are not silently lost. No unbounded fallback query.
  Future<({List<Purchase> items, String? cursor})> adminOrdersPage({
    int limit = 5,
    String? startAfterDocPath,
    bool legacyScan = false,
  }) async {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    Query<Map<String, dynamic>> query = _firestore.collectionGroup('orders');
    if (!legacyScan) query = query.orderBy('createdAt', descending: true);
    // A key-only collection-group scan must use ascending key order.
    query = query.orderBy(FieldPath.documentId, descending: !legacyScan);
    if (startAfterDocPath != null) {
      final cursor = _decodeAdminOrdersCursor(startAfterDocPath, legacyScan);
      query = _adminOrderCursorApplier(query, [
        if (!legacyScan) cursor.createdAt,
        cursor.path,
      ]);
    }
    final snapshot = await query.limit(limit + 1).get();
    final docs = snapshot.docs.take(limit).toList();
    final items = <Purchase>[];
    for (final doc in docs) {
      final order = _readAdminOrder(doc, doc.data());
      if (order != null) items.add(order);
    }
    developer.log(
      'Admin page: scanned=${snapshot.docs.length}, decoded=${items.length}, legacy=$legacyScan',
      name: 'PurchaseService',
    );
    await _backfillSchemaIfNeeded(items);
    final next = snapshot.docs.length > limit
        ? _encodeAdminOrdersCursor(docs.last, legacyScan)
        : null;
    return (items: items, cursor: next);
  }

  String _encodeAdminOrdersCursor(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
    bool legacyScan,
  ) {
    final value = doc.data()['createdAt'];
    final Object? encoded;
    if (legacyScan) {
      encoded = null;
    } else if (value is Timestamp) {
      encoded = [value.seconds, value.nanoseconds];
    } else if (value == null || value is String || value is num || value is bool) {
      encoded = value;
    } else {
      throw StateError('order-date-invalid-use-legacy-scan');
    }
    return 'v2|${jsonEncode([legacyScan, encoded, doc.reference.path])}';
  }

  ({Object? createdAt, String path}) _decodeAdminOrdersCursor(
    String raw,
    bool legacyScan,
  ) {
    if (!raw.startsWith('v2|')) throw ArgumentError('Invalid order cursor');
    final decoded = jsonDecode(raw.substring(3));
    if (decoded is! List || decoded.length != 3 ||
        decoded[0] != legacyScan || decoded[2] is! String) {
      throw ArgumentError('Invalid order cursor');
    }
    final path = decoded[2] as String;
    final parts = path.split('/');
    if (parts.length < 2 || parts.length.isOdd ||
        parts[parts.length - 2] != 'orders' || parts.any((p) => p.isEmpty)) {
      throw ArgumentError('Invalid order cursor path');
    }
    final value = decoded[1];
    final Object? date;
    if (value is List && value.length == 2 && value[0] is int && value[1] is int) {
      date = Timestamp(value[0] as int, value[1] as int);
    } else if (value == null || value is String || value is num || value is bool) {
      date = value;
    } else {
      throw ArgumentError('Invalid order cursor date');
    }
    return (createdAt: date, path: path);
  }

  Future<void> _backfillSchemaIfNeeded(List<Purchase> items) async {
    for (final order in items.where((order) => order.needsSchemaMigration)) {
      final ref = _firestore.doc(order.docPath!);
      try {
        await _firestore.runTransaction((transaction) async {
          final snapshot = await transaction.get(ref);
          final data = snapshot.data();
          if (data == null) return;
          final current = _readAdminOrder(snapshot, data);
          if (current == null || !current.needsSchemaMigration) return;
          final normalized = current.normalizedForStorage();
          transaction.update(ref, {
            'schemaVersion': normalized.schemaVersion,
            'priceAmount': normalized.priceAmount,
          });
        });
      } on FirebaseException catch (error) {
        developer.log(
          'Order schema backfill failed (${error.code}).',
          name: 'PurchaseService',
        );
      }
    }
  }

  Future<void> updateOrderProposal({
    required String uid,
    required Purchase purchase,
    Purchase? previous,
  }) async {
    if (purchase.id == null) return;
    final proposal = purchase.proposal;
    final payload = proposal == null || proposal.isEmpty ? null : proposal.toMap();
    final ref = _orderRef(uid, purchase);
    await _firestore.runTransaction((tx) async {
      final data = (await tx.get(ref)).data();
      if (data == null) throw StateError('order-not-found');
      if (data['userId'] != null && data['userId'] != uid) {
        throw StateError('order-owner-conflict');
      }
      if (previous != null) {
        final before = previous.toMap()['proposal'];
        if (!_sameValue(before, data['proposal']) &&
            !_sameValue(payload, data['proposal'])) {
          throw StateError('order-edit-conflict');
        }
      }
      tx.update(ref, {'proposal': payload});
    });
  }

  Future<void> updateOrderCheckout({
    required String uid,
    required Purchase purchase,
  }) async {
    if (purchase.id == null) return;
    final ref = _orderRef(uid, purchase);
    await _firestore.runTransaction((tx) async {
      final snapshot = await tx.get(ref);
      final data = snapshot.data();
      if (data == null) throw StateError('order-not-found');
      final current = Purchase.fromMap(data, id: ref.id, docPath: ref.path);
      if (current.userId != uid) throw StateError('order-owner-conflict');
      final uri = Uri.tryParse(purchase.checkoutUrl ?? '');
      if (current.status == 'complete' ||
          current.paymentStatus == 'paid' ||
          purchase.paymentStatus != 'checkout_created' ||
          purchase.paymentProvider != 'stripe' ||
          purchase.paymentCurrency != 'twd' ||
          purchase.invoiceId != 'hosted_${ref.id}' ||
          uri == null ||
          uri.scheme != 'https' ||
          uri.host != 'buy.stripe.com' ||
          uri.userInfo.isNotEmpty ||
          uri.hasPort ||
          uri.path.isEmpty ||
          !OrderWorkflow.canChangePaymentStatus(
            from: current.paymentStatus ?? 'checkout_created',
            to: 'checkout_created',
          )) {
        throw StateError('workflow-invalid-transition:checkout');
      }
      final payload = <String, Object?>{
        'paymentProvider': purchase.paymentProvider,
        'paymentStatus': purchase.paymentStatus,
        'invoiceId': purchase.invoiceId,
        'checkoutUrl': purchase.checkoutUrl,
        'paymentCurrency': purchase.paymentCurrency,
      };
      if (payload.entries.every((entry) => data[entry.key] == entry.value)) {
        return;
      }
      tx.update(ref, payload);
    });
  }

  DocumentReference<Map<String, dynamic>> _orderRef(
    String uid,
    Purchase order,
  ) {
    final path = order.docPath;
    return path != null && path.isNotEmpty
        ? _firestore.doc(path)
        : _users.doc(uid).collection('orders').doc(order.id);
  }

  // Compare the fields the editor actually changed against the fresh document.
  // A transaction retries on concurrent document writes; unrelated fields are
  // preserved and conflicting edits must be refreshed instead of overwritten.
  Future<Purchase> updateOrder({
    required String uid,
    required Purchase purchase,
    required Purchase previous,
    String? mutationId,
  }) async {
    if (purchase.id == null) return purchase;
    final targetRef = _orderRef(uid, purchase);
    return _firestore.runTransaction((tx) async {
      final snapshot = await tx.get(targetRef);
      final data = snapshot.data();
      if (data == null) throw StateError('order-not-found');
      if (data['userId'] != null && data['userId'] != uid) {
        throw StateError('order-owner-conflict');
      }
      final current = Purchase.fromMap(
        data,
        id: targetRef.id,
        userId: uid,
        docPath: targetRef.path,
      );
      if (previous.id != purchase.id ||
          previous.userId != purchase.userId || previous.docPath != purchase.docPath) {
        throw StateError('order-edit-conflict');
      }
      final before = previous.toMap();
      final desired = purchase.toMap();
      final currentMap = current.toMap();
      const editable = [
        'status', 'paymentStatus', 'paidAt', 'paymentIntentId',
        'verifiedBy', 'verifiedAt', 'verificationNote', 'verificationLogs',
        'companyName', 'contactNumber', 'agentName', 'notes',
        'vendorAssignment', 'materialSelection', 'deliverySchedule',
      ];
      final patch = <String, Object?>{};
      for (final key in editable) {
        if (_sameValue(before[key], desired[key])) continue;
        if (!_sameValue(before[key], currentMap[key])) {
          throw StateError('order-edit-conflict');
        }
        patch[key] = desired[key];
      }
      final next = Purchase.fromMap(
        {...currentMap, ...patch},
        id: targetRef.id,
        userId: uid,
        docPath: targetRef.path,
      );
      OrderWorkflow.assertTransitionAllowed(previous: current, next: next);
      if (current.needsSchemaMigration) {
        patch['schemaVersion'] = Purchase.currentSchemaVersion;
        patch['priceAmount'] = current.normalizedForStorage().priceAmount;
      }
      if (mutationId != null && mutationId.isNotEmpty) {
        patch['clientMutationId'] = mutationId;
        patch['clientUpdatedAt'] = DateTime.now().toIso8601String();
      }
      if (patch.isNotEmpty) tx.update(targetRef, patch);
      return Purchase.fromMap(
        {...currentMap, ...patch},
        id: targetRef.id,
        userId: uid,
        docPath: targetRef.path,
      );
    });
  }

  bool _sameValue(Object? a, Object? b) {
    if (a is List && b is List) {
      return a.length == b.length &&
          List.generate(a.length, (i) => i).every(
            (i) => _sameValue(a[i], b[i]),
          );
    }
    if (a is Map && b is Map) {
      return a.length == b.length && a.keys.every(
        (key) => b.containsKey(key) && _sameValue(a[key], b[key]),
      );
    }
    return a == b;
  }

  Future<BatchUpdateReport> adminBatchUpdate({
    required List<Purchase> purchases,
    String? caseStatus,
    String? paymentStatus,
    String? actor,
  }) async {
    if (purchases.isEmpty) {
      return BatchUpdateReport(
        selectedCount: 0,
        updatedCount: 0,
        skipped: const [],
      );
    }
    var updatedCount = 0;
    final skipped = <BatchUpdateSkip>[];
    for (final order in purchases) {
      final uid = order.userId;
      if (uid == null || uid.isEmpty) {
        skipped.add(
          BatchUpdateSkip(
            orderId: order.id ?? '-',
            planName: order.planName,
            userId: '-',
            reason: '缺少 userId',
          ),
        );
        continue;
      }
      var next = order;
      final changes = <String>[];
      if (caseStatus != null && caseStatus != order.status) {
        if (!OrderWorkflow.canChangeCaseStatus(
          from: order.status,
          to: caseStatus,
        )) {
          skipped.add(
            BatchUpdateSkip(
              orderId: order.id ?? '-',
              planName: order.planName,
              userId: uid,
              reason: '案件狀態不可由 ${order.status} 轉為 $caseStatus',
            ),
          );
          continue;
        }
        next = next.copyWith(status: caseStatus);
        changes.add('status ${order.status} -> $caseStatus');
      }
      final currentPayment = order.paymentStatus ?? 'checkout_created';
      if (paymentStatus != null && paymentStatus != order.paymentStatus) {
        if (!OrderWorkflow.canChangePaymentStatus(
          from: currentPayment,
          to: paymentStatus,
        )) {
          skipped.add(
            BatchUpdateSkip(
              orderId: order.id ?? '-',
              planName: order.planName,
              userId: uid,
              reason: '付款狀態不可由 $currentPayment 轉為 $paymentStatus',
            ),
          );
          continue;
        }
        next = next.copyWith(
          paymentStatus: paymentStatus,
          paidAt: paymentStatus == 'paid' ? DateTime.now() : next.paidAt,
        );
        changes.add('payment ${order.paymentStatus ?? '-'} -> $paymentStatus');
      }
      if (changes.isEmpty) {
        skipped.add(
          BatchUpdateSkip(
            orderId: order.id ?? '-',
            planName: order.planName,
            userId: uid,
            reason: '沒有可更新的欄位',
          ),
        );
        continue;
      }
      if (next.status == 'complete' && !OrderWorkflow.canMarkComplete(next)) {
        skipped.add(
          BatchUpdateSkip(
            orderId: order.id ?? '-',
            planName: order.planName,
            userId: uid,
            reason: 'complete 需要 payment=paid 且已交付里程碑為 done',
          ),
        );
        continue;
      }
      final now = DateTime.now();
      final editor = (actor == null || actor.isEmpty) ? 'admin' : actor;
      final log = VerificationLog(
        actor: editor,
        actedAt: now,
        summary: 'batch: ${changes.join(' | ')}',
        fromStatus: order.status,
        toStatus: next.status,
        fromPaymentStatus: order.paymentStatus,
        toPaymentStatus: next.paymentStatus,
      );
      next = next.copyWith(
        verifiedBy: editor,
        verifiedAt: now,
        verificationLogs: [...order.verificationLogs, log],
      );
      try {
        await updateOrder(uid: uid, purchase: next, previous: order);
        updatedCount++;
      } on StateError catch (error) {
        skipped.add(
          BatchUpdateSkip(
            orderId: order.id ?? '-',
            planName: order.planName,
            userId: uid,
            reason: error.message.toString(),
          ),
        );
      }
    }
    return BatchUpdateReport(
      selectedCount: purchases.length,
      updatedCount: updatedCount,
      skipped: skipped,
    );
  }
}
