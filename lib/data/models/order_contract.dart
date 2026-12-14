/// Domain values use existing Firestore wire names, not enum indices.
enum CaseStatus {
  pending,
  received,
  complete;

  static CaseStatus? parse(String value) =>
      values.where((item) => item.name == value).firstOrNull;
}

enum OrderPaymentStatus {
  awaitingCheckout('awaiting_checkout'),
  checkoutCreated('checkout_created'),
  paid('paid'),
  failed('failed'),
  cancelled('cancelled'),
  expired('expired');

  const OrderPaymentStatus(this.wire);
  final String wire;

  static OrderPaymentStatus? parse(String value) =>
      values.where((item) => item.wire == value).firstOrNull;
}

/// Whole New Taiwan dollars. The active hosted checkout never converts units.
enum CheckoutPlan {
  city('城市極簡告別', 120000, 'NT\$ 120,000'),
  family('家庭溫馨告別', 220000, 'NT\$ 220,000'),
  nature('自然環保告別（樹葬／海葬）', 150000, 'NT\$ 150,000（不含政府規費）'),
  memorial('QR 紀念碑 / 數位追思牌', 150000, 'NT\$ 150,000');

  const CheckoutPlan(this.label, this.amountTwd, this.priceLabel);
  final String label;
  final int amountTwd;
  final String priceLabel;

  static CheckoutPlan resolve(String label, String priceLabel) {
    for (final plan in values) {
      if (plan.label == label && plan.priceLabel == priceLabel) return plan;
    }
    throw StateError('checkout-plan-invalid');
  }
}

/// An operation identifier must be safe as one Firestore document segment.
bool validOperationId(String value) =>
    RegExp(r'^[A-Za-z0-9_-]{1,200}$').hasMatch(value);
