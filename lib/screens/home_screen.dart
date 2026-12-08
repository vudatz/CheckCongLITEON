import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../services/sap_service.dart';
import 'login_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tabIndex = 0;
  DateTime _selectedDate = DateTime.now();
  bool _loading = true;
  String? _statusMsg;

  List<dynamic> _summaries = [];
  List<dynamic> _typeBalances = [];
  List<dynamic> _accountBalances = [];
  String _batchTimesheetText = '';
  String _batchEventsText = '';

  late final WebViewController _bridgeController;

  @override
  void initState() {
    super.initState();
    _initPersistentBridge();
  }

  void _initPersistentBridge() {
    _bridgeController = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (url) async {
            SapService().attachBridge(_bridgeController);
            await SapService().resolveIdentityFromCurrentUrl(url);
            if (_loading) {
              _loadAllData();
            }
          },
        ),
      )
      ..loadRequest(Uri.parse('${SapService.sfBase}/sf/timesheet'));
  }

  Future<void> _loadAllData() async {
    setState(() {
      _loading = true;
      _statusMsg = null;
    });

    final dateIso = DateFormat('yyyy-MM-dd').format(_selectedDate);
    final weekStart = _selectedDate
        .subtract(Duration(days: _selectedDate.weekday - 1));
    final weekEnd = weekStart.add(const Duration(days: 6));
    final startIso = DateFormat('yyyy-MM-dd').format(weekStart);
    final endIso = DateFormat('yyyy-MM-dd').format(weekEnd);

    await SapService().resolveIdentityFromCurrentUrl('');

    final summaries = await SapService().fetchTimeSheetSummaries(dateIso);
    final types = await SapService().fetchTimeTypeBalances(dateIso);
    final accounts = await SapService().fetchTimeAccountBalances(dateIso);
    final batch =
        await SapService().fetchBatchAttendanceAndEvents(startIso, endIso);

    if (!mounted) return;
    setState(() {
      _summaries = summaries;
      _typeBalances = types;
      _accountBalances = accounts;
      _batchTimesheetText = (batch?['timesheetBatch'] ?? '').toString();
      _batchEventsText = (batch?['eventsBatch'] ?? '').toString();
      _loading = false;
      if (SapService().assignmentUuid == null) {
        _statusMsg =
            'Đang đồng bộ UUID phiên SAP... Kéo xuống để tải lại hoặc dùng tab Web SAP.';
      }
    });
  }

  Future<void> _logout() async {
    await SapService().clearCredentials();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  List<Map<String, dynamic>> _extractJsonArraysFromBatch(String raw) {
    final List<Map<String, dynamic>> items = [];
    final regex = RegExp(r'\{"@odata[^]*?"value"\s*:\s*\[([^\]]*)\]\}');
    for (final m in regex.allMatches(raw)) {
      try {
        final obj = jsonDecode(m.group(0)!) as Map<String, dynamic>;
        final vals = obj['value'] as List<dynamic>? ?? [];
        for (final v in vals) {
          if (v is Map<String, dynamic>) items.add(v);
        }
      } catch (_) {}
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Check công LITEON',
          style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white),
        ),
        backgroundColor: const Color(0xFF00ACBB),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: Colors.white),
            onPressed: _loadAllData,
            tooltip: 'Tải lại dữ liệu',
          ),
        ],
      ),
      body: Stack(
        children: [
          // Keep persistent WebView alive (also powers Tab 2 Web SAP directly!)
          Positioned.fill(
            child: Offstage(
              offstage: _tabIndex != 2,
              child: WebViewWidget(controller: _bridgeController),
            ),
          ),

          if (_tabIndex == 0) _buildTimesheetTab(),
          if (_tabIndex == 1) _buildLeaveBalanceTab(),
          if (_tabIndex == 3) _buildAccountTab(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        backgroundColor: Colors.white,
        indicatorColor: const Color(0xFF00ACBB).withOpacity(0.18),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.fact_check_outlined),
            selectedIcon: Icon(Icons.fact_check, color: Color(0xFF00ACBB)),
            label: 'Bảng công',
          ),
          NavigationDestination(
            icon: Icon(Icons.beach_access_outlined),
            selectedIcon: Icon(Icons.beach_access, color: Color(0xFF00ACBB)),
            label: 'Quỹ phép',
          ),
          NavigationDestination(
            icon: Icon(Icons.public_outlined),
            selectedIcon: Icon(Icons.public, color: Color(0xFF00ACBB)),
            label: 'Web SAP',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person, color: Color(0xFF00ACBB)),
            label: 'Tài khoản',
          ),
        ],
      ),
    );
  }

  // ── TAB 1: BẢNG CÔNG NHANH ───────────────────────────────────────────────

  Widget _buildTimesheetTab() {
    final weekStart =
        _selectedDate.subtract(Duration(days: _selectedDate.weekday - 1));
    final weekEnd = weekStart.add(const Duration(days: 6));
    final fmt = DateFormat('dd/MM/yyyy');
    final tsRecords = _extractJsonArraysFromBatch(_batchTimesheetText);
    final evRecords = _extractJsonArraysFromBatch(_batchEventsText);

    return RefreshIndicator(
      onRefresh: _loadAllData,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Date switcher card
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left, color: Color(0xFF00ACBB)),
                    onPressed: () {
                      setState(() => _selectedDate =
                          _selectedDate.subtract(const Duration(days: 7)));
                      _loadAllData();
                    },
                  ),
                  Column(
                    children: [
                      const Text('TUẦN LÀM VIỆC',
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF00ACBB))),
                      Text(
                        '${fmt.format(weekStart)} – ${fmt.format(weekEnd)}',
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right, color: Color(0xFF00ACBB)),
                    onPressed: () {
                      setState(() =>
                          _selectedDate = _selectedDate.add(const Duration(days: 7)));
                      _loadAllData();
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          if (_loading)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(
                  child: CircularProgressIndicator(color: Color(0xFF00ACBB))),
            )
          else ...[
            if (_statusMsg != null)
              Container(
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(_statusMsg!,
                    style: TextStyle(color: Colors.amber.shade900, fontSize: 13)),
              ),

            // Summary Cards from /rest/timemanagement/attendance/v1/timeSheetSummaries
            if (_summaries.isNotEmpty) ...[
              const Text('Tổng quan bảng công',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              ..._summaries.map((item) => _summaryCard(item)),
              const SizedBox(height: 14),
            ],

            // Clock-in / Clock-out Events
            const Text('Sự kiện quẹt thẻ (Clock In / Out)',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            if (evRecords.isEmpty)
              Card(
                color: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                child: const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Không có sự kiện quẹt thẻ thô nào được ghi nhận trong tuần này (hoặc chỉ có bản ghi tăng ca/nghỉ phép bên dưới).',
                    style: TextStyle(color: Colors.black54, fontSize: 13),
                  ),
                ),
              )
            else
              ...evRecords.map((ev) => Card(
                    color: Colors.white,
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: const Icon(Icons.fingerprint,
                          color: Color(0xFF00ACBB)),
                      title: Text(
                          '${ev['typeName'] ?? ev['eventType'] ?? 'Quẹt thẻ'}'),
                      subtitle: Text(
                          '${ev['timestamp'] ?? ev['eventDate'] ?? ''}'),
                    ),
                  )),
            const SizedBox(height: 14),

            // Detailed Timesheet / OData Records
            if (tsRecords.isNotEmpty) ...[
              const Text('Chi tiết công & Tăng ca / Nghỉ phép',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              ...tsRecords.map((r) => Card(
                    color: Colors.white,
                    margin: const EdgeInsets.only(bottom: 8),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: r.entries
                            .where((e) =>
                                e.value != null &&
                                !e.key.startsWith('@') &&
                                e.value.toString().isNotEmpty)
                            .take(8)
                            .map((e) => Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(e.key,
                                          style: const TextStyle(
                                              fontSize: 12,
                                              color: Colors.black54)),
                                      Flexible(
                                        child: Text(
                                          e.value.toString(),
                                          style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600),
                                          textAlign: TextAlign.right,
                                        ),
                                      ),
                                    ],
                                  ),
                                ))
                            .toList(),
                      ),
                    ),
                  )),
            ],

            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => setState(() => _tabIndex = 2),
              icon: const Icon(Icons.open_in_browser),
              label: const Text('Mở bảng công SAP gốc (Tab Web SAP)'),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF00ACBB),
                side: const BorderSide(color: Color(0xFF00ACBB)),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _summaryCard(dynamic item) {
    if (item is! Map) return const SizedBox.shrink();
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (item['period'] != null || item['startDate'] != null)
              Text(
                'Kỳ: ${item['startDate'] ?? ''} → ${item['endDate'] ?? ''}',
                style: const TextStyle(
                    fontWeight: FontWeight.bold, color: Color(0xFF00ACBB)),
              ),
            const SizedBox(height: 6),
            ...item.entries
                .where((e) =>
                    e.value != null &&
                    e.value is! List &&
                    e.value is! Map &&
                    e.value.toString().isNotEmpty)
                .map((e) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(e.key,
                              style: const TextStyle(
                                  fontSize: 13, color: Colors.black54)),
                          Text(e.value.toString(),
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    )),
          ],
        ),
      ),
    );
  }

  // ── TAB 2: QUỸ PHÉP & NGHỈ PHÉP ──────────────────────────────────────────

  Widget _buildLeaveBalanceTab() {
    return RefreshIndicator(
      onRefresh: _loadAllData,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Số dư loại thời gian (Quỹ phép)',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),
          if (_typeBalances.isEmpty)
            const Card(
              color: Colors.white,
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('Chưa có dữ liệu quỹ phép hoặc đang tải...'),
              ),
            )
          else
            ..._typeBalances.map((b) {
              final m = b as Map<String, dynamic>;
              return Card(
                color: Colors.white,
                margin: const EdgeInsets.only(bottom: 10),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                child: ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Color(0xFFE0F7FA),
                    child: Icon(Icons.event_available, color: Color(0xFF00ACBB)),
                  ),
                  title: Text(
                      (m['timeTypeName'] ?? m['timeType'] ?? 'Loại phép').toString(),
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(
                      'Khả dụng: ${m['balance'] ?? m['formattedBalance'] ?? '0'} ${m['unit'] ?? ''}'),
                ),
              );
            }),
          const SizedBox(height: 16),
          const Text('Chi tiết tài khoản thời gian',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),
          ..._accountBalances.map((acc) {
            final m = acc as Map<String, dynamic>;
            return Card(
              color: Colors.white,
              margin: const EdgeInsets.only(bottom: 10),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (m['accountName'] ?? m['timeAccountType'] ?? 'Tài khoản')
                          .toString(),
                      style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF00ACBB)),
                    ),
                    const SizedBox(height: 6),
                    Text(
                        'Hiệu lực: ${m['validityStartDate'] ?? m['startDate'] ?? ''} → ${m['validityEndDate'] ?? m['endDate'] ?? ''}'),
                    Text(
                        'Số dư: ${m['balance'] ?? 0} ${m['unit'] ?? ''}'),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  // ── TAB 4: TÀI KHOẢN ─────────────────────────────────────────────────────

  Widget _buildAccountTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                const Text(
                  'LITEON',
                  style: TextStyle(
                    color: Color(0xFF00ACBB),
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 2,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Mã nhân viên: ${SapService().employeeId ?? 'Chưa rõ'}',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                Text(
                  'UUID: ${SapService().assignmentUuid ?? 'Đang lấy...'}',
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          color: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.sync, color: Color(0xFF00ACBB)),
                title: const Text('Đồng bộ lại dữ liệu SAP'),
                onTap: () {
                  setState(() => _tabIndex = 0);
                  _loadAllData();
                },
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.logout, color: Colors.red),
                title: const Text('Đăng xuất tài khoản',
                    style: TextStyle(color: Colors.red)),
                onTap: _logout,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
