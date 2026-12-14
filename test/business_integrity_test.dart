import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:warmmemo/core/export/compliance_exporter.dart';
import 'package:warmmemo/data/firebase/draft_service.dart';
import 'package:warmmemo/data/models/draft_models.dart';
import 'package:warmmemo/data/models/admin_models.dart';
import 'package:warmmemo/data/repositories/order_repository.dart';
import 'package:warmmemo/data/models/order_contract.dart';
import 'package:warmmemo/domain/order_workflow.dart';
import 'package:warmmemo/data/models/purchase.dart';
import 'package:warmmemo/data/services/purchase_service.dart';
import 'package:warmmemo/data/services/token_wallet_service.dart';
import 'package:warmmemo/data/services/payment_service.dart';
import 'package:warmmemo/core/utils/app_error_info.dart';
import 'package:warmmemo/features/final_countdown/financial_footing_model.dart';

void main() {
  test('catalog contains four distinct plans with canonical whole TWD prices', () {
    expect(CheckoutPlan.values.map((p) => p.amountTwd), [
      120000, 220000, 150000, 150000,
    ]);
    for (final plan in CheckoutPlan.values) {
      expect(CheckoutPlan.resolve(plan.label, plan.priceLabel), plan);
    }
    expect(
      () => CheckoutPlan.resolve(CheckoutPlan.family.label, CheckoutPlan.city.priceLabel),
      throwsStateError,
    );
    expect(validOperationId('abc_123-xyz'), isTrue);
    expect(validOperationId('bad/path'), isFalse);
    expect(validOperationId(''), isFalse);
    expect(OrderWorkflow.canChangeCaseStatus(from: 'unknown', to: 'pending'), isFalse);
    expect(OrderWorkflow.canChangePaymentStatus(from: 'paid', to: 'failed'), isFalse);
  });

  test('completion requires paid and a delivered milestone within the canonical schedule', () {
    final order = Purchase(
      planName: 'fixture', priceLabel: 'fixture', priceAmount: 1,
      status: 'received', paymentStatus: 'paid',
    );
    final done = DeliveryMilestone(code: 'delivered', label: 'Delivered', status: 'done');
    expect(OrderWorkflow.canMarkComplete(order), isFalse);
    expect(OrderWorkflow.canMarkComplete(order.copyWith(deliverySchedule: [done])), isTrue);
    expect(OrderWorkflow.canMarkComplete(order.copyWith(
      deliverySchedule: [...defaultDeliveryMilestones(), done],
    )), isFalse);
  });

  test('checkout recovers a single document and rejects changed plan or unsafe ID', () async {
    final db = FakeFirebaseFirestore();
    final service = PurchaseService(firestore: db);
    final id = service.newCheckoutAttemptId('u');
    final order = await service.createOrRecoverCheckout(uid: 'u', plan: CheckoutPlan.family, attemptId: id);
    final replay = await service.createOrRecoverCheckout(uid: 'u', plan: CheckoutPlan.family, attemptId: id);
    expect(replay.id, order.id);
    expect(replay.createdAt, order.createdAt);
    expect(replay.priceAmount, 220000);
    expect((await service.fetchUserOrders('u')).length, 1);
    await expectLater(service.createOrRecoverCheckout(uid: 'u', plan: CheckoutPlan.city, attemptId: id), throwsStateError);
    await expectLater(service.createOrRecoverCheckout(uid: 'u', plan: CheckoutPlan.city, attemptId: 'bad/path'), throwsArgumentError);
    final ref = db.doc(order.docPath!);
    await ref.update({'proposal': {'note': 'keep'}});
    final checkout = order.copyWith(
      paymentStatus: 'checkout_created',
      invoiceId: 'hosted_$id',
      checkoutUrl: 'https://buy.stripe.com/test?client_reference_id=$id',
    );
    await service.updateOrderCheckout(uid: 'u', purchase: checkout);
    await service.updateOrderCheckout(uid: 'u', purchase: checkout);
    expect((await ref.get()).data()?['proposal'], {'note': 'keep'});
    await ref.update({'paymentStatus': 'paid'});
    await expectLater(service.updateOrderCheckout(uid: 'u', purchase: checkout), throwsStateError);
  });

  test('checkout rejects unsafe URL, missing document and owner mismatch', () async {
    final db = FakeFirebaseFirestore();
    final service = PurchaseService(firestore: db);
    final order = await service.createOrRecoverCheckout(uid: 'u', plan: CheckoutPlan.city, attemptId: 'safe-id');
    final invalid = order.copyWith(
      paymentStatus: 'checkout_created',
      invoiceId: 'hosted_safe-id',
      checkoutUrl: 'https://evil.invalid/pay',
    );
    await expectLater(service.updateOrderCheckout(uid: 'u', purchase: invalid), throwsStateError);
    await expectLater(service.updateOrderCheckout(uid: 'other', purchase: invalid), throwsStateError);
    await db.doc(order.docPath!).delete();
    await expectLater(service.updateOrderCheckout(uid: 'u', purchase: invalid), throwsStateError);
    await expectLater(service.updateOrder(uid: 'u', previous: order, purchase: order), throwsStateError);
    expect((await db.doc(order.docPath!).get()).exists, isFalse);
  });

  test('transaction preserves unrelated edits and rejects conflicting writes', () async {
    final db = FakeFirebaseFirestore();
    final service = PurchaseService(firestore: db);
    final original = await service.createOrRecoverCheckout(uid: 'u', plan: CheckoutPlan.city, attemptId: 'edit-id');
    final ref = db.doc(original.docPath!);
    await ref.update({'proposal': {'note': 'new proposal'}, 'notes': 'other admin'});
    final committed = await service.updateOrder(
      uid: 'u', previous: original, purchase: original.copyWith(status: 'received'),
    );
    expect(committed.status, 'received');
    expect(committed.notes, 'other admin');
    expect(committed.proposal?.note, 'new proposal');
    await expectLater(service.updateOrder(
      uid: 'u', previous: original, purchase: original.copyWith(notes: 'stale edit'),
    ), throwsStateError);
    expect((await ref.get()).data()?['notes'], 'other admin');
    await expectLater(service.updateOrder(
      uid: 'other', previous: committed, purchase: committed.copyWith(notes: 'wrong owner'),
    ), throwsStateError);
    await expectLater(service.updateOrder(
      uid: 'u', previous: original.copyWith(id: 'wrong'), purchase: committed,
    ), throwsStateError);
  });

  test('wallet operation replay never debits twice and binds service', () async {
    final db = FakeFirebaseFirestore();
    final service = TokenWalletService(firestore: db);
    await db.collection('users').doc('u').set({'tokenBalance': 2});
    final id = service.newOperationId('u');
    final first = await service.consume(uid: 'u', type: AdvancedServiceType.memorialPreview, operationId: id);
    expect(first.ok, isTrue);
    final replay = await service.consume(uid: 'u', type: AdvancedServiceType.memorialPreview, operationId: id);
    expect(replay.ok, isTrue);
    expect(replay.balanceAfter, 1);
    final conflict = await service.consume(uid: 'u', type: AdvancedServiceType.obituaryGenerate, operationId: id);
    expect(conflict.errorCode, 'operation-conflict');
    final bad = await service.consume(uid: 'u', type: AdvancedServiceType.memorialPreview, operationId: 'bad/path');
    expect(bad.errorCode, 'invalid-operation-id');
    final user = db.collection('users').doc('u');
    expect((await user.get()).data()?['tokenBalance'], 1);
    expect((await user.get()).data()?['tokenOperationId'], id);
    final log = (await user.collection('tokenLogs').get()).docs.single;
    expect(log.id, id);
    expect(log.data()['balanceBefore'], 2);
    expect(log.data()['balanceAfter'], 1);
  });

  test('debit session suppresses duplicate in-flight requests and allows a new action', () async {
    final db = FakeFirebaseFirestore();
    await db.collection('users').doc('u').set({'tokenBalance': 2});
    final service = TokenWalletService(firestore: db);
    final session = TokenDebitSession(service: service);
    final pending = session.consume('u', AdvancedServiceType.memorialPreview);
    expect(await session.consume('u', AdvancedServiceType.memorialPreview), isNull);
    expect((await pending)?.ok, isTrue);
    expect((await session.consume('u', AdvancedServiceType.memorialPreview))?.ok, isTrue);
    expect((await session.consume('u', AdvancedServiceType.memorialPreview))?.errorCode, 'insufficient-balance');
    expect(await service.getBalance('u'), 0);
  });

  test('uncertain debit acknowledgement is replayed with the same operation ID', () async {
    final db = FakeFirebaseFirestore();
    await db.collection('users').doc('u').set({'tokenBalance': 2});
    var loseResponse = true;
    final service = TokenWalletService(
      firestore: db,
      transactionRunner: <T>(TransactionHandler<T> handler) async {
        final result = await db.runTransaction(handler);
        if (loseResponse) {
          loseResponse = false;
          throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
        }
        return result;
      },
    );
    final session = TokenDebitSession(service: service);
    expect((await session.consume('u', AdvancedServiceType.memorialPreview))?.ok, isFalse);
    expect(await service.getBalance('u'), 1);
    expect((await session.consume('u', AdvancedServiceType.memorialPreview))?.ok, isTrue);
    expect(await service.getBalance('u'), 1);
    expect((await db.collection('users').doc('u').collection('tokenLogs').get()).docs.length, 1);
  });

  test('wallet retries one denied commit using the same operation ID', () async {
    final db = FakeFirebaseFirestore();
    final user = db.collection('users').doc('retry-wallet');
    await user.set({'tokenBalance': 2});
    var attempts = 0;
    final service = TokenWalletService(
      firestore: db,
      transactionRunner: <T>(TransactionHandler<T> handler) async {
        final result = await db.runTransaction(handler);
        if (++attempts == 1) {
          // A committed operation followed by an uncertain denial must replay,
          // never deduct a second token.
          throw FirebaseException(
            plugin: 'cloud_firestore',
            code: 'permission-denied',
          );
        }
        return result;
      },
    );
    final result = await service.consume(
      uid: user.id,
      type: AdvancedServiceType.memorialPreview,
      operationId: 'same-op',
    );
    expect(result.ok, isTrue);
    expect(attempts, 2);
    expect(await service.getBalance(user.id), 1);
    expect((await user.collection('tokenLogs').get()).docs.single.id, 'same-op');
  });

  test('wallet retries contention against a fresh balance', () async {
    final db = FakeFirebaseFirestore();
    final user = db.collection('users').doc('contended-wallet');
    await user.set({'tokenBalance': 1});
    final other = TokenWalletService(firestore: db);
    var attempts = 0;
    final service = TokenWalletService(
      firestore: db,
      transactionRunner: <T>(TransactionHandler<T> handler) async {
        if (++attempts == 1) {
          final winner = await other.consume(
            uid: user.id,
            type: AdvancedServiceType.memorialPreview,
            operationId: 'winner',
          );
          expect(winner.ok, isTrue);
          throw FirebaseException(
            plugin: 'cloud_firestore',
            code: 'permission-denied',
          );
        }
        return db.runTransaction(handler);
      },
    );
    final result = await service.consume(
      uid: user.id,
      type: AdvancedServiceType.memorialPreview,
      operationId: 'contender',
    );
    expect(result.errorCode, 'insufficient-balance');
    expect(attempts, 2);
    expect(await service.getBalance(user.id), 0);
    expect((await user.collection('tokenLogs').get()).docs.single.id, 'winner');
  });

  test('wallet returns persistent authorization denial after one retry', () async {
    final db = FakeFirebaseFirestore();
    var attempts = 0;
    final service = TokenWalletService(
      firestore: db,
      transactionRunner: <T>(TransactionHandler<T> handler) async {
        attempts++;
        throw FirebaseException(
          plugin: 'cloud_firestore',
          code: 'permission-denied',
        );
      },
    );
    final result = await service.consume(
      uid: 'denied-wallet',
      type: AdvancedServiceType.memorialPreview,
      operationId: 'denied',
    );
    expect(result.ok, isFalse);
    expect(result.errorCode, 'permission-denied');
    expect(attempts, 2);
  });

  test('hosted URL rejects authority tricks and missing path', () {
    for (final link in ['https://name@buy.stripe.com/test', 'https://buy.stripe.com:8443/test', 'https://buy.stripe.com']) {
      final payment = PaymentService(paymentLink120000: link);
      expect(() => payment.hostedCheckoutUriForAmount(120000), throwsStateError);
    }
  });

  test('conflicts and paid retries have safe operator messages', () {
    expect(appErrorInfo(StateError('order-edit-conflict'), fallback: 'fallback').code, 'order-edit-conflict');
    expect(appErrorInfo(StateError('checkout-attempt-already-completed'), fallback: 'fallback').message, contains('先前訂單'));
  });

  group('PR C contracts', () {
    final contract = jsonDecode(
      File('test/fixtures/business_contract.json').readAsStringSync(),
    ) as Map<String, dynamic>;

    test('catalog and full checkout wire golden are stable', () {
      expect(
        CheckoutPlan.values.map((p) => [p.label, p.amountTwd, p.priceLabel]).toList(),
        contract['catalog'],
      );
      final golden = (contract['goldenCheckout'] as Map).cast<String, dynamic>();
      final plan = CheckoutPlan.city;
      final purchase = Purchase(
        planName: plan.label, priceLabel: plan.priceLabel,
        priceAmount: plan.amountTwd, status: 'pending',
        paymentProvider: 'stripe', paymentStatus: 'awaiting_checkout',
        paymentCurrency: 'twd', userId: 'customer-fixture',
        createdAt: DateTime.utc(2026),
      );
      expect(purchase.toMap(), golden);
      expect(Purchase.fromMap(golden).toMap(), golden);
    });

    test('shared workflow scenarios match independent expected decisions', () {
      for (final entry in contract['scenarios'] as List) {
        final s = (entry as Map).cast<String, dynamic>();
        final previous = Purchase(
          planName: 'fixture', priceLabel: 'fixture', priceAmount: 1,
          status: s['fromCase'] as String,
          paymentStatus: s['fromPayment'] as String,
        );
        final next = previous.copyWith(
          status: s['toCase'] as String,
          paymentStatus: s['toPayment'] as String,
          deliverySchedule: (s['schedule'] as List)
              .map((item) => DeliveryMilestone.fromMap((item as Map).cast<String, dynamic>()))
              .toList(),
        );
        var allowed = true;
        try {
          OrderWorkflow.assertTransitionAllowed(previous: previous, next: next);
        } on StateError {
          allowed = false;
        }
        expect(allowed, s['allowed'], reason: s['id'] as String);
      }
    });

    test('seeded financial properties and independent integer oracle', () {
      final random = Random(20261214);
      for (var i = 0; i < 500; i++) {
        final cash = random.nextInt(10000000);
        final investments = random.nextInt(10000000);
        final other = random.nextInt(10000000);
        final debt = random.nextInt(10000000);
        final expenses = random.nextInt(1000000) + 1;
        final target = random.nextInt(120);
        FinancialFootingSnapshot snapshot(int liability, int monthly) =>
            FinancialFootingSnapshot(
              liquidCash: cash.toDouble(), investments: investments.toDouble(),
              nonLiquidAssets: other.toDouble(), liabilities: liability.toDouble(),
              monthlyEssentials: monthly.toDouble(), targetMonths: target.toDouble(),
            );
        final base = snapshot(debt, expenses);
        expect(base.estimatedNetWorth, cash + investments + other - debt, reason: 'seed 20261214 case $i');
        expect(base.cashBufferMonths, closeTo(cash / expenses, 1e-9));
        expect(base.bufferStatus, cash >= expenses * target
            ? FinancialBufferStatus.meetsTarget : FinancialBufferStatus.belowTarget);
        expect(snapshot(debt + 1, expenses).estimatedNetWorth, lessThan(base.estimatedNetWorth!));
        expect(snapshot(debt, expenses + 1).cashBufferMonths, lessThanOrEqualTo(base.cashBufferMonths!));
      }
    });

    test('seeded wallet operation sequences agree with independent ledger model', () async {
      final random = Random(20261214);
      final db = FakeFirebaseFirestore();
      final service = TokenWalletService(firestore: db);
      final user = db.collection('users').doc('model-wallet');
      await user.set({'tokenBalance': 8});
      final seen = <String, AdvancedServiceType>{};
      var balance = 8;
      for (var i = 0; i < 100; i++) {
        final id = 'op-${random.nextInt(16)}';
        final type = AdvancedServiceType.values[random.nextInt(AdvancedServiceType.values.length)];
        final prior = seen[id];
        final expected = prior != null
            ? prior == type
            : balance > 0;
        if (prior == null && balance > 0) {
          seen[id] = type;
          balance--;
        }
        final result = await service.consume(uid: user.id, type: type, operationId: id);
        expect(result.ok, expected, reason: 'seed 20261214 action $i');
        expect(await service.getBalance(user.id), balance);
        expect((await user.collection('tokenLogs').get()).docs.length, seen.length);
      }
    });
  });

  group('Compliance export contracts', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    final occurredAt = DateTime.utc(2026, 12, 14);
    final metrics = DraftMetrics(totalUsers: 2, totalReads: 9, totalClicks: 4);
    final events = [
      NotificationEvent(
        userId: 'fixture,one',
        channel: 'email',
        status: 'sent',
        tone: '=1+1',
        draftType: 'memorial',
        occurredAt: occurredAt,
      ),
      NotificationEvent(
        userId: 'fixture-two',
        channel: 'line',
        status: 'pending',
        occurredAt: occurredAt,
      ),
    ];

    test('history and draft export produces four offline files with safe CSV', () async {
      final bundles = [
        UserComplianceSnapshot(
          userId: 'fixture,one',
          memorialDraft: MemorialDraft(name: '王小明', willNote: 'not-exported'),
          obituaryDraft: ObituaryDraft(deceasedName: '@fixture'),
          stats: DraftStats(readCount: 9, clickCount: 4),
          lastReminderAt: occurredAt,
        ),
        UserComplianceSnapshot(
          userId: 'fixture-two',
          stats: DraftStats(readCount: 0, clickCount: 0),
        ),
      ];
      var shares = 0;
      var networkCalls = 0;
      await HttpOverrides.runZoned(
        () => ComplianceExporter.exportHistoryWithDrafts(
          events, metrics, bundles,
          share: (files, text) async {
            shares++;
            expect(text, 'WarmMemo 歷史與合規紀錄');
            expect(files.map((file) => file.name), [
              'history.csv', 'history.pdf', 'compliance-drafts.csv', 'compliance-drafts.pdf',
            ]);
            expect(files.map((file) => file.mimeType), [
              'text/csv', 'application/pdf', 'text/csv', 'application/pdf',
            ]);
            final history = utf8.decode(await files[0].readAsBytes());
            expect(history, contains('活躍用戶,2\n總閱讀,9\n總點擊,4\n'));
            expect(history, contains('userId,channel,status,tone,draftType,occurredAt\n'));
            expect(history, contains('"fixture,one","email","sent","\'=1+1","memorial",${occurredAt.toIso8601String()}'));
            expect(history, contains('"fixture-two","line","pending","","",${occurredAt.toIso8601String()}'));
            final drafts = utf8.decode(await files[2].readAsBytes());
            expect(drafts, contains('userId,memorialName,obituaryName,readCount,clickCount,lastReminderAt\n'));
            expect(drafts, contains('"fixture,one","王小明","\'@fixture",9,4,${occurredAt.toIso8601String()}'));
            expect(drafts, contains('"fixture-two","","",0,0,\n'));
            expect(drafts, isNot(contains('not-exported')));
            for (final index in [1, 3]) {
              final bytes = await files[index].readAsBytes();
              final pdf = latin1.decode(bytes);
              expect(pdf, startsWith('%PDF-'));
              expect(pdf, contains('%%EOF'));
              expect(pdf, contains('/FontFile2'));
              expect(bytes.length, greaterThan(1000));
            }
          },
        ),
        createHttpClient: (_) {
          networkCalls++;
          throw StateError('Unexpected export network access');
        },
      );
      expect(shares, 1);
      expect(networkCalls, 0);
    });

    test('empty history export retains headers and reports share failure', () async {
      final failure = StateError('synthetic share failure');
      await expectLater(
        ComplianceExporter.exportHistory(
          [],
          DraftMetrics(totalUsers: 0, totalReads: 0, totalClicks: 0),
          share: (files, text) async {
            expect(text, 'WarmMemo 歷史紀錄');
            expect(files.map((file) => file.name), [
              'warmmemo_history.csv', 'warmmemo_history.pdf',
            ]);
            expect(
              utf8.decode(await files[0].readAsBytes()),
              'WarmMemo 歷史紀錄\n活躍用戶,0\n總閱讀,0\n總點擊,0\n\nuserId,channel,status,tone,draftType,occurredAt\n',
            );
            expect(latin1.decode(await files[1].readAsBytes()), startsWith('%PDF-'));
            throw failure;
          },
        ),
        throwsA(same(failure)),
      );
    });
  });

  group('PR D runtime fault contracts', () {
    test('same-order writes serialize and failure does not overwrite the next mutation', () async {
      final db = FakeFirebaseFirestore();
      final service = _ControlledPurchaseService(db);
      final repo = OrderRepository(service: service);
      final original = await service.createOrRecoverCheckout(
        uid: 'runtime', plan: CheckoutPlan.city, attemptId: 'order',
      );
      final first = repo.updateOrderOptimistic(
        uid: 'runtime', previous: original, next: original.copyWith(notes: 'failed'),
      );
      final failure = expectLater(first, throwsStateError);
      await service.entered.future;
      final second = repo.updateOrderOptimistic(
        uid: 'runtime', previous: original, next: original.copyWith(notes: 'saved'),
      );
      expect(service.calls, 1);
      service.release.complete();
      await failure;
      final saved = await second;
      expect(saved.notes, 'saved');
      expect(service.calls, 2);
      expect((await repo.fetchOrders('runtime')).single.notes, 'saved');
      expect(repo.runtimeCounts['mutation_queued'], 1);
      expect(repo.runtimeCounts['mutation_failed'], 1);
      expect(repo.runtimeCounts['mutation_committed'], 1);
      repo.clearSession();
      expect(repo.runtimeCounts, isEmpty);
    });

    test('late fetch from previous session is rejected', () async {
      final db = FakeFirebaseFirestore();
      final service = _DelayedReadService(db);
      final repo = OrderRepository(service: service);
      final pending = repo.fetchOrders('runtime');
      final failure = expectLater(pending, throwsStateError);
      repo.clearSession();
      service.read.complete([]);
      await failure;
    });

    test('proposal updates invalidate cached orders and preserve payment state', () async {
      final db = FakeFirebaseFirestore();
      final service = PurchaseService(firestore: db);
      final repo = OrderRepository(service: service);
      final original = await service.createOrRecoverCheckout(
        uid: 'proposal-fixture', plan: CheckoutPlan.city, attemptId: 'order',
      );
      final first = await repo.fetchOrders('proposal-fixture');
      expect(first.single.docPath, original.docPath);
      expect((await repo.fetchOrders('proposal-fixture')).single.docPath, original.docPath);
      await repo.updateProposalOptimistic(
        uid: 'proposal-fixture', previous: original, next: original,
      );
      final reloaded = await repo.fetchOrders('proposal-fixture');
      expect(reloaded.single.paymentStatus, original.paymentStatus);
      expect(repo.runtimeCounts['mutation_committed'], 1);
      expect((await repo.watchOrders('proposal-fixture').first).single.docPath, original.docPath);
    });

    test('read begun before a write cannot repopulate the cache', () async {
      final db = FakeFirebaseFirestore();
      final service = _DelayedReadService(db);
      final repo = OrderRepository(service: service);
      final original = await service.createOrRecoverCheckout(
        uid: 'read-fixture', plan: CheckoutPlan.city, attemptId: 'order',
      );
      final pending = repo.fetchOrders('read-fixture');
      final joined = repo.fetchOrders('read-fixture');
      final firstFailure = expectLater(pending, throwsStateError);
      final joinedFailure = expectLater(joined, throwsStateError);
      final saved = await repo.updateOrderOptimistic(
        uid: 'read-fixture', previous: original, next: original.copyWith(notes: 'new'),
      );
      expect(saved.notes, 'new');
      service.read.complete([original]);
      await firstFailure;
      await joinedFailure;
      expect(repo.runtimeCounts['read_superseded'], 1);
    });

    test('publication consent replaces fields, keeps private data, and removes prior slug', () async {
      final db = FakeFirebaseFirestore();
      final service = FirebaseDraftService(firestore: db);
      final draft = MemorialDraft(name: 'Fixture', bio: 'Story', willNote: 'Private will', slug: 'old-slug');
      await service.saveObituary('u', ObituaryDraft(customNote: 'Private obituary'));
      await service.publishMemorial('u', draft, consentedFields: {'name', 'bio'});
      final ref = db.collection('public_memorials').doc('old-slug');
      expect((await ref.get()).data()?['bio'], 'Story');
      expect((await ref.get()).data()?.containsKey('willNote'), isFalse);
      expect((await ref.get()).data()?.containsKey('obituaryCustomNote'), isFalse);
      await service.publishMemorial('u', draft, consentedFields: {'name'});
      expect((await ref.get()).data()?.containsKey('bio'), isFalse);
      expect((await service.loadMemorial('u'))?.willNote, 'Private will');
      await service.saveMemorial('u', MemorialDraft(name: 'Edited', slug: 'new-slug'));
      expect((await service.loadMemorial('u'))?.slug, 'old-slug');
      await service.publishMemorial('u', MemorialDraft(name: 'Fixture', slug: 'new-slug'), consentedFields: {'name'});
      expect((await ref.get()).exists, isFalse);
      await service.unpublishMemorial('u', 'new-slug');
      expect((await service.loadMemorial('u'))?.isPublished, isFalse);
      expect((await db.collection('public_memorials').doc('new-slug').get()).exists, isFalse);
    });

    test('legacy publication cannot be loaded by the new public client', () async {
      final db = FakeFirebaseFirestore();
      final service = FirebaseDraftService(firestore: db);
      await db.collection('public_memorials').doc('legacy').set({'ownerUid': 'u', 'willNote': 'private'});
      expect(await service.loadPublicMemorialBySlug('legacy'), isNull);
      await expectLater(service.publishMemorial('u', MemorialDraft(name: 'Fixture', slug: 'legacy'), consentedFields: {'willNote'}), throwsArgumentError);
    });

    test('CSV preserves literal text and neutralizes formula-like cells', () {
      expect(ComplianceExporter.csvCell('a,b"c'), '"a,b""c"');
      expect(ComplianceExporter.csvCell('=1+1'), '"\'=1+1"');
      expect(ComplianceExporter.csvCell('  @x'), '"\'  @x"');
      expect(ComplianceExporter.csvCell('＋1'), '"\'＋1"');
      expect(ComplianceExporter.csvCell('one\ntwo'), '"one\ntwo"');
      expect(ComplianceExporter.csvCell('\ttext'), '"\'\ttext"');
    });
  });
}

class _ControlledPurchaseService extends PurchaseService {
  _ControlledPurchaseService(FirebaseFirestore db) : super(firestore: db);
  final entered = Completer<void>();
  final release = Completer<void>();
  int calls = 0;

  @override
  Future<Purchase> updateOrder({
    required String uid,
    required Purchase purchase,
    required Purchase previous,
    String? mutationId,
  }) async {
    if (++calls == 1) {
      entered.complete();
      await release.future;
      throw StateError('synthetic write failure');
    }
    return super.updateOrder(uid: uid, purchase: purchase, previous: previous, mutationId: mutationId);
  }
}

class _DelayedReadService extends PurchaseService {
  _DelayedReadService(FirebaseFirestore db) : super(firestore: db);
  final read = Completer<List<Purchase>>();

  @override
  Future<List<Purchase>> fetchUserOrders(String uid, {int? limit}) => read.future;
}
