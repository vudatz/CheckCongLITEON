import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

class SapService {
  static final SapService _instance = SapService._internal();
  factory SapService() => _instance;
  SapService._internal();

  static const String ssoUrl =
      'https://ah6ndqtx5.accounts.ondemand.com/saml2/idp/sso?sp=https://www.successfactors.com/liteontech';
  static const String sfBase = 'https://performancemanager10.successfactors.com';

  WebViewController? _bridge;
  String? assignmentUuid;
  String? employeeId;
  String employeeName = 'Nhân viên LITEON';

  void attachBridge(WebViewController controller) {
    _bridge = controller;
  }

  Future<void> saveCredentials(String email, String password) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('liteon_email', email.trim());
    await prefs.setString('liteon_password', password);
  }

  Future<Map<String, String>> getSavedCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    final email = prefs.getString('liteon_email') ?? '';
    if (email.contains('@')) {
      employeeId = email.split('@').first;
    }
    return {
      'email': email,
      'password': prefs.getString('liteon_password') ?? '',
    };
  }

  Future<void> clearCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('liteon_email');
    await prefs.remove('liteon_password');
    assignmentUuid = null;
    employeeId = null;
    employeeName = 'Nhân viên LITEON';
    await WebViewCookieManager().clearCookies();
  }

  Future<dynamic> _jsGetJson(String path) async {
    if (_bridge == null) return null;
    final res = await _bridge!.runJavaScriptReturningResult('''
      (async function() {
        try {
          var r = await fetch('$sfBase$path', {
            method: 'GET',
            credentials: 'include',
            headers: {
              'Accept': 'application/json',
              'X-Requested-With': 'XMLHttpRequest'
            }
          });
          return await r.text();
        } catch (e) {
          return '';
        }
      })()
    ''');
    var raw = res.toString();
    if (raw.startsWith('"') && raw.endsWith('"')) {
      raw = jsonDecode(raw) as String;
    }
    if (raw.trim().isEmpty) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  Future<String?> resolveIdentity({String? hintUrl}) async {
    if (hintUrl != null) {
      final m = RegExp(r'/([A-F0-9]{32})(?:/|$|\?)', caseSensitive: false)
          .firstMatch(hintUrl);
      if (m != null) assignmentUuid = m.group(1);
    }
    if (_bridge == null) return assignmentUuid;

    try {
      final res = await _bridge!.runJavaScriptReturningResult('''
        (function() {
          var href = window.location.href || '';
          var hash = window.location.hash || '';
          return JSON.stringify({ href: href, hash: hash });
        })()
      ''');
      var raw = res.toString();
      if (raw.startsWith('"') && raw.endsWith('"')) {
        raw = jsonDecode(raw) as String;
      }
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final combined = '${map['href']} ${map['hash']}';
      final m = RegExp(r'/([A-F0-9]{32})(?:/|$|\?)', caseSensitive: false)
          .firstMatch(combined);
      if (m != null) assignmentUuid = m.group(1);
    } catch (_) {}

    // Fallback: resolve assignment UUID via AttendanceRecordingUi decodeAssignmentId or User API
    if (assignmentUuid == null && employeeId != null) {
      final summaryInfo = await _jsGetJson(
          "/rest/timemanagement/attendance/v1/timeSheetSummaries?assignmentId=$employeeId");
      if (summaryInfo is Map) {
        final resObj = summaryInfo['x-sap-sf-resource'];
        if (resObj is Map) {
          final sel = resObj['actions']?['manageTimeSheet']?['intent']?['params']?['selected_user'];
          if (sel is String && sel.length == 32) {
            assignmentUuid = sel;
          }
        }
      }
    }
    return assignmentUuid;
  }

  Future<Map<String, dynamic>?> fetchTimeSheetSummary(String dateIso) async {
    final id = assignmentUuid ?? employeeId;
    if (id == null) return null;
    final data = await _jsGetJson(
        '/rest/timemanagement/attendance/v1/timeSheetSummaries?assignmentId=$id&\$at=$dateIso');
    if (data is Map<String, dynamic>) return data;
    if (data is List && data.isNotEmpty && data.first is Map<String, dynamic>) {
      return data.first as Map<String, dynamic>;
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> fetchTimeTypeBalances(String dateIso) async {
    final id = assignmentUuid ?? employeeId;
    if (id == null) return [];
    final data = await _jsGetJson(
        '/rest/timemanagement/absence/v1/timeTypeBalances?assignmentId=$id&\$at=$dateIso');
    if (data is Map && data['value'] is List) {
      return (data['value'] as List).whereType<Map<String, dynamic>>().toList();
    }
    if (data is List) {
      return data.whereType<Map<String, dynamic>>().toList();
    }
    return [];
  }

  Future<List<Map<String, dynamic>>> fetchTimeAccountBalances(String dateIso) async {
    final id = assignmentUuid ?? employeeId;
    if (id == null) return [];
    final data = await _jsGetJson(
        '/rest/timemanagement/absence/v1/timeAccountBalances?assignmentId=$id&\$at=$dateIso');
    if (data is Map && data['value'] is List) {
      return (data['value'] as List).whereType<Map<String, dynamic>>().toList();
    }
    if (data is List) {
      return data.whereType<Map<String, dynamic>>().toList();
    }
    return [];
  }

  Future<Map<String, dynamic>> fetchAttendanceAndClockEvents(
      String startIso, String endIso) async {
    final id = assignmentUuid ?? employeeId;
    if (_bridge == null || id == null) {
      return {'days': [], 'events': [], 'absences': []};
    }

    final empId = employeeId ?? id;
    final res = await _bridge!.runJavaScriptReturningResult('''
      (async function() {
        try {
          var metaRes = await fetch('$sfBase/odatav4/timemanagement/attendance/AttendanceRecordingUi.svc/v2/\$metadata', {
            method: 'GET',
            credentials: 'include',
            headers: {
              'X-CSRF-Token': 'Fetch',
              'X-Requested-With': 'XMLHttpRequest'
            }
          });
          var token = metaRes.headers.get('X-CSRF-Token') || '';

          var headers = {
            'Accept': 'application/json',
            'X-Requested-With': 'XMLHttpRequest'
          };
          if (token) headers['X-CSRF-Token'] = token;

          // Query CalendarDays, Absence, and TimeEvents directly
          var dRes = await fetch("$sfBase/odatav4/timemanagement/attendance/AttendanceRecordingUi.svc/v2/CalendarDays?\$filter=assignmentId eq '$empId' and date ge $startIso and date le $endIso", {
            method: 'GET', credentials: 'include', headers: headers
          }).then(r => r.text()).catch(() => '');

          var aRes = await fetch("$sfBase/odatav4/timemanagement/attendance/AttendanceRecordingUi.svc/v2/Absence?\$filter=assignmentId eq '$empId' and startDate le $endIso and endDate ge $startIso", {
            method: 'GET', credentials: 'include', headers: headers
          }).then(r => r.text()).catch(() => '');

          var eRes = await fetch("$sfBase/odatav4/timemanagement/timeeventprocessing/ManageClockInClockOut.svc/v2/TimeEvents?\$filter=assignmentId eq '$empId' and eventDate ge $startIso and eventDate le $endIso", {
            method: 'GET', credentials: 'include', headers: headers
          }).then(r => r.text()).catch(() => '');

          return JSON.stringify({ days: dRes, absences: aRes, events: eRes });
        } catch (err) {
          return JSON.stringify({ error: String(err) });
        }
      })()
    ''');

    var raw = res.toString();
    if (raw.startsWith('"') && raw.endsWith('"')) {
      raw = jsonDecode(raw) as String;
    }

    List<Map<String, dynamic>> parseODataList(String? text) {
      if (text == null || text.trim().isEmpty) return [];
      try {
        final obj = jsonDecode(text);
        if (obj is Map && obj['value'] is List) {
          return (obj['value'] as List).whereType<Map<String, dynamic>>().toList();
        }
      } catch (_) {}
      return [];
    }

    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return {
        'days': parseODataList(decoded['days']?.toString()),
        'absences': parseODataList(decoded['absences']?.toString()),
        'events': parseODataList(decoded['events']?.toString()),
      };
    } catch (_) {
      return {'days': [], 'events': [], 'absences': []};
    }
  }

  /// Extracts rendered weekly/daily text from SAP UI5 /sf/timesheet DOM as a reliable backup
  Future<List<String>> scrapeRenderedTimesheetLines() async {
    if (_bridge == null) return [];
    try {
      final res = await _bridge!.runJavaScriptReturningResult('''
        (function() {
          var txt = document.body ? document.body.innerText : '';
          var lines = txt.split('\\n').map(s => s.trim()).filter(s => s.length > 0);
          return JSON.stringify(lines.slice(0, 120));
        })()
      ''');
      var raw = res.toString();
      if (raw.startsWith('"') && raw.endsWith('"')) {
        raw = jsonDecode(raw) as String;
      }
      final list = jsonDecode(raw) as List<dynamic>;
      return list.map((e) => e.toString()).toList();
    } catch (_) {
      return [];
    }
  }
}
