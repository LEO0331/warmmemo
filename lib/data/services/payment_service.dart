import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../firebase/auth_service.dart';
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

class PaymentService {
  PaymentService({
    http.Client? client,
    AuthService? authService,
    Future<String?> Function()? idTokenProvider,
    bool? useHostedPaymentLinks,
    String? paymentLink120000,
    String? paymentLink150000,
    String? paymentLink220000,
  }) : _client = client ?? http.Client(),
       _authService = authService,
       _idTokenProvider = idTokenProvider,
       _useHostedPaymentLinks =
           useHostedPaymentLinks ?? _defaultUseHostedPaymentLinks,
       _paymentLink120000 = paymentLink120000 ?? _defaultPaymentLink120000,
       _paymentLink150000 = paymentLink150000 ?? _defaultPaymentLink150000,
       _paymentLink220000 = paymentLink220000 ?? _defaultPaymentLink220000;

  static final PaymentService instance = PaymentService();

  final http.Client _client;
  final AuthService? _authService;
  final Future<String?> Function()? _idTokenProvider;
  final bool _useHostedPaymentLinks;
  final String _paymentLink120000;
  final String _paymentLink150000;
  final String _paymentLink220000;

  static const _defaultBackend =
      'https://asia-east1-warmmemo-1a485.cloudfunctions.net';
  static const _backendHost = String.fromEnvironment(
    'WARMEMO_PAYMENT_BACKEND_URL',
    defaultValue: _defaultBackend,
  );
  static const _functionName = String.fromEnvironment(
    'WARMEMO_PAYMENT_FUNCTION',
    defaultValue: 'createInvoice',
  );
  static const _linePayFunctionName = String.fromEnvironment(
    'WARMEMO_LINEPAY_FUNCTION',
    defaultValue: 'linePayRequest',
  );
  static const _defaultUseHostedPaymentLinksRaw = String.fromEnvironment(
    'WARMEMO_USE_HOSTED_PAYMENT_LINKS',
    defaultValue: 'false',
  );
  static final _defaultUseHostedPaymentLinks =
      _defaultUseHostedPaymentLinksRaw.toLowerCase() == 'true';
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

  bool get useHostedPaymentLinks => _useHostedPaymentLinks;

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

