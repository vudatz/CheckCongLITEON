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
  String? _errorMsg;

  Map<String, dynamic>? _summary;
  List<Map<String, dynamic>> _typeBalances = [];
  List<Map<String, dynamic>> _accountBalances = [];
  List<Map<String, dynamic>> _days = [];
  List<Map<String, dynamic>> _absences = [];
  List<Map<String, dynamic>> _events = [];
  List<String> _domLines = [];

  late final WebViewController _bridgeController;
  bool _initialLoaded = false;

  @override
  void initState() {
    super.initState();
    _initHiddenBridge();
  }

  void _initHiddenBridge() {
    _bridgeController = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (url) async {
            SapService().attachBridge(_bridgeController);
            if (!_initialLoaded) {
              _initialLoaded = true;
              // Wait briefly for SAP UI5 SPA to render and resolve UUID
              for (int i = 0; i < 16; i++) {
                await Future.delayed(const Duration(milliseconds: 500));
                if (!mounted) return;
                await SapService().resolveIdentity(hintUrl: url);
                if (SapService().assignmentUuid != null) break;
              }
              await _loadAllData();
            }
          },
        ),
      )
      ..loadRequest(Uri.parse('${SapService.sfBase}/sf/timesheet'));
  }

  Future<void> _loadAllData() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _errorMsg = null;
    });

    final dateIso = DateFormat('yyyy-MM-dd').format(_selectedDate);
    final weekStart =
        _selectedDate.subtract(Duration(days: _selectedDate.weekday - 1));
    final weekEnd = weekStart.add(const Duration(days: 6));
    final startIso = DateFormat('yyyy-MM-dd').format(weekStart);
    final endIso = DateFormat('yyyy-MM-dd').format(weekEnd);

    await SapService().resolveIdentity();

    final summary = await SapService().fetchTimeSheetSummary(dateIso);
    final types = await SapService().fetchTimeTypeBalances(dateIso);
    final accounts = await SapService().fetchTimeAccountBalances(dateIso);
    final odata =
        await SapService().fetchAttendanceAndClockEvents(startIso, endIso);
    final dom = await SapService().scrapeRenderedTimesheetLines();

    if (!mounted) return;
    setState(() {
      _summary = summary;
      _typeBalances = types;
      _accountBalances = accounts;
      _days = (odata['days'] as List?)?.cast<Map<String, dynamic>>() ?? [];
      _absences =
          (odata['absences'] as List?)?.cast<Map<String, dynamic>>() ?? [];
      _events = (odata['events'] as List?)?.cast<Map<String, dynamic>>() ?? [];
      _domLines = dom;
      _loading = false;

      if (_summary == null && _typesEmpty() && _domLines.isEmpty) {
        _errorMsg = 'Không tải được dữ liệu SAP. Kéo xuống để thử lại hoặc đăng nhập lại.';
      }
    });
  }

  bool _typesEmpty() => _typeBalances.isEmpty && _accountBalances.isEmpty;

  Future<void> _logout() async {
    await SapService().clearCredentials();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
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
            tooltip: 'Tải lại',
          ),
        ],
      ),
      body: Stack(
        children: [
          // Always-hidden 1x1 bridge WebView (NO Web SAP tab shown!)
          Offstage(
            offstage: true,
            child: SizedBox(
              width: 1,
              height: 1,
              child: WebViewWidget(controller: _bridgeController),
            ),
          ),

          if (_tabIndex == 0) _buildTimesheetTab(),
          if (_tabIndex == 1) _buildLeaveBalanceTab(),
          if (_tabIndex == 2) _buildAccountTab(),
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
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person, color: Color(0xFF00ACBB)),
            label: 'Tài khoản',
          ),
        ],
      ),
    );
  }

  // ── TAB 1: BẢNG CÔNG NATIVE ──────────────────────────────────────────────

  Widget _buildTimesheetTab() {
    final weekStart =
        _selectedDate.subtract(Duration(days: _selectedDate.weekday - 1));
    final weekEnd = weekStart.add(const Duration(days: 6));
    final fmt = DateFormat('dd/MM/yyyy');

    return RefreshIndicator(
      onRefresh: _loadAllData,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Week selector
          Card(
            color: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
                      const Text('TUẦN CHẤM CÔNG',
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
              padding: EdgeInsets.all(36),
              child: Center(
                  child: CircularProgressIndicator(color: Color(0xFF00ACBB))),
            )
          else ...[
            if (_errorMsg != null)
              Card(
                color: Colors.red.shade50,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(_errorMsg!,
                      style: const TextStyle(color: Colors.red, fontSize: 13)),
                ),
              ),

            // Summary Card from SAP REST timeSheetSummaries
            if (_summary != null) _buildSummaryCard(_summary!),

            const SizedBox(height: 14),
            const Text('Sự kiện quẹt thẻ (Clock In / Out)',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            if (_events.isEmpty)
              Card(
                color: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                child: const Padding(
                  padding: EdgeInsets.all(14),
                  child: Text(
                    'Chưa có sự kiện quẹt thẻ (Clock In/Out) được ghi nhận trong tuần này.',
                    style: TextStyle(color: Colors.black54, fontSize: 13),
                  ),
                ),
              )
            else
              ..._events.map((ev) => Card(
                    color: Colors.white,
                    margin: const EdgeInsets.only(bottom: 8),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                    child: ListTile(
                      leading: const CircleAvatar(
                        backgroundColor: Color(0xFFE0F7FA),
                        child: Icon(Icons.fingerprint, color: Color(0xFF00ACBB)),
                      ),
                      title: Text(
                          '${ev['timeEventTypeCode'] ?? ev['typeName'] ?? 'Quẹt thẻ'}',
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text(
                          '${ev['eventDate'] ?? ''} • ${ev['eventTime'] ?? ev['timestamp'] ?? ''}'),
                    ),
                  )),

            if (_days.isNotEmpty) ...[
              const SizedBox(height: 14),
              const Text('Lịch làm việc & Công từng ngày',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              ..._days.map((d) => Card(
                    color: Colors.white,
                    margin: const EdgeInsets.only(bottom: 8),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                    child: ListTile(
                      title: Text('${d['date'] ?? d['shiftDate'] ?? ''}',
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text(
                        'Kế hoạch: ${d['plannedWorkingTime'] ?? d['plannedHours'] ?? '-'} • Đã ghi: ${d['recordedWorkingTime'] ?? d['recordedHours'] ?? '-'}',
                      ),
                    ),
                  )),
            ],

            if (_absences.isNotEmpty) ...[
              const SizedBox(height: 14),
              const Text('Nghỉ phép / Vắng mặt trong tuần',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              ..._absences.map((a) => Card(
                    color: Colors.white,
                    margin: const EdgeInsets.only(bottom: 8),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                    child: ListTile(
                      leading: const Icon(Icons.event_busy, color: Colors.orange),
                      title: Text('${a['timeTypeName'] ?? a['timeType'] ?? 'Nghỉ phép'}'),
                      subtitle: Text(
                          '${a['startDate'] ?? ''} → ${a['endDate'] ?? ''} • ${a['approvalStatus'] ?? ''}'),
                    ),
                  )),
            ],

            if (_summary == null && _days.isEmpty && _domLines.isNotEmpty) ...[
              const SizedBox(height: 14),
              const Text('Dữ liệu từ bảng công',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Card(
                color: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: _domLines
                        .where((l) => l.length > 2)
                        .take(25)
                        .map((l) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Text(l, style: const TextStyle(fontSize: 13)),
                            ))
                        .toList(),
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildSummaryCard(Map<String, dynamic> s) {
    final start = (s['startDate'] ?? '').toString();
    final end = (s['endDate'] ?? '').toString();
    final statusName = (s['status']?['formattedName'] ?? '—').toString();
    final planned = (s['plannedTime']?['formattedWithUnit'] ?? '—').toString();
    final recorded = (s['recordedTime']?['formattedWithUnit'] ?? '—').toString();
    final overtime =
        (s['recordedOvertime']?['formattedWithUnit'] ?? '0:00 giờ').toString();
    final missingDays =
        (s['workingDaysWithoutRecordingUntilAtDate']?['formattedWithUnit'] ?? '0 ngày')
            .toString();
    final diff =
        (s['differencePlannedAndRecordedTimeUntilAtDate']?['formattedWithUnit'] ?? '0 giờ')
            .toString();

    return Card(
      color: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  start.isNotEmpty ? '$start → $end' : 'Tuần hiện tại',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: Color(0xFF00ACBB)),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFF00ACBB).withOpacity(0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    statusName,
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF00838F)),
                  ),
                ),
              ],
            ),
            const Divider(height: 20),
            _rowStat('Thời gian kế hoạch', planned),
            _rowStat('Thời gian đã ghi', recorded, highlight: true),
            _rowStat('Tăng ca đã ghi', overtime),
            _rowStat('Ngày chưa có công', missingDays),
            _rowStat('Chênh lệch tới hôm nay', diff),
          ],
        ),
      ),
    );
  }

  Widget _rowStat(String label, String val, {bool highlight = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 13, color: Colors.black54)),
          Text(
            val,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: highlight ? const Color(0xFF00ACBB) : Colors.black87,
            ),
          ),
        ],
      ),
    );
  }

  // ── TAB 2: QUỸ PHÉP ──────────────────────────────────────────────────────

  Widget _buildLeaveBalanceTab() {
    return RefreshIndicator(
      onRefresh: _loadAllData,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Quỹ phép hiện có',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),
          if (_typeBalances.isEmpty)
            const Card(
              color: Colors.white,
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('Không có dữ liệu quỹ phép.'),
              ),
            )
          else
            ..._typeBalances.map((m) {
              final name =
                  (m['timeType']?['externalName'] ?? 'Loại phép').toString();
              final bal = (m['balance']?['formattedWithUnit'] ?? '0 ngày')
                  .toString();
              return Card(
                color: Colors.white,
                margin: const EdgeInsets.only(bottom: 10),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                child: ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Color(0xFFE0F7FA),
                    child: Icon(Icons.beach_access, color: Color(0xFF00ACBB)),
                  ),
                  title: Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
                  trailing: Text(bal,
                      style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF00ACBB))),
                ),
              );
            }),

          if (_accountBalances.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text('Chi tiết tài khoản theo kỳ',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            ..._accountBalances.map((m) {
              final ta = m['timeAccount'] as Map<String, dynamic>? ?? {};
              final typeName =
                  (ta['timeAccountType']?['externalName'] ?? 'Tài khoản phép')
                      .toString();
              final start = (ta['bookableStartDate'] ?? '').toString();
              final end = (ta['bookableEndDate'] ?? '').toString();
              final bals = m['balances'] as Map<String, dynamic>? ?? {};
              final avail =
                  (bals['available']?['formattedWithUnit'] ?? '0 ngày')
                      .toString();
              final taken =
                  (bals['taken']?['formattedWithUnit'] ?? '0 ngày').toString();
              final earned =
                  (bals['earned']?['formattedWithUnit'] ?? '0 ngày').toString();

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
                      Text(typeName,
                          style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF00ACBB))),
                      if (start.isNotEmpty)
                        Text('Kỳ: $start → $end',
                            style: const TextStyle(
                                fontSize: 12, color: Colors.black54)),
                      const SizedBox(height: 8),
                      _rowStat('Số dư khả dụng', avail, highlight: true),
                      _rowStat('Đã kiếm được', earned),
                      _rowStat('Đã nghỉ', taken),
                    ],
                  ),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  // ── TAB 3: TÀI KHOẢN ─────────────────────────────────────────────────────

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
                  'Assignment UUID: ${SapService().assignmentUuid ?? 'Chưa đồng bộ'}',
                  style: const TextStyle(fontSize: 11, color: Colors.black54),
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
                title: const Text('Làm mới dữ liệu SAP'),
                onTap: () {
                  setState(() => _tabIndex = 0);
                  _loadAllData();
                },
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.logout, color: Colors.red),
                title: const Text('Đăng xuất / Đổi tài khoản',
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
