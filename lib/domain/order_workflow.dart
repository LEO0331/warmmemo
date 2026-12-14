import '../data/models/order_contract.dart';
import '../data/models/purchase.dart';

class OrderWorkflow {
  static final List<String> caseStatuses = List<String>.unmodifiable(
    CaseStatus.values.map((value) => value.name),
  );
  static final List<String> paymentStatuses = List<String>.unmodifiable(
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
