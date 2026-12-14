import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/data/debouncer.dart';
import '../../core/utils/app_error_info.dart';
import '../../core/widgets/app_feedback.dart';
import '../../core/widgets/common_widgets.dart';
import '../../data/firebase/auth_service.dart';
import '../../data/models/purchase.dart';
import '../../data/models/vendor.dart';
import '../../data/repositories/order_repository.dart';
import '../../data/repositories/vendor_repository.dart';
import '../../data/services/payment_service.dart';
import '../../data/services/purchase_service.dart';
import '../../domain/order_workflow.dart';
import '../../data/services/user_role_service.dart';
import 'controllers/admin_vendor_controller.dart';
import 'models/weekly_funnel.dart';
import 'order_detail_page.dart';

class AdminDashboard extends StatefulWidget {
  const AdminDashboard({super.key});

  @override
  State<AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<AdminDashboard> {
  // Firestore rules currently check admin by doing cross-document exists+get on
  // `/users/{uid}`. In collectionGroup queries, that cost is paid per document,
  // so large page sizes can hit Firestore's cross-document access limits and
  // cause permission-denied even for real admins.
  static const int _pageSize = 4;

  final ScrollController _scrollController = ScrollController();
  String? _statusFilter;
  String? _planFilter;
  String? _paymentQuickFilter;
  String? _verifierQuickFilter;
  String? _slaQuickFilter;
  String _keyword = '';
  DateTime? _fromDate;
  DateTime? _toDate;
  String? _cursor;
  bool _legacyScan = false;
  bool _batchUpdating = false;
  bool _loadingPage = false;
  bool _initializedForAdmin = false;
  bool _adminDocEnsured = false;
  bool _adminDocChecked = false;
  bool? _adminDocExists;
  String? _lastErrorCode;
  String? _lastErrorDetail;
  final List<Purchase> _allOrders = [];
  final Set<String> _selectedOrderIds = <String>{};
  final _vendorNameController = TextEditingController();
  final _vendorContactController = TextEditingController();
  final _vendorPhoneController = TextEditingController();
  final _vendorRegionController = TextEditingController();
  final _keywordDebouncer = Debouncer(delay: const Duration(milliseconds: 350));
  late final AdminVendorController _vendorController;
  bool _savingVendor = false;
  int _ordersVersion = 0;
  String? _filterMemoKey;
  List<Purchase> _filterMemoResult = const <Purchase>[];
  String? _metricsMemoKey;
  _MetricsSnapshot? _metricsMemo;
  String? _weeklyFunnelMemoKey;
  WeeklyFunnelSnapshot? _weeklyFunnelMemo;
  String? _overviewMemoKey;
  _OverviewSnapshot? _overviewMemo;

  @override
  void initState() {
    super.initState();
    _vendorController = AdminVendorController();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _vendorNameController.dispose();
    _vendorContactController.dispose();
    _vendorPhoneController.dispose();
    _vendorRegionController.dispose();
    _keywordDebouncer.dispose();
    _vendorController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final uid = AuthService.instance.currentUser?.uid;
    if (uid == null) return const Center(child: CircularProgressIndicator());
    return StreamBuilder<String>(
      stream: UserRoleService.instance.roleStream(uid),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.data != 'admin') {
          return Center(
            child: Text(
              '此頁面僅限管理者閱覽，如欲申請請聯絡 WarmMemo 團隊。',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          );
        }

        if (!_adminDocEnsured) {
          _adminDocEnsured = true;
          WidgetsBinding.instance.addPostFrameCallback((_) async {
            if (!mounted) return;
            final messenger = ScaffoldMessenger.of(context);
            final colorScheme = Theme.of(context).colorScheme;
            try {
              await UserRoleService.instance.ensureAdminDoc(uid);
              final exists = await UserRoleService.instance.adminDocExists(uid);
              if (!mounted) return;
              setState(() {
                _adminDocExists = exists;
                _adminDocChecked = true;
                _lastErrorCode = null;
                _lastErrorDetail = null;
              });
            } catch (error) {
              if (!mounted) return;
              setState(() {
                _adminDocChecked = true;
                _adminDocExists = false;
              });
              _captureError(error);
              AppFeedback.showWithMessenger(
                messenger,
                colorScheme: colorScheme,
                message: '建立管理員識別失敗：$error',
                tone: FeedbackTone.error,
              );
            }
            if (!mounted || _initializedForAdmin) return;
            if (_adminDocExists == false) return;
            _initializedForAdmin = true;
            _loadFirstPage();
          });
        }

        return _buildAdminBody(context, uid);
      },
    );
  }

