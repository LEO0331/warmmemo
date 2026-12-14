import '../models/purchase.dart';

enum PaymentProvider { stripe, ecpay, linepay }

class PaymentResult {
  const PaymentResult({
    required this.provider,
    required this.invoiceId,
    required this.checkoutUrl,
  });

  final PaymentProvider provider;
  final String invoiceId;
  final String checkoutUrl;
}

/// The active browser checkout surface. No HTTP or Firebase client is used.
class PaymentService {
  PaymentService({
    String? paymentLink120000,
    String? paymentLink150000,
    String? paymentLink220000,
  }) : _paymentLink120000 = paymentLink120000 ?? _defaultPaymentLink120000,
       _paymentLink150000 = paymentLink150000 ?? _defaultPaymentLink150000,
       _paymentLink220000 = paymentLink220000 ?? _defaultPaymentLink220000;

  static final PaymentService instance = PaymentService();

  final String _paymentLink120000;
  final String _paymentLink150000;
  final String _paymentLink220000;

  static const _defaultPaymentLink120000 = String.fromEnvironment(
    'STRIPE_PAYMENT_LINK_120000',
    defaultValue: '',
  );
  static const _defaultPaymentLink150000 = String.fromEnvironment(
    'STRIPE_PAYMENT_LINK_150000',
    defaultValue: '',
  );
  static const _defaultPaymentLink220000 = String.fromEnvironment(
    'STRIPE_PAYMENT_LINK_220000',
    defaultValue: '',
  );

  String? hostedCheckoutUrlForAmount(int amountCents) {
    return _resolveHostedPaymentLink(amountCents: amountCents);
  }

  Uri hostedCheckoutUriForAmount(int amountCents, {String? clientReferenceId}) {
    final rawUrl = hostedCheckoutUrlForAmount(amountCents);
    if (rawUrl == null || rawUrl.isEmpty) {
      final key = missingHostedLinkKeyForAmount(amountCents);
      throw StateError('payment-link-missing:$key');
    }
    final uri = Uri.tryParse(rawUrl);
    if (uri == null ||
        !uri.isScheme('https') ||
        uri.host.toLowerCase() != 'buy.stripe.com' ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.path.isEmpty) {
      throw StateError('payment-link-invalid');
    }
    if (clientReferenceId == null) return uri;
    if (!RegExp(r'^[A-Za-z0-9_-]{1,200}$').hasMatch(clientReferenceId)) {
      throw StateError('payment-reference-invalid');
    }
    return uri.replace(
      queryParameters: {
        ...uri.queryParameters,
        'client_reference_id': clientReferenceId,
      },
    );
  }

  Uri? hostedCheckoutResendUri(Purchase order) {
    final id = order.id;
    // The hosted marker selects the checkout flow. Configuration supplies the URL.
    if (id == null ||
        order.paymentProvider != PaymentProvider.stripe.name ||
        order.invoiceId != 'hosted_$id') {
      return null;
    }
    try {
      return hostedCheckoutUriForAmount(
        order.priceAmount,
        clientReferenceId: id,
      );
    } on StateError {
      return null;
    }
  }

  String? _resolveHostedPaymentLink({required int amountCents}) {
    // 兼容兩種單位：
    // 1) 120000 / 150000 / 220000（目前 UI 解析的金額）
    // 2) 12000000 / 15000000 / 22000000（若未來改為分）
    switch (amountCents) {
      case 120000:
      case 12000000:
        return _paymentLink120000.isEmpty ? null : _paymentLink120000;
      case 150000:
      case 15000000:
        return _paymentLink150000.isEmpty ? null : _paymentLink150000;
      case 220000:
      case 22000000:
        return _paymentLink220000.isEmpty ? null : _paymentLink220000;
      default:
        return null;
    }
  }

  String missingHostedLinkKeyForAmount(int amountCents) {
    switch (amountCents) {
      case 120000:
      case 12000000:
        return 'STRIPE_PAYMENT_LINK_120000';
      case 150000:
      case 15000000:
        return 'STRIPE_PAYMENT_LINK_150000';
      case 220000:
      case 22000000:
        return 'STRIPE_PAYMENT_LINK_220000';
      default:
        return 'STRIPE_PAYMENT_LINK_<PLAN_AMOUNT>';
    }
  }
}