  Future<PaymentResult> createInvoice({
    required String email,
    required String name,
    required int amountCents,
    required String description,
    required PaymentProvider provider,
    String currency = 'twd',
  }) async {
    if (_useHostedPaymentLinks) {
      final hosted = hostedCheckoutUriForAmount(amountCents);
      return PaymentResult(
        provider: PaymentProvider.stripe,
        invoiceId: 'manual_${DateTime.now().millisecondsSinceEpoch}',
        checkoutUrl: hosted.toString(),
      );
    }

    final idToken =
        await (_idTokenProvider?.call() ??
            (_authService ?? AuthService.instance).currentUser?.getIdToken());
    if (idToken == null) {
      throw StateError('使用者尚未驗證，無法建立付款資訊。');
    }

    late final http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse('$_backendHost/$_functionName'),
            headers: {
              HttpHeaders.contentTypeHeader: 'application/json',
              HttpHeaders.authorizationHeader: 'Bearer $idToken',
            },
            body: jsonEncode({
              'email': email,
              'name': name,
              'amountCents': amountCents,
              'description': description,
              'currency': currency,
              'provider': provider.name,
            }),
          )
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      _throwFriendlyTransportError(
        e,
        fallback:
            '無法連線到付款後端。請檢查 `WARMEMO_PAYMENT_BACKEND_URL` 是否為公開 HTTPS 網域，且後端允許跨網域請求。',
      );
    }

    if (response.statusCode >= 400) {
      String backendCode = 'unknown';
      String backendError = response.body;
      try {
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        backendCode = body['code'] as String? ?? backendCode;
        backendError = body['error'] as String? ?? backendError;
      } catch (_) {
        // Keep default code when backend body is not JSON.
      }
      throw StateError(
        '建立付款資訊失敗（$backendCode，HTTP ${response.statusCode}）：$backendError',
      );
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final invoiceId = body['invoiceId'] as String?;
    final checkoutUrl = body['checkoutUrl'] as String?;
    final providerName = body['provider'] as String?;

    if (invoiceId == null || checkoutUrl == null || providerName == null) {
      throw StateError('後端未回傳完整付款資訊。');
    }
    final parsed = Uri.tryParse(checkoutUrl);
    if (parsed == null || !parsed.isScheme('https')) {
      throw StateError('後端回傳的 checkoutUrl 無效：$checkoutUrl');
    }

    final providerValue = PaymentProvider.values
        .where((item) => item.name == providerName)
        .firstOrNull;
    if (providerValue == null) {
      throw StateError('後端回傳未知的付款服務：$providerName');
    }

    return PaymentResult(
      provider: providerValue,
      invoiceId: invoiceId,
      checkoutUrl: checkoutUrl,
    );
  }

  Future<PaymentResult> createLinePayCheckout({
    required int amount,
    required String orderId,
    required String description,
    String currency = 'TWD',
  }) async {
    final idToken =
        await (_idTokenProvider?.call() ??
            (_authService ?? AuthService.instance).currentUser?.getIdToken());
    if (idToken == null) {
      throw StateError('使用者尚未驗證，無法建立付款資訊。');
    }

    final endpoint = Uri.parse('$_backendHost/$_linePayFunctionName');
    late final http.Response response;
    try {
      response = await _client
          .post(
            endpoint,
            headers: {
              HttpHeaders.contentTypeHeader: 'application/json',
              HttpHeaders.authorizationHeader: 'Bearer $idToken',
            },
            body: jsonEncode({
              'amount': amount,
              'currency': currency,
              'orderId': orderId,
              'description': description,
            }),
          )
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      _throwFriendlyTransportError(
        e,
        fallback:
            '無法連線到付款後端。請檢查 `WARMEMO_PAYMENT_BACKEND_URL` 是否為公開 HTTPS 網域，且後端允許跨網域請求。',
      );
    }

    if (response.statusCode >= 400) {
      String backendCode = 'unknown';
      String backendError = response.body;
      try {
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        backendCode = body['code'] as String? ?? backendCode;
        backendError = body['error'] as String? ?? backendError;
      } catch (_) {}
      throw StateError(
        '建立 LINE Pay 付款資訊失敗（$backendCode，HTTP ${response.statusCode}）：$backendError',
      );
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final transactionId = body['invoiceId'] as String?;
    final checkoutUrl = body['checkoutUrl'] as String?;
    if (transactionId == null || checkoutUrl == null) {
      throw StateError('後端未回傳完整 LINE Pay 付款資訊。');
    }
    final parsed = Uri.tryParse(checkoutUrl);
    if (parsed == null || !parsed.isScheme('https')) {
      throw StateError('後端回傳的 checkoutUrl 無效：$checkoutUrl');
    }
    return PaymentResult(
      provider: PaymentProvider.linepay,
      invoiceId: transactionId,
      checkoutUrl: checkoutUrl,
    );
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

  Never _throwFriendlyTransportError(Object error, {required String fallback}) {
    final msg = error.toString();
    if (msg.contains('XMLHttpRequest') ||
        msg.contains('xhr') ||
        msg.contains('CORS')) {
      throw StateError(
        '無法連線到付款後端：XMLHttpRequest error（常見原因：CORS 未允許 Authorization、或 HTTPS 網站呼叫 HTTP 後端/mixed content、或前端仍指向 localhost）。請檢查 `WARMEMO_PAYMENT_BACKEND_URL` 是否為公開 HTTPS 網域，且後端允許跨網域請求。',
      );
    }
    throw StateError(fallback);
  }
}