  Widget _buildAdminBody(BuildContext context, String uid) {
    final theme = Theme.of(context);
    return WarmBackdrop(
      child: SingleChildScrollView(
        controller: _scrollController,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const PageHero(
              eyebrow: 'Admin',
              icon: Icons.admin_panel_settings_outlined,
              title: '營運管理台',
              subtitle: '集中查看訂單進度、處理個案，並留下可追溯的核對紀錄。',
              badges: ['訂單檢視', '人工核對', '狀態追蹤'],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    final colorScheme = Theme.of(context).colorScheme;
                    await Clipboard.setData(ClipboardData(text: uid));
                    if (!mounted) return;
                    AppFeedback.showWithMessenger(
                      messenger,
                      colorScheme: colorScheme,
                      message: '已複製 UID：$uid',
                      tone: FeedbackTone.info,
                    );
                  },
                  icon: const Icon(Icons.copy_all_outlined),
                  label: const Text('複製 UID'),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    final colorScheme = Theme.of(context).colorScheme;
                    try {
                      await PurchaseService.instance.verifyAdminOrderQuery();
                      if (!mounted) return;
                      setState(() {
                        _lastErrorCode = null;
                        _lastErrorDetail = null;
                      });
                      AppFeedback.showWithMessenger(
                        messenger,
                        colorScheme: colorScheme,
                        message: '診斷成功：collectionGroup orders 可查詢',
                        tone: FeedbackTone.success,
                      );
                    } catch (error) {
                      if (!mounted) return;
                      _captureError(error);
                      AppFeedback.showWithMessenger(
                        messenger,
                        colorScheme: colorScheme,
                        message:
                            '診斷失敗：${appErrorInfo(error, fallback: '讀取失敗').code}\n'
                            'Query: collectionGroup(orders).orderBy(documentId).limit(1)\n'
                            'Expected rule: /{path=**}/orders/{orderId}',
                        tone: FeedbackTone.error,
                      );
                    }
                  },
                  icon: const Icon(Icons.medical_information_outlined),
                  label: const Text('診斷'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            if (_adminDocChecked && _adminDocExists == false)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '偵測不到 admins/$uid。請確認 Firestore 已建立管理員文件。',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onErrorContainer,
                  ),
                ),
              ),
            if (_adminDocChecked && _adminDocExists == false)
              const SizedBox(height: 12),
            if (_lastErrorCode != null || _lastErrorDetail != null) ...[
              _buildErrorPanel(theme),
              const SizedBox(height: 12),
            ],
            Text('查看客戶提交的方案訂單，依序完成核對、指派與交付安排。'),
            const SizedBox(height: 16),
            _buildWorkflowLegend(),
            const SizedBox(height: 16),
            const Text('指標及篩選僅依目前已載入的訂單計算。'),
            _buildMetricsPanel(),
            const SizedBox(height: 16),
            _buildWeeklyFunnelPanel(),
            const SizedBox(height: 16),
            _buildVendorManagement(),
            const SizedBox(height: 16),
            if (_loadingPage && _allOrders.isEmpty) ...[
              const SkeletonOrderList(count: 4),
              const SizedBox(height: 12),
            ],
            SwitchListTile(
              title: const Text('舊資料掃描模式'),
              subtitle: const Text('依文件路徑分頁，包含沒有建立時間的舊訂單。'),
              value: _legacyScan,
              onChanged: _loadingPage ? null : (value) {
                setState(() => _legacyScan = value);
                _loadFirstPage();
              },
            ),
            _buildOrdersOverview(),
            const SizedBox(height: 16),
            _buildOrdersWorkQueue(),
            const SizedBox(height: 12),
            if (_loadingPage)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(8.0),
                  child: CircularProgressIndicator(),
                ),
              ),
            if (!_loadingPage && _cursor != null)
              Align(
                alignment: Alignment.center,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.expand_more),
                  label: const Text('載入更多'),
                  onPressed: _loadMore,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildOrdersOverview() {
    final overview = _getOverviewSnapshot();
    final filtered = _getFilteredOrders();
    return SectionCard(
      title: '方案訂單管理（檢視）',
      icon: Icons.assignment_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            decoration: const InputDecoration(
              labelText: '搜尋（方案 / userId / 公司 / 聯絡）',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (value) {
              _keywordDebouncer.run(() {
                if (!mounted) return;
                setState(() => _keyword = value.trim().toLowerCase());
              });
            },
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.date_range_outlined),
                label: Text(
                  _fromDate == null
                      ? '起始日期'
                      : '起：${_fromDate!.toLocal().toString().split(' ').first}',
                ),
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: context,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2100),
                    initialDate: _fromDate ?? DateTime.now(),
                  );
                  if (picked != null) setState(() => _fromDate = picked);
                },
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.event_outlined),
                label: Text(
                  _toDate == null
                      ? '結束日期'
                      : '迄：${_toDate!.toLocal().toString().split(' ').first}',
                ),
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: context,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2100),
                    initialDate: _toDate ?? DateTime.now(),
                  );
                  if (picked != null) setState(() => _toDate = picked);
                },
              ),
              TextButton(
                onPressed: () => setState(() {
                  _fromDate = null;
                  _toDate = null;
                }),
                child: const Text('清除日期'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              ChoiceChip(
                label: const Text('全部狀態'),
                selected: _statusFilter == null,
                onSelected: (_) => setState(() => _statusFilter = null),
              ),
              ...overview.statuses.map(
                (s) => ChoiceChip(
                  label: Text(s),
                  selected: _statusFilter == s,
                  onSelected: (_) => setState(() => _statusFilter = s),
                ),
              ),
              ChoiceChip(
                label: const Text('全部方案'),
                selected: _planFilter == null,
                onSelected: (_) => setState(() => _planFilter = null),
              ),
              ...overview.planNames.map(
                (p) => ChoiceChip(
                  label: Text(p),
                  selected: _planFilter == p,
                  onSelected: (_) => setState(() => _planFilter = p),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              ChoiceChip(
                label: const Text('全部付款'),
                selected: _paymentQuickFilter == null,
                onSelected: (_) => setState(() => _paymentQuickFilter = null),
              ),
              ChoiceChip(
                label: const Text('paid'),
                selected: _paymentQuickFilter == 'paid',
                onSelected: (_) => setState(() => _paymentQuickFilter = 'paid'),
              ),
              ChoiceChip(
                label: const Text('checkout_created'),
                selected: _paymentQuickFilter == 'checkout_created',
                onSelected: (_) =>
                    setState(() => _paymentQuickFilter = 'checkout_created'),
              ),
              ChoiceChip(
                label: const Text('expired'),
                selected: _paymentQuickFilter == 'expired',
                onSelected: (_) =>
                    setState(() => _paymentQuickFilter = 'expired'),
              ),
              ChoiceChip(
                label: const Text('failed'),
                selected: _paymentQuickFilter == 'failed',
                onSelected: (_) =>
                    setState(() => _paymentQuickFilter = 'failed'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              ChoiceChip(
                label: const Text('SLA 全部'),
                selected: _slaQuickFilter == null,
                onSelected: (_) => setState(() => _slaQuickFilter = null),
              ),
              ChoiceChip(
                label: const Text('付款逾時 >24h'),
                selected: _slaQuickFilter == 'payment_overdue',
                onSelected: (_) =>
                    setState(() => _slaQuickFilter = 'payment_overdue'),
              ),
              ChoiceChip(
                label: const Text('處理逾時 >72h'),
                selected: _slaQuickFilter == 'case_overdue',
                onSelected: (_) =>
                    setState(() => _slaQuickFilter = 'case_overdue'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SelectableText(
            '統計：已付款 ${overview.paidCount} 筆 / 共 ${overview.totalCount} 筆',
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              ChoiceChip(
                label: const Text('全部核對人'),
                selected: _verifierQuickFilter == null,
                onSelected: (_) => setState(() => _verifierQuickFilter = null),
              ),
              ...overview.verifiers.map(
                (v) => ChoiceChip(
                  label: Text(v),
                  selected: _verifierQuickFilter == v,
                  onSelected: (_) => setState(() => _verifierQuickFilter = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (filtered.isEmpty)
            const EmptyStateCard(
              title: '沒有符合條件的訂單',
              description: '你可以調整狀態、方案、付款與核對人篩選條件。',
              icon: Icons.filter_alt_off_outlined,
            )
          else
            ...List.generate(filtered.length, (index) {
              final o = filtered[index];
              final resendUri = PaymentService.instance.hostedCheckoutResendUri(
                o,
              );
              return StaggeredReveal(
                index: index,
                child: Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText(
                          o.planName,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 6),
                        SelectableText('狀態：${o.status}'),
                        SelectableText('付款：${o.paymentStatus ?? '-'}'),
                        SelectableText('金額：${o.priceLabel}'),
                        SelectableText('SLA：${_slaSummary(o)}'),
                        SelectableText('時間線：${_timelineSummary(o)}'),
                        SelectableText('成交階段：${_conversionStep(o)}'),
                        SelectableText('交付里程碑：${_latestMilestoneSummary(o)}'),
                        SelectableText(
                          '建立時間：${o.createdAt.toLocal().toString().split('.').first}',
                        ),
                        SelectableText('最近核對：${_latestVerificationSummary(o)}'),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton(
                              onPressed: () => _copyVerificationSummary(o),
                              child: const Text('複製核對摘要'),
                            ),
                            if (resendUri != null)
                              OutlinedButton(
                                onPressed: () => _resendCheckoutLink(resendUri),
                                child: const Text('重送付款連結'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildOrdersWorkQueue() {
    final filtered = _getFilteredOrders();
    if (filtered.isEmpty) {
      return const SectionCard(
        title: '個別訂單處理',
        icon: Icons.task_outlined,
        child: EmptyStateCard(
          title: '目前沒有待處理訂單',
          description: '等待用戶送單後，這裡會顯示可處理項目。',
          icon: Icons.task_alt_outlined,
        ),
      );
    }
    final cards = List.generate(filtered.length, (index) {
      final o = filtered[index];
      final resendUri = PaymentService.instance.hostedCheckoutResendUri(o);
      final selected = o.docPath != null && _selectedOrderIds.contains(o.docPath!);
      return StaggeredReveal(
        index: index,
        child: Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Checkbox(
                      value: selected,
                      onChanged: o.docPath == null
                          ? null
                          : (value) {
                              setState(() {
                                if (value == true) {
                                  _selectedOrderIds.add(o.docPath!);
                                } else {
                                  _selectedOrderIds.remove(o.docPath!);
                                }
                              });
                            },
                    ),
                    const Text('批次勾選'),
                  ],
                ),
                SelectableText(
                  o.planName,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                SelectableText('狀態：${o.status}'),
                SelectableText('付款：${o.paymentStatus ?? '-'}'),
                SelectableText('用戶：${o.userId ?? '-'}'),
                SelectableText('SLA：${_slaSummary(o)}'),
                SelectableText('時間線：${_timelineSummary(o)}'),
                SelectableText('成交階段：${_conversionStep(o)}'),
                SelectableText('交付里程碑：${_latestMilestoneSummary(o)}'),
                SelectableText('最近核對：${_latestVerificationSummary(o)}'),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (resendUri != null)
                      OutlinedButton(
                        onPressed: () => _resendCheckoutLink(resendUri),
                        child: const Text('重送付款連結'),
                      ),
                    OutlinedButton(
                      onPressed: () => _copyVerificationSummary(o),
                      child: const Text('複製核對摘要'),
                    ),
                    FilledButton(
                      onPressed: () async {
                        final updated = await Navigator.of(context)
                            .push<Purchase>(
                              MaterialPageRoute(
                                builder: (_) => OrderDetailPage(purchase: o),
                              ),
                            );
                        if (updated != null && updated.userId != null) {
                          try {
                            final committed = await OrderRepository.instance
                                .updateOrderOptimistic(
                                  uid: updated.userId!,
                                  previous: o,
                                  next: updated,
                                );
                            if (!mounted) return;
                            setState(() {
                              final idx = _allOrders.indexWhere(
                                (p) => p.docPath == committed.docPath,
                              );
                              if (idx != -1) {
                                _allOrders[idx] = committed;
                                _markOrdersChanged();
                              }
                            });
                          } catch (error) {
                            if (!mounted) return;
                            final info = appErrorInfo(
                              error,
                              fallback: '更新失敗，請重新整理訂單後再試。',
                            );
                            AppFeedback.show(
                              context,
                              message: info.message,
                              tone: FeedbackTone.error,
                            );
                          }
                        }
                      },
                      child: const Text('編輯訂單'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    });

    return SectionCard(
      title: '個別訂單處理',
      icon: Icons.task_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.select_all_outlined),
                  label: const Text('全選當前列表'),
                  onPressed: () {
                    setState(() {
                      _selectedOrderIds
                        ..clear()
                        ..addAll(filtered.map((e) => e.docPath).whereType<String>());
                    });
                  },
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.deselect_outlined),
                  label: const Text('清空勾選'),
                  onPressed: () => setState(_selectedOrderIds.clear),
                ),
                FilledButton(
                  onPressed: _batchUpdating
                      ? null
                      : () => _batchApply(caseStatus: 'received'),
                  child: const Text('批次標記 received'),
                ),
                FilledButton(
                  onPressed: _batchUpdating
                      ? null
                      : () => _batchApply(caseStatus: 'complete'),
                  child: const Text('批次標記 complete'),
                ),
                FilledButton(
                  onPressed: _batchUpdating
                      ? null
                      : () => _batchApply(paymentStatus: 'paid'),
                  child: const Text('批次標記 paid'),
                ),
              ],
            ),
          ),
          ...cards,
        ],
      ),
    );
  }

  List<Purchase> _applyFilters(List<Purchase> source) {
    return source.where((o) {
      final sOk = _statusFilter == null || o.status == _statusFilter;
      final pOk = _planFilter == null || o.planName == _planFilter;
      final payOk =
          _paymentQuickFilter == null || o.paymentStatus == _paymentQuickFilter;
      final slaOk =
          _slaQuickFilter == null ||
          (_slaQuickFilter == 'payment_overdue' && _isPaymentOverdue(o)) ||
          (_slaQuickFilter == 'case_overdue' && _isCaseOverdue(o));
      final verifier = _latestVerifier(o);
      final vOk =
          _verifierQuickFilter == null || verifier == _verifierQuickFilter;
      final keywordTarget = [
        o.planName,
        o.userId ?? '',
        o.companyName ?? '',
        o.contactNumber ?? '',
      ].join(' ').toLowerCase();
      final kOk = _keyword.isEmpty || keywordTarget.contains(_keyword);
      final fromOk =
          _fromDate == null ||
          !o.createdAt.isBefore(
            DateTime(_fromDate!.year, _fromDate!.month, _fromDate!.day),
          );
      final toOk =
          _toDate == null ||
          !o.createdAt.isAfter(
            DateTime(_toDate!.year, _toDate!.month, _toDate!.day, 23, 59, 59),
          );
      return sOk && pOk && payOk && slaOk && vOk && kOk && fromOk && toOk;
    }).toList();
  }

  Widget _buildVendorManagement() {
    return SectionCard(
      title: '供應商主檔管理',
      icon: Icons.storefront_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '先維護可指派供應商，訂單處理時可一鍵套用，縮短成交到製作的轉換時間。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _vendorNameController,
            decoration: const InputDecoration(labelText: '供應商名稱'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _vendorContactController,
            decoration: const InputDecoration(labelText: '聯絡人'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _vendorPhoneController,
            decoration: const InputDecoration(labelText: '聯絡電話'),
            keyboardType: TextInputType.phone,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _vendorRegionController,
            decoration: const InputDecoration(labelText: '服務區域'),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _savingVendor ? null : _createVendor,
            icon: const Icon(Icons.add_business_outlined),
            label: Text(_savingVendor ? '儲存中...' : '新增供應商'),
          ),
          const SizedBox(height: 12),
          StreamBuilder<List<Vendor>>(
            stream: VendorRepository.instance.watchVendors(),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Padding(
                  padding: EdgeInsets.all(8),
                  child: CircularProgressIndicator(),
                );
              }
              if (snapshot.hasError) {
                return SelectableText('供應商讀取失敗：${snapshot.error}');
              }
              final vendors = snapshot.data ?? const <Vendor>[];
              if (vendors.isEmpty) {
                return const Text('目前尚無供應商資料。');
              }
              return Column(
                children: vendors.map((vendor) {
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: Icon(
                        vendor.isActive
                            ? Icons.check_circle_outline
                            : Icons.pause_circle_outline,
                      ),
                      title: Text(vendor.name),
                      subtitle: Text(
                        '聯絡人：${vendor.contactName ?? '-'}｜電話：${vendor.contactPhone ?? '-'}｜區域：${vendor.serviceRegion ?? '-'}',
                      ),
                      trailing: Switch(
                        value: vendor.isActive,
                        onChanged: vendor.id == null
                            ? null
                            : (value) async {
                                try {
                                  await _vendorController.toggleVendorActive(
                                    vendor: vendor,
                                    nextActive: value,
                                  );
                                } catch (error) {
                                  if (!context.mounted) return;
                                  AppFeedback.show(
                                    context,
                                    message: '更新供應商狀態失敗：$error',
                                    tone: FeedbackTone.error,
                                  );
                                }
                              },
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildMetricsPanel() {
    final metrics = _getMetricsSnapshot();
    final paymentOverdue = _allOrders.where(_isPaymentOverdue).length;
    final caseOverdue = _allOrders.where(_isCaseOverdue).length;

    return SectionCard(
      title: '營運指標',
      icon: Icons.insights_outlined,
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          _metricChip('總訂單', '${metrics.total}'),
          _metricChip('待受理', '${metrics.pending}'),
          _metricChip('處理中', '${metrics.received}'),
          _metricChip('已完成', '${metrics.complete}'),
          _metricChip('已付款', '${metrics.paid}'),
          _metricChip('付款逾時 (>24h)', '$paymentOverdue'),
          _metricChip('處理逾時 (>72h)', '$caseOverdue'),
          _metricChip('付款率', '${metrics.paidRate}%'),
          _metricChip('平均結案時間', '${metrics.avgHours.toStringAsFixed(1)}h'),
          _metricChip(
            '提案率',
            '${metrics.proposalRate}% (${metrics.proposalSubmitted}/${metrics.total})',
          ),
          _metricChip(
            '審核通過率',
            '${metrics.approvalRate}% (${metrics.approved}/${metrics.proposalSubmitted})',
          ),
          _metricChip(
            '指派完成率',
            '${metrics.assignmentRate}% (${metrics.assigned}/${metrics.approved})',
          ),
          _metricChip(
            '交付完成率',
            '${metrics.deliveryRate}% (${metrics.delivered}/${metrics.assigned})',
          ),
        ],
      ),
    );
  }

  Widget _buildWorkflowLegend() {
    final caseGraph = OrderWorkflow.caseTransitionGraph;
    final paymentGraph = OrderWorkflow.paymentTransitionGraph;

    String formatTransition(MapEntry<String, Set<String>> entry) {
      final to = entry.value.toList()..sort();
      return '${entry.key} -> ${to.join(' / ')}';
    }

    return SectionCard(
      title: '流程規則（狀態機）',
      icon: Icons.rule_folder_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '案件狀態允許流轉',
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          ...caseGraph.entries.map(
            (entry) => SelectableText('• ${formatTransition(entry)}'),
          ),
          const SizedBox(height: 10),
          Text(
            '付款狀態允許流轉',
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          ...paymentGraph.entries.map(
            (entry) => SelectableText('• ${formatTransition(entry)}'),
          ),
          const SizedBox(height: 10),
          const SelectableText(
            '完成條件：status=complete 前，需 paymentStatus=paid 且「已交付」里程碑為 done。',
          ),
        ],
      ),
    );
  }

  Widget _buildWeeklyFunnelPanel() {
    final weekly = _getWeeklyFunnelSnapshot();
    return SectionCard(
      title: 'Funnel 每週趨勢（近 8 週）',
      icon: Icons.show_chart_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: const [
              _LegendChip(label: '提案', color: Color(0xFF7C5C4B)),
              _LegendChip(label: '審核通過', color: Color(0xFF4E8A69)),
              _LegendChip(label: '指派完成', color: Color(0xFF4C6FAF)),
              _LegendChip(label: '交付完成', color: Color(0xFF9C6B2F)),
            ],
          ),
          const SizedBox(height: 10),
          if (weekly.buckets.isEmpty)
            const Text('目前尚無足夠資料生成每週趨勢。')
          else
            Column(
              children: weekly.buckets.map((bucket) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _weeklyRow(bucket, weekly.maxCount),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  Widget _weeklyRow(WeeklyFunnelBucket bucket, int maxCount) {
    final baseline = maxCount <= 0 ? 1.0 : maxCount.toDouble();
    return Row(
      children: [
        SizedBox(width: 72, child: Text(bucket.label)),
        Expanded(
          child: Row(
            children: [
              _barSegment(bucket.proposal, baseline, const Color(0xFF7C5C4B)),
              const SizedBox(width: 6),
              _barSegment(bucket.approved, baseline, const Color(0xFF4E8A69)),
              const SizedBox(width: 6),
              _barSegment(bucket.assigned, baseline, const Color(0xFF4C6FAF)),
              const SizedBox(width: 6),
              _barSegment(bucket.delivered, baseline, const Color(0xFF9C6B2F)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _barSegment(int value, double baseline, Color color) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: value / baseline,
              minHeight: 8,
              backgroundColor: const Color(0xFFF1E4DA),
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
          const SizedBox(height: 2),
          Text('$value', style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }

  Future<void> _createVendor() async {
    final name = _vendorNameController.text.trim();
    if (name.isEmpty) {
      AppFeedback.show(context, message: '請輸入供應商名稱', tone: FeedbackTone.info);
      return;
    }
    if (name.length < 2) {
      AppFeedback.show(
        context,
        message: '供應商名稱至少 2 個字',
        tone: FeedbackTone.info,
      );
      return;
    }
    final phone = _vendorPhoneController.text.trim();
    if (phone.isNotEmpty && !RegExp(r'^[0-9+\-\s()]{8,20}$').hasMatch(phone)) {
      AppFeedback.show(context, message: '聯絡電話格式不正確', tone: FeedbackTone.info);
      return;
    }
    setState(() => _savingVendor = true);
    try {
      final exists = await VendorRepository.instance.nameExists(name);
      if (exists) {
        if (!mounted) return;
        AppFeedback.show(
          context,
          message: '供應商已存在，請直接使用現有資料',
          tone: FeedbackTone.info,
        );
        return;
      }
      await _vendorController.createVendor(
        Vendor(
          name: name,
          contactName: _vendorContactController.text.trim(),
          contactPhone: phone,
          serviceRegion: _vendorRegionController.text.trim(),
        ),
      );
      if (!mounted) return;
      _vendorNameController.clear();
      _vendorContactController.clear();
      _vendorPhoneController.clear();
      _vendorRegionController.clear();
      AppFeedback.show(context, message: '供應商已新增', tone: FeedbackTone.success);
    } catch (error) {
      if (!mounted) return;
      _captureError(error);
      AppFeedback.show(
        context,
        message: '新增供應商失敗：$error',
        tone: FeedbackTone.error,
      );
    } finally {
      if (mounted) setState(() => _savingVendor = false);
    }
  }

  Widget _metricChip(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Theme.of(
          context,
        ).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 2),
          Text(
            value,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  Future<void> _batchApply({String? caseStatus, String? paymentStatus}) async {
    final selected = _allOrders
        .where((o) => o.docPath != null && _selectedOrderIds.contains(o.docPath))
        .toList();
    if (selected.isEmpty) {
      AppFeedback.show(
        context,
        message: '請先勾選要批次更新的訂單',
        tone: FeedbackTone.info,
      );
      return;
    }
    final confirmed = await _confirmBatchAction(
      selectedOrders: selected,
      caseStatus: caseStatus,
      paymentStatus: paymentStatus,
    );
    if (!confirmed) return;
    setState(() => _batchUpdating = true);
    try {
      final actor =
          AuthService.instance.currentUser?.email ??
          AuthService.instance.currentUser?.uid;
      final report = await PurchaseService.instance.adminBatchUpdate(
        purchases: selected,
        caseStatus: caseStatus,
        paymentStatus: paymentStatus,
        actor: actor,
      );
      await _loadFirstPage();
      if (!mounted) return;
      setState(() {
        _selectedOrderIds.clear();
        _batchUpdating = false;
      });
      AppFeedback.show(
        context,
        message:
            '批次更新完成：成功 ${report.updatedCount} 筆，略過 ${report.skippedCount} 筆',
        tone: FeedbackTone.success,
      );
      await _showBatchResult(report);
    } catch (error) {
      if (!mounted) return;
      setState(() => _batchUpdating = false);
      _captureError(error);
      AppFeedback.show(
        context,
        message: '批次更新失敗：$error',
        tone: FeedbackTone.error,
      );
    }
  }

  Future<bool> _confirmBatchAction({
    required List<Purchase> selectedOrders,
    String? caseStatus,
    String? paymentStatus,
  }) async {
    final target = <String>[];
    if (caseStatus != null) target.add('案件狀態 -> $caseStatus');
    if (paymentStatus != null) target.add('付款狀態 -> $paymentStatus');
    final preview = selectedOrders.take(5).toList();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('確認批次更新'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText('預計更新筆數：${selectedOrders.length}'),
            SelectableText('變更內容：${target.isEmpty ? '-' : target.join('，')}'),
            const SizedBox(height: 8),
            const Text('預覽前 5 筆：'),
            const SizedBox(height: 6),
            ...preview.map(
              (o) => SelectableText(
                '• ${o.planName}｜${o.userId ?? '-'}｜${o.status}/${o.paymentStatus ?? '-'}',
              ),
            ),
            if (selectedOrders.length > preview.length)
              SelectableText(
                '... 另有 ${selectedOrders.length - preview.length} 筆',
              ),
            const SizedBox(height: 8),
            const Text('送出後會寫入人工核對操作紀錄。'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('確認送出'),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _showBatchResult(BatchUpdateReport report) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('批次更新結果'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SelectableText('選取：${report.selectedCount} 筆'),
                SelectableText('成功：${report.updatedCount} 筆'),
                SelectableText('略過：${report.skippedCount} 筆'),
                if (report.skipped.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const Text('略過原因：'),
                  const SizedBox(height: 6),
                  ...report.skipped
                      .take(8)
                      .map(
                        (item) => SelectableText(
                          '• ${item.planName}｜${item.userId}｜${item.reason}',
                        ),
                      ),
                  if (report.skipped.length > 8)
                    SelectableText('... 另有 ${report.skipped.length - 8} 筆略過'),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('關閉'),
          ),
        ],
      ),
    );
  }

  String _latestVerificationSummary(Purchase order) {
    if (order.verificationLogs.isEmpty) return '尚未人工核對';
    final latest = order.verificationLogs.last;
    final time = latest.actedAt.toLocal().toString().split('.').first;
    return '$time｜${latest.actor}';
  }

  String _conversionStep(Purchase order) {
    final proposalReady = order.proposal != null && !order.proposal!.isEmpty;
    final vendorReady =
        order.vendorAssignment != null && !order.vendorAssignment!.isEmpty;
    final materialReady =
        order.materialSelection != null && !order.materialSelection!.isEmpty;
    final scheduleReady = order.deliverySchedule.any(
      (item) => item.status == 'in_progress' || item.status == 'done',
    );
    if (!proposalReady) return '待提案';
    if (!vendorReady) return '待指派供應商';
    if (!materialReady) return '待確認材質';
    if (!scheduleReady) return '待建立排程';
    return '已進入製作';
  }

  String _latestMilestoneSummary(Purchase order) {
    if (order.deliverySchedule.isEmpty) return '尚未建立';
    final done = order.deliverySchedule.where((item) => item.status == 'done');
    if (done.isNotEmpty) {
      final latestDone = done.last;
      return '${latestDone.label}（done）';
    }
    final inProgress = order.deliverySchedule.where(
      (item) => item.status == 'in_progress',
    );
    if (inProgress.isNotEmpty) {
      final latest = inProgress.last;
      final overdueTag = _isMilestoneOverdue(latest) ? '｜逾期' : '';
      return '${latest.label}（in_progress$overdueTag）';
    }
    final pending = order.deliverySchedule.first;
    final overdueTag = _isMilestoneOverdue(pending) ? '｜逾期' : '';
    return '${pending.label}（pending$overdueTag）';
  }

  bool _isPaymentOverdue(Purchase order) {
    final status = order.paymentStatus ?? 'checkout_created';
    if (status != 'checkout_created' && status != 'awaiting_checkout') {
      return false;
    }
    return DateTime.now().difference(order.createdAt) >
        const Duration(hours: 24);
  }

  bool _isCaseOverdue(Purchase order) {
    if (order.status != 'received') return false;
    final baseline = order.verifiedAt ?? order.createdAt;
    return DateTime.now().difference(baseline) > const Duration(hours: 72);
  }

  String _slaSummary(Purchase order) {
    if (_isPaymentOverdue(order)) return '付款逾時';
    if (_isCaseOverdue(order)) return '處理逾時';
    return '正常';
  }

  String _timelineSummary(Purchase order) {
    final created = order.createdAt.toLocal().toString().split('.').first;
    final paid = order.paidAt?.toLocal().toString().split('.').first ?? '-';
    final verified =
        order.verifiedAt?.toLocal().toString().split('.').first ?? '-';
    return '建立 $created → 付款 $paid → 核對 $verified';
  }

  bool _isMilestoneOverdue(DeliveryMilestone milestone) {
    if (milestone.status == 'done') return false;
    final target = milestone.targetDate;
    if (target == null) return false;
    final today = DateTime.now();
    final due = DateTime(target.year, target.month, target.day, 23, 59, 59);
    return today.isAfter(due);
  }

  Future<void> _resendCheckoutLink(Uri uri) async {
    await Clipboard.setData(ClipboardData(text: uri.toString()));
    await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!mounted) return;
    AppFeedback.show(
      context,
      message: '已重送付款連結（已複製）',
      tone: FeedbackTone.success,
    );
  }

  Future<void> _loadFirstPage() async {
    setState(() => _loadingPage = true);
    try {
      final page = await PurchaseService.instance.adminOrdersPage(
        limit: _pageSize,
        legacyScan: _legacyScan,
      );
      if (!mounted) return;
      setState(() {
        _selectedOrderIds.clear();
        _allOrders
          ..clear()
          ..addAll(
            page.items..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
          );
        _markOrdersChanged();
        _cursor = page.cursor;
        _loadingPage = false;
      });
    } catch (error) {
      if (!mounted) return;
      _captureError(error);
      setState(() {
        _loadingPage = false;
        _cursor = null;
      });
      final currentUid = AuthService.instance.currentUser?.uid ?? '-';
      final message = error.toString().contains('permission-denied')
          ? '讀取訂單失敗：permission-denied。請確認 Firestore 有 `admins/$currentUid` 文件。'
          : '讀取訂單失敗：$error';
      AppFeedback.show(context, message: message, tone: FeedbackTone.error);
    }
  }

  Future<void> _loadMore() async {
    if (_cursor == null || _loadingPage) return;
    setState(() => _loadingPage = true);
    try {
      final page = await PurchaseService.instance.adminOrdersPage(
        limit: _pageSize,
        startAfterDocPath: _cursor,
        legacyScan: _legacyScan,
      );
      if (!mounted) return;
      final sortedIncoming = page.items.toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      setState(() {
        final merged = _mergeOrdersByCreatedAtDesc(_allOrders, sortedIncoming);
        _allOrders
          ..clear()
          ..addAll(merged);
        _markOrdersChanged();
        _cursor = page.cursor;
        _loadingPage = false;
      });
    } catch (error) {
      if (!mounted) return;
      _captureError(error);
      setState(() => _loadingPage = false);
      final currentUid = AuthService.instance.currentUser?.uid ?? '-';
      final message = error.toString().contains('permission-denied')
          ? '載入更多失敗：permission-denied。請確認 Firestore 有 `admins/$currentUid` 文件。'
          : '載入更多失敗：$error';
      AppFeedback.show(
        context,
        message: message,
        tone: FeedbackTone.error,
        actionLabel: '重試',
        onAction: _loadMore,
      );
    }
  }

  String? _latestVerifier(Purchase order) {
    if (order.verificationLogs.isEmpty) return null;
    return order.verificationLogs.last.actor;
  }

  List<Purchase> _getFilteredOrders() {
    final key =
        '$_ordersVersion|$_statusFilter|$_planFilter|$_paymentQuickFilter|$_slaQuickFilter|$_verifierQuickFilter|$_keyword|${_dateKey(_fromDate)}|${_dateKey(_toDate)}';
    if (_filterMemoKey == key) {
      return _filterMemoResult;
    }
    final result = _applyFilters(_allOrders);
    _filterMemoKey = key;
    _filterMemoResult = result;
    return result;
  }

  _OverviewSnapshot _getOverviewSnapshot() {
    final key = '$_ordersVersion';
    if (_overviewMemoKey == key && _overviewMemo != null) {
      return _overviewMemo!;
    }
    final planNames = _allOrders.map((o) => o.planName).toSet().toList()
      ..sort();
    final statuses = _allOrders.map((o) => o.status).toSet().toList()..sort();
    final verifiers =
        _allOrders
            .map((o) => _latestVerifier(o))
            .whereType<String>()
            .where((v) => v.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    final paidCount = _allOrders.where((o) => o.paymentStatus == 'paid').length;
    final snapshot = _OverviewSnapshot(
      planNames: planNames,
      statuses: statuses,
      verifiers: verifiers,
      paidCount: paidCount,
      totalCount: _allOrders.length,
    );
    _overviewMemoKey = key;
    _overviewMemo = snapshot;
    return snapshot;
  }

  _MetricsSnapshot _getMetricsSnapshot() {
    final key = '$_ordersVersion';
    if (_metricsMemoKey == key && _metricsMemo != null) {
      return _metricsMemo!;
    }
    final total = _allOrders.length;
    final pending = _allOrders.where((o) => o.status == 'pending').length;
    final received = _allOrders.where((o) => o.status == 'received').length;
    final complete = _allOrders.where((o) => o.status == 'complete').length;
    final paid = _allOrders.where((o) => o.paymentStatus == 'paid').length;
    final paidRate = total == 0 ? 0 : ((paid / total) * 100).round();
    final proposalSubmitted = _allOrders.where(_hasProposal).length;
    final approved = _allOrders.where(_isApproved).length;
    final assigned = _allOrders
        .where((o) => _isApproved(o) && _hasVendorAssignment(o))
        .length;
    final delivered = _allOrders
        .where(
          (o) =>
              _isApproved(o) &&
              _hasVendorAssignment(o) &&
              _isDeliveryCompleted(o),
        )
        .length;
    final proposalRate = total == 0
        ? 0
        : ((proposalSubmitted / total) * 100).round();
    final approvalRate = proposalSubmitted == 0
        ? 0
        : ((approved / proposalSubmitted) * 100).round();
    final assignmentRate = approved == 0
        ? 0
        : ((assigned / approved) * 100).round();
    final deliveryRate = assigned == 0
        ? 0
        : ((delivered / assigned) * 100).round();
    final completed = _allOrders.where((o) => o.status == 'complete').toList();
    final avgHours = completed.isEmpty
        ? 0.0
        : completed
                  .map(
                    (o) =>
                        (o.verifiedAt ?? o.createdAt)
                            .difference(o.createdAt)
                            .inMinutes /
                        60,
                  )
                  .reduce((a, b) => a + b) /
              completed.length;
    final snapshot = _MetricsSnapshot(
      total: total,
      pending: pending,
      received: received,
      complete: complete,
      paid: paid,
      paidRate: paidRate,
      avgHours: avgHours,
      proposalSubmitted: proposalSubmitted,
      approved: approved,
      assigned: assigned,
      delivered: delivered,
      proposalRate: proposalRate,
      approvalRate: approvalRate,
      assignmentRate: assignmentRate,
      deliveryRate: deliveryRate,
    );
    _metricsMemoKey = key;
    _metricsMemo = snapshot;
    return snapshot;
  }

  WeeklyFunnelSnapshot _getWeeklyFunnelSnapshot() {
    final key = '$_ordersVersion';
    if (_weeklyFunnelMemoKey == key && _weeklyFunnelMemo != null) {
      return _weeklyFunnelMemo!;
    }
    final snapshot = buildWeeklyFunnelSnapshot(_allOrders, now: DateTime.now());
    _weeklyFunnelMemoKey = key;
    _weeklyFunnelMemo = snapshot;
    return snapshot;
  }

  void _markOrdersChanged() {
    _ordersVersion += 1;
    _filterMemoKey = null;
    _metricsMemoKey = null;
    _weeklyFunnelMemoKey = null;
    _overviewMemoKey = null;
    _metricsMemo = null;
    _weeklyFunnelMemo = null;
    _overviewMemo = null;
  }

  String _dateKey(DateTime? value) {
    if (value == null) return '-';
    return '${value.year}-${value.month}-${value.day}';
  }

  List<Purchase> _mergeOrdersByCreatedAtDesc(
    List<Purchase> existing,
    List<Purchase> incomingSorted,
  ) {
    if (existing.isEmpty) return List<Purchase>.from(incomingSorted);
    if (incomingSorted.isEmpty) return List<Purchase>.from(existing);
    final seenIds = existing
        .map((order) => order.docPath)
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet();
    final incoming = incomingSorted.where((order) {
      final id = order.docPath;
      if (id == null || id.isEmpty) return true;
      return !seenIds.contains(id);
    }).toList();
    if (incoming.isEmpty) return List<Purchase>.from(existing);

    final merged = <Purchase>[];
    var i = 0;
    var j = 0;
    while (i < existing.length && j < incoming.length) {
      final left = existing[i];
      final right = incoming[j];
      if (left.createdAt.isAfter(right.createdAt) ||
          left.createdAt.isAtSameMomentAs(right.createdAt)) {
        merged.add(left);
        i += 1;
      } else {
        merged.add(right);
        j += 1;
      }
    }
    if (i < existing.length) {
      merged.addAll(existing.sublist(i));
    }
    if (j < incoming.length) {
      merged.addAll(incoming.sublist(j));
    }
    return merged;
  }

  bool _hasProposal(Purchase order) {
    return order.proposal != null && !order.proposal!.isEmpty;
  }

  bool _hasVendorAssignment(Purchase order) {
    return order.vendorAssignment != null && !order.vendorAssignment!.isEmpty;
  }

  bool _isApproved(Purchase order) {
    if (!_hasProposal(order)) return false;
    return order.status != 'pending' ||
        order.verificationLogs.isNotEmpty ||
        _hasVendorAssignment(order) ||
        (order.materialSelection != null && !order.materialSelection!.isEmpty);
  }

  bool _isDeliveryCompleted(Purchase order) {
    final deliveredDone = order.deliverySchedule.any(
      (item) => item.code == 'delivered' && item.status == 'done',
    );
    return deliveredDone || order.status == 'complete';
  }

  Future<void> _copyVerificationSummary(Purchase order) async {
    final latest = order.verificationLogs.isNotEmpty
        ? order.verificationLogs.last
        : null;
    final summary = StringBuffer()
      ..writeln('訂單編號：${order.id ?? '-'}')
      ..writeln('方案：${order.planName}')
      ..writeln('訂單狀態：${order.status}')
      ..writeln('付款狀態：${order.paymentStatus ?? '-'}')
      ..writeln(
        '最近核對：${latest == null ? '尚未人工核對' : '${latest.actedAt.toLocal().toString().split('.').first}｜${latest.actor}'}',
      );
    if (latest?.summary != null) {
      summary.writeln('核對摘要：${latest!.summary}');
    }
    if (latest?.note != null && latest!.note!.isNotEmpty) {
      summary.writeln('核對備註：${latest.note}');
    }
    await Clipboard.setData(ClipboardData(text: summary.toString()));
    if (!mounted) return;
    AppFeedback.show(context, message: '核對摘要已複製', tone: FeedbackTone.success);
  }

  Widget _buildErrorPanel(ThemeData theme) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '系統錯誤碼：${_lastErrorCode ?? 'unknown'}',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onErrorContainer,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _humanReadableError(_lastErrorCode),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onErrorContainer,
            ),
          ),
          if (_lastErrorDetail != null) ...[
            const SizedBox(height: 8),
            SelectableText(
              _lastErrorDetail!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onErrorContainer,
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _captureError(Object error) {
    final info = appErrorInfo(error, fallback: '發生未知錯誤');
    setState(() {
      _lastErrorCode = info.code;
      _lastErrorDetail = info.rawDebug ?? info.message;
    });
    logDebugError('admin.dashboard', error);
  }

  String _humanReadableError(String? code) {
    switch (code) {
      case 'permission-denied':
        return '權限不足，請確認目前帳號已在 admins 集合開通且 Firestore 規則已部署。';
      case 'failed-precondition':
        return '查詢前置條件不足，通常是索引或查詢條件不匹配。';
      case 'unavailable':
        return '服務暫時不可用，可能是網路或 Firebase 服務異常。';
      default:
        return '請將下方原始錯誤回報給技術團隊，以便快速定位。';
    }
  }
}

class _OverviewSnapshot {
  const _OverviewSnapshot({
    required this.planNames,
    required this.statuses,
    required this.verifiers,
    required this.paidCount,
    required this.totalCount,
  });

  final List<String> planNames;
  final List<String> statuses;
  final List<String> verifiers;
  final int paidCount;
  final int totalCount;
}

class _LegendChip extends StatelessWidget {
  const _LegendChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(label),
        ],
      ),
    );
  }
}

class _MetricsSnapshot {
  const _MetricsSnapshot({
    required this.total,
    required this.pending,
    required this.received,
    required this.complete,
    required this.paid,
    required this.paidRate,
    required this.avgHours,
    required this.proposalSubmitted,
    required this.approved,
    required this.assigned,
    required this.delivered,
    required this.proposalRate,
    required this.approvalRate,
    required this.assignmentRate,
    required this.deliveryRate,
  });

  final int total;
  final int pending;
  final int received;
  final int complete;
  final int paid;
  final int paidRate;
  final double avgHours;
  final int proposalSubmitted;
  final int approved;
  final int assigned;
  final int delivered;
  final int proposalRate;
  final int approvalRate;
  final int assignmentRate;
  final int deliveryRate;
}
