import 'dart:developer' as developer;

import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/purchase.dart';
import '../models/order_contract.dart';

class OrderWorkflow {
  static final List<String> caseStatuses = List.unmodifiable(
    CaseStatus.values.map((value) => value.name),
  );
  static final List<String> paymentStatuses = List.unmodifiable(
    OrderPaymentStatus.values.map((value) => value.wire),
  );

  static const _caseTransitions = {
    CaseStatus.pending: {CaseStatus.pending, CaseStatus.received},
    CaseStatus.received: {CaseStatus.received, CaseStatus.complete},
    CaseStatus.complete: {CaseStatus.complete},
  };
  static const _paymentTransitions = {
    OrderPaymentStatus.awaitingCheckout: {
      OrderPaymentStatus.awaitingCheckout,
      OrderPaymentStatus.checkoutCreated,
      OrderPaymentStatus.cancelled,
      OrderPaymentStatus.expired,
    },
    OrderPaymentStatus.checkoutCreated: {
      OrderPaymentStatus.checkoutCreated,
      OrderPaymentStatus.paid,
      OrderPaymentStatus.failed,
      OrderPaymentStatus.cancelled,
      OrderPaymentStatus.expired,
    },
    OrderPaymentStatus.paid: {OrderPaymentStatus.paid},
    OrderPaymentStatus.failed: {
      OrderPaymentStatus.failed,
      OrderPaymentStatus.checkoutCreated,
    },
    OrderPaymentStatus.cancelled: {
      OrderPaymentStatus.cancelled,
      OrderPaymentStatus.checkoutCreated,
    },
    OrderPaymentStatus.expired: {
      OrderPaymentStatus.expired,
      OrderPaymentStatus.checkoutCreated,
    },
  };

  static bool canChangeCaseStatus({required String from, required String to}) {
    return _caseTransitions[CaseStatus.parse(from)]?.contains(
          CaseStatus.parse(to),
        ) ??
        false;
  }

  static bool canChangePaymentStatus({
    required String from,
    required String to,
  }) {
    return _paymentTransitions[OrderPaymentStatus.parse(from)]?.contains(
          OrderPaymentStatus.parse(to),
        ) ??
        false;
  }

  static Map<String, Set<String>> get caseTransitionGraph => {
    for (final entry in _caseTransitions.entries)
      entry.key.name: entry.value.map((value) => value.name).toSet(),
  };

  static Map<String, Set<String>> get paymentTransitionGraph => {
    for (final entry in _paymentTransitions.entries)
      entry.key.wire: entry.value.map((value) => value.wire).toSet(),
  };

  static bool canMarkComplete(Purchase order) {
    final paid = order.paymentStatus == 'paid';
    final deliveredDone = order.deliverySchedule.any(
      (item) => item.code == 'delivered' && item.status == 'done',
    );
    return paid && deliveredDone && order.deliverySchedule.length <= 3;
  }

  static void assertTransitionAllowed({
    required Purchase previous,
    required Purchase next,
  }) {
    final fromCase = previous.status;
    final toCase = next.status;
    if (!canChangeCaseStatus(from: fromCase, to: toCase)) {
      throw StateError('workflow-invalid-transition:status:$fromCase->$toCase');
    }

    final fromPayment = previous.paymentStatus ?? 'checkout_created';
    final toPayment = next.paymentStatus ?? 'checkout_created';
    if (!canChangePaymentStatus(from: fromPayment, to: toPayment)) {
      throw StateError(
        'workflow-invalid-transition:payment:$fromPayment->$toPayment',
      );
    }

    if (toCase == 'complete' && !canMarkComplete(next)) {
      throw StateError(
        'workflow-invalid-transition:complete_requires_paid_and_delivered',
      );
    }
  }
}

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

class PurchaseService {
  PurchaseService({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  static final PurchaseService instance = PurchaseService();

  final FirebaseFirestore _firestore;

  CollectionReference<Map<String, dynamic>> get _users =>
      _firestore.collection('users');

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

  Future<({List<Purchase> items, String? cursor})> adminOrdersPage({
    int limit = 5,
    String? startAfterDocPath,
  }) async {
    final snapshot = await _firestore.collectionGroup('orders').get();
    final items = _readAdminOrders(snapshot);
    items.sort((a, b) {
      final byCreatedAt = b.createdAt.compareTo(a.createdAt);
      if (byCreatedAt != 0) {
        return byCreatedAt;
      }
      return (b.docPath ?? '').compareTo(a.docPath ?? '');
    });
    final startIndex = startAfterDocPath == null
        ? 0
        : _findAdminOrdersStartIndex(
            items,
            cursor: _decodeAdminOrdersCursor(startAfterDocPath),
          );
    final pageItems = items.skip(startIndex).take(limit).toList();
    await _backfillSchemaIfNeeded(pageItems);
    final nextCursor = pageItems.isNotEmpty
        ? _encodeAdminOrdersCursor(
            createdAtIso: pageItems.last.createdAt.toIso8601String(),
            docPath: pageItems.last.docPath ?? '',
          )
        : null;
    return (items: pageItems, cursor: nextCursor);
  }

  String _encodeAdminOrdersCursor({
    required String createdAtIso,
    required String docPath,
  }) {
    return '$createdAtIso|$docPath';
  }

  ({String createdAtIso, String docPath}) _decodeAdminOrdersCursor(String raw) {
    final pivot = raw.indexOf('|');
    if (pivot <= 0 || pivot >= raw.length - 1) {
      throw ArgumentError(
        'Invalid admin orders cursor. Expected "<createdAt>|<docPath>".',
      );
    }
    return (
      createdAtIso: raw.substring(0, pivot),
      docPath: raw.substring(pivot + 1),
    );
  }

  int _findAdminOrdersStartIndex(
    List<Purchase> items, {
    required ({String createdAtIso, String docPath}) cursor,
  }) {
    final cursorIndex = items.indexWhere(
      (item) =>
          item.createdAt.toIso8601String() == cursor.createdAtIso &&
          (item.docPath ?? '') == cursor.docPath,
    );
    if (cursorIndex == -1) {
      throw ArgumentError('Admin orders cursor did not match any record.');
    }
    return cursorIndex + 1;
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
  }) async {
    if (purchase.id == null) return;
    final proposal = purchase.proposal;
    await _orderRef(uid, purchase).update({
      'proposal': proposal == null || proposal.isEmpty
          ? null
          : proposal.toMap(),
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
    Purchase? previous,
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
      if (previous != null && (previous.id != purchase.id ||
          previous.userId != purchase.userId || previous.docPath != purchase.docPath)) {
        throw StateError('order-edit-conflict');
      }
      final before = (previous ?? current).toMap();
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
