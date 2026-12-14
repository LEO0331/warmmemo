import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:warmmemo/data/models/order_contract.dart';
import 'package:warmmemo/domain/order_workflow.dart';
import 'package:warmmemo/data/models/purchase.dart';
import 'package:warmmemo/data/services/purchase_service.dart';
import 'package:warmmemo/data/services/token_wallet_service.dart';
import 'package:warmmemo/data/services/payment_service.dart';
import 'package:warmmemo/core/utils/app_error_info.dart';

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
}
