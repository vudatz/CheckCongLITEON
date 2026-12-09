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
  bool _notFoundPeriod = false;
  String? _errorMsg;

  Map<String, dynamic>? _restSummary;
  Map<String, dynamic>? _odataSummary;
  List<Map<String, dynamic>> _typeBalances = [];
  List<Map<String, dynamic>> _accountBalances = [];
  List<Map<String, dynamic>> _days = [];
  List<Map<String, dynamic>> _valuationResults = [];
  List<Map<String, dynamic>> _events = [];

  late final WebViewController _bridgeController;
  bool _initialLoaded = false;
  bool _retryingSso = false;

  @override
  void initState() {
    super.initState();
    SapService().getSavedCredentials();
    _initHiddenBridge();
  }

  void _initHiddenBridge() {
    _bridgeController = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(SapService.mobileUserAgent)
      ..addJavaScriptChannel(
        'SapBridge',
        onMessageReceived: (msg) => SapService().onBridgeMessage(msg.message),
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (url) async {
            if (!mounted) return;

            // If session expired and redirected back to IAS SSO, auto-fill credentials silently
            if (url.contains('accounts.ondemand.com')) {
              final creds = await SapService().getSavedCredentials();
              final email = creds['email'] ?? '';
              final pass = creds['password'] ?? '';
              if (email.isNotEmpty && pass.isNotEmpty) {
                final emailJs = "'${email.replaceAll("'", "\\'")}'";
                final passJs = "'${pass.replaceAll("'", "\\'")}'";
                await _bridgeController.runJavaScript('''
                  (function() {
                    function setNativeValue(el, val) {
                      var setter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value').set;
                      setter.call(el, val);
                      el.dispatchEvent(new Event('input', { bubbles: true }));
                      el.dispatchEvent(new Event('change', { bubbles: true }));
                    }
                    var u = document.querySelector('#j_username, input[name="j_username"], input[type="email"]');
                    var p = document.querySelector('#j_password, input[name="j_password"], input[type="password"]');
                    if (u && !u.disabled && u.offsetParent !== null) setNativeValue(u, $emailJs);
                    if (p && !p.disabled && p.offsetParent !== null) setNativeValue(p, $passJs);
                    var btn = document.querySelector('#logOnFormSubmit, button[type="submit"], input[type="submit"]');
                    if (btn) setTimeout(function() { btn.click(); }, 250);
                  })();
                ''');
              }
              return;
            }

            if (url.contains('successfactors.com')) {
              SapService().attachBridge(_bridgeController);
              if (!url.contains('/sf/timesheet') && !_initialLoaded) {
                await _bridgeController
                    .loadRequest(Uri.parse('${SapService.sfBase}/sf/timesheet'));
                return;
              }
              if (!_initialLoaded) {
                _initialLoaded = true;
                for (int i = 0; i < 16; i++) {
                  await Future.delayed(const Duration(milliseconds: 450));
                  if (!mounted) return;
                  await SapService().resolveIdentity(hintUrl: url);
                  if (SapService().assignmentUuid != null) break;
                }
                _retryingSso = false;
                await _loadAllData();
              }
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
      _notFoundPeriod = false;
      _errorMsg = null;
    });

    await SapService().getSavedCredentials();
    await SapService().resolveIdentity();

    final dateIso = DateFormat('yyyy-MM-dd').format(_selectedDate);
    final todayIso = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final weekStart =
        _selectedDate.subtract(Duration(days: _selectedDate.weekday - 1));
    final weekEndNextDay = weekStart.add(const Duration(days: 7));
    final startIso = DateFormat('yyyy-MM-dd').format(weekStart);
    final endNextDayIso = DateFormat('yyyy-MM-dd').format(weekEndNextDay);

    final results = await Future.wait([
      SapService().fetchTimeSheetSummary(dateIso),
      SapService().fetchTimeTypeBalances(todayIso),
      SapService().fetchTimeAccountBalances(todayIso),
      SapService()
          .fetchAttendanceAndClockEvents(dateIso, startIso, endNextDayIso),
    ]);

    if (!mounted) return;

    final restSummary = results[0] as Map<String, dynamic>?;
    final types = results[1] as List<Map<String, dynamic>>;
    final accounts = results[2] as List<Map<String, dynamic>>;
    final odata = results[3] as Map<String, dynamic>;

    if (odata['unauthorized'] == true && !_retryingSso) {
      _retryingSso = true;
      _initialLoaded = false;
      await _bridgeController.loadRequest(Uri.parse(SapService.ssoUrl));
      return;
    }

    setState(() {
      _restSummary = restSummary;
      _typeBalances = types;
      _accountBalances = accounts;
      _odataSummary = odata['odataSummary'] as Map<String, dynamic>?;
      _days = (odata['days'] as List?)?.cast<Map<String, dynamic>>() ?? [];
      _valuationResults = (odata['valuationResults'] as List?)
              ?.cast<Map<String, dynamic>>() ??
          [];
      _events = (odata['events'] as List?)?.cast<Map<String, dynamic>>() ?? [];
      _loading = false;
      _notFoundPeriod = odata['notFound'] == true &&
          _odataSummary == null &&
          _restSummary == null;

      if (_restSummary == null &&
          _odataSummary == null &&
          _days.isEmpty &&
          !_notFoundPeriod) {
        _errorMsg =
            'Không tải được dữ liệu SAP. Kéo xuống để thử lại hoặc đăng nhập lại.';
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

  // ── FORMATTING HELPERS ──────────────────────────────────────────────────

  String _formatMinutes(dynamic raw) {
    if (raw == null) return '0 giờ 00 phút';
    final mins = raw is num ? raw.round() : int.tryParse(raw.toString()) ?? 0;
    final h = mins ~/ 60;
    final m = (mins % 60).abs();
    return '$h giờ ${m.toString().padLeft(2, '0')} phút';
  }

  String _formatHhMmDuration(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '—';
    final s = raw.trim();
    final m = RegExp(r'^(-?\d+):(\d{2})').firstMatch(s);
    if (m != null) {
      return '${m.group(1)} giờ ${m.group(2)} phút';
    }
    return s;
  }

  String _shortTime(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    final m = RegExp(r'(\d{2}:\d{2})').firstMatch(raw);
    return m?.group(1) ?? raw;
  }

  /// Parses `timestampLocal` WITHOUT `.toLocal()` shift because SAP's `timestampLocal`
  /// already stores the employee's local wall-clock time.
  Map<String, String> _parseTimestampLocal(String raw) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})')
        .firstMatch(raw.trim());
    if (m != null) {
      final y = m.group(1)!;
      final mo = m.group(2)!;
      final d = m.group(3)!;
      final hh = m.group(4)!;
      final mm = m.group(5)!;
      return {
        'dateIso': '$y-$mo-$d',
        'displayDate': '$d/$mo/$y',
        'timeHm': '$hh:$mm',
      };
    }
    return {'dateIso': '', 'displayDate': raw, 'timeHm': ''};
  }

  String _weekdayLabelVi(String shiftDate) {
    final dt = DateTime.tryParse(shiftDate);
    if (dt == null) return shiftDate;
    const names = {
      1: 'Thứ Hai',
      2: 'Thứ Ba',
      3: 'Thứ Tư',
      4: 'Thứ Năm',
      5: 'Thứ Sáu',
      6: 'Thứ Bảy',
      7: 'Chủ Nhật',
    };
    final todayIso = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final dStr = DateFormat('dd/MM').format(dt);
    final suffix = shiftDate == todayIso ? ' (Hôm nay)' : '';
    return '${names[dt.weekday] ?? ''}, $dStr$suffix';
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
          // Attached non-zero hidden WebView behind the opaque Material surface
          // so Android Chromium always executes UI5 & JS fetch cleanly.
          Positioned.fill(
            child: IgnorePointer(
              child: WebViewWidget(controller: _bridgeController),
            ),
          ),
          Positioned.fill(
            child: Container(
              color: const Color(0xFFF4F7F9),
              child: _tabIndex == 0
                  ? _buildTimesheetTab()
                  : _tabIndex == 1
                      ? _buildLeaveBalanceTab()
                      : _buildAccountTab(),
            ),
          ),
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
    final selDate = DateTime(
        _selectedDate.year, _selectedDate.month, _selectedDate.day);
    final weekStart =
        selDate.subtract(Duration(days: selDate.weekday - 1));
    final weekEnd = weekStart.add(const Duration(days: 6));
    final fmt = DateFormat('dd/MM/yyyy');

    final curStartRaw =
        (_odataSummary?['startDate'] ?? _restSummary?['startDate'])?.toString();
    final curEndRaw =
        (_odataSummary?['endDate'] ?? _restSummary?['endDate'])?.toString();
    final curStart =
        curStartRaw != null ? DateTime.tryParse(curStartRaw) : null;
    final curEnd = curEndRaw != null ? DateTime.tryParse(curEndRaw) : null;

    final headerStart = curStart ?? weekStart;
    final headerEnd = curEnd ?? weekEnd;

    final now = DateTime.now();
    final nowDate = DateTime(now.year, now.month, now.day);
    final isCurrentPeriod = !nowDate.isBefore(headerStart) &&
        !nowDate.isAfter(headerEnd);

    return RefreshIndicator(
      onRefresh: _loadAllData,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Week / Timesheet Period selector (follows SAP startDate - 1 / endDate + 1 rules)
          Card(
            color: Colors.white,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left,
                        color: Color(0xFF00ACBB)),
                    tooltip: 'Tuần trước',
                    onPressed: _loading
                        ? null
                        : () {
                            final nextTarget = curStart != null
                                ? curStart.subtract(const Duration(days: 1))
                                : weekStart.subtract(const Duration(days: 1));
                            setState(() => _selectedDate = nextTarget);
                            _loadAllData();
                          },
                  ),
                  Column(
                    children: [
                      const Text('KỲ CHẤM CÔNG',
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF00ACBB))),
                      Text(
                        '${fmt.format(headerStart)} – ${fmt.format(headerEnd)}',
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.bold),
                      ),
                      if (!isCurrentPeriod)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: InkWell(
                            onTap: _loading
                                ? null
                                : () {
                                    setState(
                                        () => _selectedDate = DateTime.now());
                                    _loadAllData();
                                  },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 3),
                              decoration: BoxDecoration(
                                color:
                                    const Color(0xFF00ACBB).withOpacity(0.12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Text(
                                'Về tuần hiện tại',
                                style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF00838F)),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right,
                        color: Color(0xFF00ACBB)),
                    tooltip: 'Tuần sau',
                    onPressed: _loading
                        ? null
                        : () {
                            final selDay = DateTime(_selectedDate.year,
                                _selectedDate.month, _selectedDate.day);
                            final DateTime nextTarget;
                            if (curEnd != null) {
                              nextTarget = curEnd.add(const Duration(days: 1));
                            } else if (selDay.isBefore(weekEnd)) {
                              nextTarget = weekEnd;
                            } else {
                              nextTarget =
                                  weekEnd.add(const Duration(days: 1));
                            }
                            setState(() => _selectedDate = nextTarget);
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

            if (_notFoundPeriod)
              Card(
                color: const Color(0xFFFFF8E1),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.info_outline, color: Colors.orange),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Không có bảng công cho khoảng thời gian này',
                              style: TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 14),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'SAP trả về chưa có bảng công tại ngày ${fmt.format(_selectedDate)} (có thể nằm trước ngày bắt đầu hiệu lực chấm công của tài khoản).',
                        style: const TextStyle(
                            fontSize: 13, color: Colors.black87),
                      ),
                    ],
                  ),
                ),
              ),

            if (_odataSummary != null || _restSummary != null)
              _buildSummaryCard(),

            if (_valuationResults.any((v) =>
                (v['inHoursAndMinutes'] ?? '').toString().trim().isNotEmpty)) ...[
              const SizedBox(height: 14),
              const Text('Tổng kết thực tế',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Card(
                color: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    children: _valuationResults
                        .where((v) =>
                            (v['inHoursAndMinutes'] ?? '')
                                .toString()
                                .trim()
                                .isNotEmpty)
                        .map((v) {
                      final name =
                          (v['timeTypeGroupName'] ?? 'Khoản công').toString();
                      final valText = _formatHhMmDuration(
                          v['inHoursAndMinutes']?.toString());
                      return _rowStat(name, valText,
                          highlight: name.toLowerCase().contains('tăng ca'));
                    }).toList(),
                  ),
                ),
              ),
            ],

            if (!_notFoundPeriod || _events.isNotEmpty) ...[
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
                ..._events.map(_buildEventCard),
            ],

            if (_days.isNotEmpty) ...[
              const SizedBox(height: 14),
              const Text('Chi tiết công từng ngày',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              ...([..._days]..sort((a, b) => (a['shiftDate'] ?? '')
                    .toString()
                    .compareTo((b['shiftDate'] ?? '').toString())))
                  .map(_buildDayCard),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildSummaryCard() {
    final o = _odataSummary ?? {};
    final r = _restSummary ?? {};

    final startRaw = (o['startDate'] ?? r['startDate'] ?? '').toString();
    final endRaw = (o['endDate'] ?? r['endDate'] ?? '').toString();
    final headerRange = startRaw.isNotEmpty
        ? '${_formatDateShort(startRaw)} → ${_formatDateShort(endRaw)}'
        : 'Tuần hiện tại';

    final statusName = (o['approvalStatusText'] ??
            r['status']?['formattedName'] ??
            '—')
        .toString();

    final oPlanned = o['plannedWorkingTimeHoursAndMinutes']?.toString();
    final rPlanned = r['plannedTime']?['formattedWithUnit']?.toString();
    final planned = (oPlanned != null && oPlanned.isNotEmpty)
        ? _formatHhMmDuration(oPlanned)
        : (rPlanned ?? '—');

    final oRecorded = o['recordedWorkingTimeHoursAndMinutes']?.toString();
    final rRecorded = r['recordedTime']?['formattedWithUnit']?.toString();
    final recorded = (oRecorded != null && oRecorded.isNotEmpty)
        ? _formatHhMmDuration(oRecorded)
        : (rRecorded ?? '—');

    final overtime = r['recordedOvertime']?['formattedWithUnit']?.toString();
    final missingDays =
        r['workingDaysWithoutRecordingUntilAtDate']?['formattedWithUnit']?.toString();
    final diff = r['differencePlannedAndRecordedTimeUntilAtDate']
            ?['formattedWithUnit']
        ?.toString();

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
                  headerRange,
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
            if (overtime != null) _rowStat('Tăng ca đã ghi', overtime),
            if (missingDays != null)
              _rowStat('Ngày chưa có công', missingDays),
            if (diff != null) _rowStat('Chênh lệch tới ngày xem', diff),
          ],
        ),
      ),
    );
  }

  String _formatDateShort(String iso) {
    final dt = DateTime.tryParse(iso);
    if (dt == null) return iso;
    return DateFormat('dd/MM/yyyy').format(dt);
  }

  Widget _buildEventCard(Map<String, dynamic> ev) {
    final tsRaw = (ev['timestampLocal'] ?? '').toString();
    final parsed = _parseTimestampLocal(tsRaw);
    final nav = ev['timeEventTypeNav'] as Map<String, dynamic>?;
    final typeName = (nav?['name'] ??
            nav?['description'] ??
            nav?['event'] ??
            ev['timeEventTypeCode'] ??
            'Quẹt thẻ')
        .toString();
    final lower = typeName.toLowerCase();
    final isIn = lower.contains('in') ||
        lower.contains('vào') ||
        ev['timeEventTypeCode'] == 'P10' ||
        ev['timeEventTypeCode'] == 'C10';
    final status = (ev['approvalStatusStr'] ?? ev['pairingStatusStr'] ?? '')
        .toString();

    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor:
              isIn ? const Color(0xFFE0F7FA) : const Color(0xFFFFF3E0),
          child: Icon(
            isIn ? Icons.login_rounded : Icons.logout_rounded,
            color: isIn ? const Color(0xFF00ACBB) : Colors.deepOrange,
          ),
        ),
        title: Text(typeName, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(
          status.isNotEmpty
              ? '${parsed['displayDate']} • ${parsed['timeHm']} • $status'
              : '${parsed['displayDate']} • ${parsed['timeHm']}',
        ),
        trailing: Text(
          parsed['timeHm'] ?? '',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: isIn ? const Color(0xFF00ACBB) : Colors.deepOrange,
          ),
        ),
      ),
    );
  }

  Widget _buildDayCard(Map<String, dynamic> d) {
    final shiftDate = (d['shiftDate'] ?? '').toString();
    final summary = d['summary'] as Map<String, dynamic>? ?? {};
    final plannedMins = summary['plannedWorkingTimeInMinutes'];
    final recordedMins = summary['recordedWorkingTimeInMinutes'];
    final recordedNum = recordedMins is num ? recordedMins : 0;
    final dayModel = summary['dayModelExternalName']?.toString();

    final attendances = (d['attendances'] as List?)
            ?.whereType<Map<String, dynamic>>()
            .toList() ??
        [];
    final absences = (d['absences'] as List?)
            ?.whereType<Map<String, dynamic>>()
            .toList() ??
        [];
    final segments = (d['plannedAttendanceSegments'] as List?)
            ?.whereType<Map<String, dynamic>>()
            .toList() ??
        [];

    final dayEvents = _events.where((ev) {
      final p = _parseTimestampLocal((ev['timestampLocal'] ?? '').toString());
      return p['dateIso'] == shiftDate;
    }).toList();

    final shiftRangeParts = segments
        .where((s) => s['category'] != 'BREAK')
        .map((s) =>
            '${_shortTime(s['startTime']?.toString())} - ${_shortTime(s['endTime']?.toString())}')
        .toList();

    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    _weekdayLabelVi(shiftDate),
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: recordedNum > 0
                        ? const Color(0xFF00ACBB).withOpacity(0.14)
                        : Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _formatMinutes(recordedMins),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: recordedNum > 0
                          ? const Color(0xFF00838F)
                          : Colors.black54,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Kế hoạch: ${_formatMinutes(plannedMins)}'
              '${dayModel != null && dayModel.isNotEmpty ? ' • $dayModel' : ''}'
              '${shiftRangeParts.isNotEmpty ? ' (${shiftRangeParts.join(', ')})' : ''}',
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
            if (dayEvents.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: dayEvents.map((ev) {
                  final parsed = _parseTimestampLocal(
                      (ev['timestampLocal'] ?? '').toString());
                  final nav = ev['timeEventTypeNav'] as Map<String, dynamic>?;
                  final lbl =
                      (nav?['name'] ?? ev['timeEventTypeCode'] ?? 'Quẹt thẻ')
                          .toString();
                  return Chip(
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                    backgroundColor: const Color(0xFFE0F7FA),
                    label: Text('$lbl: ${parsed['timeHm'] ?? ''}',
                        style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF00838F))),
                  );
                }).toList(),
              ),
            ],
            if (attendances.isNotEmpty) ...[
              const SizedBox(height: 8),
              ...attendances.map((att) {
                final attNav = att['attendanceType'] as Map<String, dynamic>?;
                final label = (att['attendanceTypeName'] ??
                        attNav?['name'] ??
                        'Thời gian làm việc')
                    .toString();
                final startT = _shortTime(att['startTime']?.toString());
                final endT = _shortTime(att['endTime']?.toString());
                return Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Row(
                    children: [
                      const Icon(Icons.schedule,
                          size: 14, color: Color(0xFF00ACBB)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '$label: $startT - $endT',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
            if (absences.isNotEmpty) ...[
              const SizedBox(height: 6),
              ...absences.map((ab) {
                final label = (ab['absenceTypeName'] ?? 'Nghỉ phép').toString();
                final startT = _shortTime(ab['startTime']?.toString());
                final endT = _shortTime(ab['endTime']?.toString());
                final st = (ab['approvalStatusText'] ?? '').toString();
                return Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Row(
                    children: [
                      const Icon(Icons.event_busy,
                          size: 14, color: Colors.orange),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '$label${startT.isNotEmpty ? ': $startT - $endT' : ''}${st.isNotEmpty ? ' ($st)' : ''}',
                          style: const TextStyle(
                              fontSize: 12, color: Colors.deepOrange),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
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
          Flexible(
            child: Text(label,
                style: const TextStyle(fontSize: 13, color: Colors.black54)),
          ),
          const SizedBox(width: 10),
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
              final bal =
                  (m['balance']?['formattedWithUnit'] ?? '0 ngày').toString();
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
                  title: Text(name,
                      style: const TextStyle(fontWeight: FontWeight.bold)),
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
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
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
                  SapService().employeeName,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                Text(
                  'Mã nhân viên: ${SapService().employeeId ?? 'Chưa rõ'}',
                  style: const TextStyle(fontSize: 14, color: Colors.black87),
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
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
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
