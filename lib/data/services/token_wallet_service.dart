import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/order_contract.dart';

typedef TransactionRunner =
    Future<T> Function<T>(TransactionHandler<T> transactionHandler);

enum AdvancedServiceType {
  memorialPreview,
  memorialExportPdf,
  memorialExportImage,
  obituaryGenerate,
  obituaryRewrite,
  obituaryExportPdf,
  obituaryExportImage,
}

class AdvancedServiceDefinition {
  const AdvancedServiceDefinition({
    required this.type,
    required this.title,
    required this.cost,
  });

  final AdvancedServiceType type;
  final String title;
  final int cost;
}

class TokenConsumeResult {
  const TokenConsumeResult({
    required this.ok,
    required this.balanceAfter,
    this.message,
    this.errorCode,
  });

  final bool ok;
  final int balanceAfter;
  final String? message;
  final String? errorCode;
}

class TokenWalletService {
  TokenWalletService({
    FirebaseFirestore? firestore,
    TransactionRunner? transactionRunner,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _transactionRunner =
           transactionRunner ??
           (firestore ?? FirebaseFirestore.instance).runTransaction;

  static final TokenWalletService instance = TokenWalletService();

  static const int starterTokens = 5;

  static const Map<AdvancedServiceType, AdvancedServiceDefinition> definitions =
      {
        AdvancedServiceType.memorialPreview: AdvancedServiceDefinition(
          type: AdvancedServiceType.memorialPreview,
          title: '紀念頁預覽生成',
          cost: 1,
        ),
        AdvancedServiceType.memorialExportPdf: AdvancedServiceDefinition(
          type: AdvancedServiceType.memorialExportPdf,
          title: '紀念頁匯出 PDF',
          cost: 1,
        ),
        AdvancedServiceType.memorialExportImage: AdvancedServiceDefinition(
          type: AdvancedServiceType.memorialExportImage,
          title: '紀念頁匯出圖片',
          cost: 1,
        ),
        AdvancedServiceType.obituaryGenerate: AdvancedServiceDefinition(
          type: AdvancedServiceType.obituaryGenerate,
          title: '訃聞文案生成',
          cost: 1,
        ),
        AdvancedServiceType.obituaryRewrite: AdvancedServiceDefinition(
          type: AdvancedServiceType.obituaryRewrite,
          title: '訃聞文案重寫',
          cost: 1,
        ),
        AdvancedServiceType.obituaryExportPdf: AdvancedServiceDefinition(
          type: AdvancedServiceType.obituaryExportPdf,
          title: '訃聞匯出 PDF',
          cost: 1,
        ),
        AdvancedServiceType.obituaryExportImage: AdvancedServiceDefinition(
          type: AdvancedServiceType.obituaryExportImage,
          title: '訃聞匯出圖片',
          cost: 1,
        ),
      };

  final FirebaseFirestore _firestore;
  final TransactionRunner _transactionRunner;

  DocumentReference<Map<String, dynamic>> _userDoc(String uid) =>
      _firestore.collection('users').doc(uid);

  CollectionReference<Map<String, dynamic>> _tokenLogs(String uid) =>
      _userDoc(uid).collection('tokenLogs');

  Stream<int> balanceStream(String uid) {
    return _userDoc(uid).snapshots().map((snapshot) {
      final data = snapshot.data();
      return (data?['tokenBalance'] as num?)?.toInt() ?? 0;
    });
  }

  Future<int> getBalance(String uid) async {
    final snapshot = await _userDoc(uid).get();
    return (snapshot.data()?['tokenBalance'] as num?)?.toInt() ?? 0;
  }

  String newOperationId(String uid) => _tokenLogs(uid).doc().id;

  Future<TokenConsumeResult> consume({
    required String uid,
    required AdvancedServiceType type,
    String? note,
    String? operationId,
  }) async {
    final definition = definitions[type]!;
    final userRef = _userDoc(uid);
    final id = operationId ?? newOperationId(uid);
    if (!validOperationId(id)) {
      return const TokenConsumeResult(
        ok: false, balanceAfter: 0, errorCode: 'invalid-operation-id',
      );
    }
    final logRef = _tokenLogs(uid).doc(id);

    Future<TokenConsumeResult> debit() => _transactionRunner((tx) async {
      final snap = await tx.get(userRef);
      final existing = (await tx.get(logRef)).data();
      final raw = snap.data()?['tokenBalance'];
      final balance = raw is int && raw >= 0 ? raw : 0;
      if (existing != null) {
        if (existing['type'] != 'consume' ||
            existing['service'] != type.name ||
            existing['cost'] != definition.cost ||
            existing['balanceAfter'] is! int ||
            existing['operationId'] != id) {
          return TokenConsumeResult(
            ok: false, balanceAfter: balance, errorCode: 'operation-conflict',
          );
        }
        return TokenConsumeResult(ok: true, balanceAfter: balance);
      }
      if (balance < definition.cost) {
        return TokenConsumeResult(
          ok: false,
          balanceAfter: balance,
          message: '點數不足，請先加值。',
          errorCode: 'insufficient-balance',
        );
      }
      final after = balance - definition.cost;
      tx.set(userRef, {
        'tokenBalance': after,
        'tokenOperationId': id,
        'tokenUpdatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      tx.set(logRef, {
        'operationId': id,
        'type': 'consume',
        'service': definition.type.name,
        'title': definition.title,
        'cost': definition.cost,
        'balanceBefore': balance,
        'balanceAfter': after,
        'note': note,
        'createdAt': FieldValue.serverTimestamp(),
      });
      return TokenConsumeResult(ok: true, balanceAfter: after);
    });

    try {
      try {
        return await debit();
      } on FirebaseException catch (error) {
        // Rules may reject a stale debit before the SDK can retry contention.
        // Retry once with fresh reads and the SAME immutable ledger ID.
        // Genuine authorization failures are still enforced by Firestore.
        if (error.code != 'permission-denied') rethrow;
        return await debit();
      }
    } on FirebaseException catch (e) {
      return TokenConsumeResult(
        ok: false,
        balanceAfter: 0,
        errorCode: e.code,
        message: _firebaseConsumeErrorMessage(e.code),
      );
    } catch (_) {
      return const TokenConsumeResult(
        ok: false,
        balanceAfter: 0,
        errorCode: 'unknown',
        message: '點數扣除失敗，請稍後再試。',
      );
    }
  }

  String _firebaseConsumeErrorMessage(String code) {
    switch (code) {
      case 'permission-denied':
        return '權限不足，請重新登入後再試；若持續失敗請聯絡管理員。';
      case 'unavailable':
        return '目前服務暫時不可用，請稍後再試。';
      case 'deadline-exceeded':
        return '連線逾時，請檢查網路後再試。';
      default:
        return '點數扣除失敗，請稍後再試。';
    }
  }
}

/// Holds a failed/unknown debit attempt until the next retry in this widget.
/// A successful debit releases the ID for a deliberately new invocation.
class TokenDebitSession {
  TokenDebitSession({TokenWalletService? service}) : _service = service;

  final TokenWalletService? _service;
  final _pending = <(String, AdvancedServiceType), String>{};
  final _busy = <(String, AdvancedServiceType)>{};

  Future<TokenConsumeResult?> consume(
    String uid,
    AdvancedServiceType type,
  ) async {
    final key = (uid, type);
    if (!_busy.add(key)) return null;
    try {
      final service = _service ?? TokenWalletService.instance;
      final id = _pending.putIfAbsent(key, () => service.newOperationId(uid));
      final result = await service.consume(uid: uid, type: type, operationId: id);
      if (result.ok || result.errorCode == 'insufficient-balance' ||
          result.errorCode == 'operation-conflict') {
        _pending.remove(key);
      }
      return result;
    } finally {
      _busy.remove(key);
    }
  }
}
