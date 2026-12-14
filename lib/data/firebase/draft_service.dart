import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/admin_models.dart';
import '../models/draft_models.dart';

class FirebaseDraftService {
  FirebaseDraftService({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  static final FirebaseDraftService instance = FirebaseDraftService();

  final FirebaseFirestore _firestore;

  CollectionReference<Map<String, dynamic>> get _users =>
      _firestore.collection('users');

  CollectionReference<Map<String, dynamic>> get _notifications =>
      _firestore.collection('notifications');

  CollectionReference<Map<String, dynamic>> get _publicMemorials =>
      _firestore.collection('public_memorials');

  DocumentReference<Map<String, dynamic>> _memorialDoc(String uid) =>
      _users.doc(uid).collection('drafts').doc('memorial');

  DocumentReference<Map<String, dynamic>> _obituaryDoc(String uid) =>
      _users.doc(uid).collection('drafts').doc('obituary');

  DocumentReference<Map<String, dynamic>> _statsDoc(String uid) =>
      _users.doc(uid).collection('meta').doc('stats');

  DocumentReference<Map<String, dynamic>> _publicMemorialDoc(String slug) =>
      _publicMemorials.doc(slug);

  Future<MemorialDraft?> loadMemorial(String uid) async {
    final snapshot = await _memorialDoc(uid).get();
    if (!snapshot.exists) return null;
    return MemorialDraft.fromMap(snapshot.data()!);
  }

  Future<void> saveMemorial(String uid, MemorialDraft draft) async {
    final ref = _memorialDoc(uid);
    await _firestore.runTransaction((tx) async {
      final existing = (await tx.get(ref)).data();
      final payload = draft.toMap();
      // Publication metadata is owned by publish/unpublish, not draft saves.
      if (existing?['isPublished'] == true) {
        payload['slug'] = existing!['slug'];
      }
      payload['isPublished'] = existing?['isPublished'] == true;
      payload['qrEnabled'] = existing?['isPublished'] == true;
      payload['publicUpdatedAt'] = existing?['publicUpdatedAt'];
      tx.set(ref, payload, SetOptions(merge: true));
    });
    await _touchUserDoc(uid);
  }

  Future<PublicMemorialProfile?> loadPublicMemorialBySlug(String slug) async {
    final snapshot = await _publicMemorialDoc(slug).get(
      const GetOptions(source: Source.server),
    );
    final data = snapshot.data();
    if (data == null || data['publicationVersion'] != 2) return null;
    return PublicMemorialProfile.fromMap({
      'slug': data['slug'],
      'ownerUid': data['ownerUid'],
      'updatedAt': data['updatedAt'],
      for (final key in publicFieldLabels.keys) key: data[key],
    });
  }

  Future<bool> isMemorialSlugAvailable(
    String slug, {
    String? excludingUid,
  }) async {
    final normalized = slug.trim().toLowerCase();
    if (!RegExp(r'^[a-z0-9-]{1,48}$').hasMatch(normalized)) return false;
    try {
      final snapshot = await _publicMemorialDoc(normalized).get();
      if (!snapshot.exists) return true;
      return excludingUid != null && snapshot.data()?['ownerUid'] == excludingUid;
    } on FirebaseException catch (error) {
      if (error.code == 'permission-denied') return false;
      rethrow;
    }
  }

  static const publicFieldLabels = <String, String>{
    'name': '姓名',
    'nickname': '暱稱',
    'motto': '座右銘',
    'bio': '生平摘要',
    'highlights': '人生亮點',
    'meaningLifeStory': '人生故事',
    'meaningPurpose': '人生意義',
    'meaningMatteredTo': '重要的人事物',
    'meaningMemoriesToKeep': '想留下的回憶',
  };

  /// The caller must explicitly choose which non-private fields to publish.
  /// Will notes and obituary drafts are never copied into a memorial.
  Future<PublicMemorialProfile> publishMemorial(
    String uid,
    MemorialDraft draft, {
    required Set<String> consentedFields,
  }) async {
    final slug = draft.slug?.trim().toLowerCase();
    if (slug == null || !RegExp(r'^[a-z0-9-]{1,48}$').hasMatch(slug)) {
      throw ArgumentError('Invalid memorial slug.');
    }
    if (consentedFields.isEmpty ||
        !publicFieldLabels.keys.toSet().containsAll(consentedFields)) {
      throw ArgumentError('Invalid publication consent.');
    }
    final privateData = draft.toMap();
    final updated = Timestamp.fromDate(draft.publicUpdatedAt ?? DateTime.now());
    final publicData = <String, dynamic>{
      'publicationVersion': 2,
      'slug': slug,
      'ownerUid': uid,
      'updatedAt': updated,
      for (final field in consentedFields)
        if (privateData[field] is String &&
            (privateData[field] as String).trim().isNotEmpty)
          field: privateData[field],
    };
    if (publicData.length == 4) throw ArgumentError('No public content selected.');
    final ref = _publicMemorialDoc(slug);
    final privateRef = _memorialDoc(uid);
    await _firestore.runTransaction((tx) async {
      final oldDraft = (await tx.get(privateRef)).data();
      final existing = (await tx.get(ref)).data();
      if (existing != null && existing['ownerUid'] != uid) {
        throw StateError('memorial-slug-conflict');
      }
      String? oldSlug;
      if (oldDraft != null && oldDraft['isPublished'] == true) {
        oldSlug = oldDraft['slug'] as String?;
      }
      DocumentReference<Map<String, dynamic>>? oldRef;
      if (oldSlug != null && oldSlug.isNotEmpty && oldSlug != slug) {
        final candidate = _publicMemorialDoc(oldSlug);
        final oldPublic = (await tx.get(candidate)).data();
        if (oldPublic?['ownerUid'] == uid) oldRef = candidate;
      }
      // Replace, never merge: removing consent removes the old public field.
      tx.set(ref, publicData);
      tx.set(privateRef, {
        ...privateData,
        'slug': slug,
        'isPublished': true,
        'qrEnabled': true,
        'publicUpdatedAt': updated,
      }, SetOptions(merge: true));
      if (oldRef != null) tx.delete(oldRef);
    });
    return PublicMemorialProfile.fromMap(publicData);
  }

  Future<void> unpublishMemorial(String uid, String slug) async {
    final normalized = slug.trim().toLowerCase();
    if (normalized.isEmpty) return;
    final ref = _publicMemorialDoc(normalized);
    final privateRef = _memorialDoc(uid);
    await _firestore.runTransaction((tx) async {
      final existing = (await tx.get(ref)).data();
      final draft = (await tx.get(privateRef)).data();
      if (existing != null && existing['ownerUid'] != uid) return;
      if (existing != null) tx.delete(ref);
      if (draft != null && draft['slug'] == normalized) {
        tx.update(privateRef, {
          'isPublished': false,
          'qrEnabled': false,
          'publicUpdatedAt': FieldValue.serverTimestamp(),
        });
      }
    });
  }

  Future<ObituaryDraft?> loadObituary(String uid) async {
    final snapshot = await _obituaryDoc(uid).get();
    if (!snapshot.exists) return null;
    return ObituaryDraft.fromMap(snapshot.data()!);
  }

  Future<void> saveObituary(String uid, ObituaryDraft draft) {
    return _obituaryDoc(uid)
        .set(draft.toMap(), SetOptions(merge: true))
        .then((_) => _touchUserDoc(uid));
  }

  Future<DraftStats> loadStats(String uid) async {
    final snapshot = await _statsDoc(uid).get();
    if (!snapshot.exists) return DraftStats(readCount: 0, clickCount: 0);
    return DraftStats.fromMap(snapshot.data()!);
  }

  Future<void> incrementStats(
    String uid, {
    int readDelta = 0,
    int clickDelta = 0,
  }) {
    final data = <String, Object>{};
    if (readDelta != 0) data['readCount'] = FieldValue.increment(readDelta);
    if (clickDelta != 0) data['clickCount'] = FieldValue.increment(clickDelta);
    if (data.isEmpty) return Future.value();
    return _statsDoc(uid).set(data, SetOptions(merge: true));
  }

  Stream<List<Map<String, dynamic>>> adminOverview() {
    return _users.snapshots().map(
      (snapshot) => snapshot.docs
          .map(
            (doc) => {
              'uid': doc.id,
              'updatedAt': doc.data()['updatedAt'] as Timestamp?,
              'drafts': doc.data()['drafts'],
            },
          )
          .toList(),
    );
  }

  Future<List<NotificationEvent>> fetchNotificationHistory({
    int limit = 500,
  }) async {
    final snapshot = await _notifications
        .orderBy('occurredAt', descending: true)
        .limit(limit)
        .get();
    return snapshot.docs
        .map((doc) => NotificationEvent.fromMap(doc.data(), id: doc.id))
        .toList();
  }

  Stream<DraftMetrics> adminMetricsStream() {
    return _firestore.collectionGroup('meta').snapshots().map((snapshot) {
      final userIds = <String>{};
      var totalReads = 0;
      var totalClicks = 0;

      for (final doc in snapshot.docs) {
        if (doc.id != 'stats') continue;
        final data = doc.data();
        userIds.add(doc.reference.parent.parent?.id ?? 'unknown');
        totalReads += data['readCount'] as int? ?? 0;
        totalClicks += data['clickCount'] as int? ?? 0;
      }

      return DraftMetrics(
        totalUsers: userIds.length,
        totalReads: totalReads,
        totalClicks: totalClicks,
      );
    });
  }

  Stream<List<NotificationEvent>> notificationTimeline({int limit = 20}) {
    return _notifications
        .orderBy('occurredAt', descending: true)
        .limit(limit)
        .snapshots()
        .map(
          (snapshot) => snapshot.docs
              .map((doc) => NotificationEvent.fromMap(doc.data(), id: doc.id))
              .toList(),
        );
  }

  Future<void> logNotificationEvent(NotificationEvent event) {
    return _notifications.add(event.toMap());
  }

  Future<void> _touchUserDoc(String uid) {
    return _users.doc(uid).set({
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<List<UserComplianceSnapshot>> fetchUserSummaries({
    int limit = 120,
  }) async {
    final snapshot = await _users.limit(limit).get();
    final summaries = await Future.wait(
      snapshot.docs.map((doc) async {
        final drafts = doc.reference.collection('drafts');
        final memorialSnapshot = await drafts.doc('memorial').get();
        final obituarySnapshot = await drafts.doc('obituary').get();
        final statsSnapshot = await doc.reference
            .collection('meta')
            .doc('stats')
            .get();

        final memorial = memorialSnapshot.exists
            ? MemorialDraft.fromMap(memorialSnapshot.data()!)
            : null;
        final obituary = obituarySnapshot.exists
            ? ObituaryDraft.fromMap(obituarySnapshot.data()!)
            : null;
        final stats = statsSnapshot.exists
            ? DraftStats.fromMap(statsSnapshot.data()!)
            : DraftStats(readCount: 0, clickCount: 0);

        return UserComplianceSnapshot(
          userId: doc.id,
          memorialDraft: memorial,
          obituaryDraft: obituary,
          stats: stats,
          lastReminderAt: _parseTimestamp(
            statsSnapshot.data()?['lastReminderAt'],
          ),
        );
      }),
    );
    return summaries;
  }

  DateTime? _parseTimestamp(Object? raw) {
    if (raw is Timestamp) return raw.toDate();
    if (raw is String) return DateTime.tryParse(raw);
    return null;
  }
}
