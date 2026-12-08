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
    return {
      'email': prefs.getString('liteon_email') ?? '',
      'password': prefs.getString('liteon_password') ?? '',
    };
  }

  Future<void> clearCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('liteon_email');
    await prefs.remove('liteon_password');
    assignmentUuid = null;
    employeeId = null;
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
            headers: { 'Accept': 'application/json' }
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

  Future<void> resolveIdentityFromCurrentUrl(String url) async {
    final match = RegExp(r'/([A-F0-9]{32})(?:/|$|\?)', caseSensitive: false)
        .firstMatch(url);
    if (match != null) {
      assignmentUuid = match.group(1);
    }
    if (_bridge != null) {
      try {
        final res = await _bridge!.runJavaScriptReturningResult('''
          (function() {
            var h = window.location.href;
            var title = document.body ? document.body.innerText.slice(0, 500) : '';
            return JSON.stringify({ href: h, text: title });
          })()
        ''');
        var raw = res.toString();
        if (raw.startsWith('"') && raw.endsWith('"')) {
          raw = jsonDecode(raw) as String;
        }
        final data = jsonDecode(raw) as Map<String, dynamic>;
        final href = (data['href'] ?? '').toString();
        final m2 = RegExp(r'/([A-F0-9]{32})(?:/|$|\?)', caseSensitive: false)
            .firstMatch(href);
        if (m2 != null) assignmentUuid = m2.group(1);
      } catch (_) {}
    }
  }

  Future<List<dynamic>> fetchTimeSheetSummaries(String dateIso) async {
    if (assignmentUuid == null) return [];
    final data = await _jsGetJson(
        '/rest/timemanagement/attendance/v1/timeSheetSummaries?assignmentId=$assignmentUuid&\$at=$dateIso');
    if (data is List) return data;
    if (data is Map && data['d'] is List) return data['d'] as List;
    if (data is Map && data['results'] is List) return data['results'] as List;
    if (data is Map) return [data];
    return [];
  }

  Future<List<dynamic>> fetchTimeTypeBalances(String dateIso) async {
    if (assignmentUuid == null) return [];
    final data = await _jsGetJson(
        '/rest/timemanagement/absence/v1/timeTypeBalances?assignmentId=$assignmentUuid&\$at=$dateIso');
    if (data is List) return data;
    if (data is Map && data['value'] is List) return data['value'] as List;
    return [];
  }

  Future<List<dynamic>> fetchTimeAccountBalances(String dateIso) async {
    if (assignmentUuid == null) return [];
    final data = await _jsGetJson(
        '/rest/timemanagement/absence/v1/timeAccountBalances?assignmentId=$assignmentUuid&\$at=$dateIso');
    if (data is List) return data;
    if (data is Map && data['value'] is List) return data['value'] as List;
    return [];
  }

  Future<String?> fetchODataRaw(String odataPath) async {
    if (_bridge == null) return null;
    final res = await _bridge!.runJavaScriptReturningResult('''
      (async function() {
        try {
          var r = await fetch('$sfBase$odataPath', {
            method: 'GET',
            credentials: 'include',
            headers: { 'Accept': 'application/json' }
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
    return raw;
  }

  Future<Map<String, dynamic>?> fetchBatchAttendanceAndEvents(
      String startIso, String endIso) async {
    if (_bridge == null || assignmentUuid == null) return null;
    final empId = employeeId ?? assignmentUuid!;
    // Fetch CSRF token first, then POST $batch for AttendanceRecordingUi and ManageClockInClockOut
    final res = await _bridge!.runJavaScriptReturningResult('''
      (async function() {
        try {
          var metaRes = await fetch('$sfBase/odatav4/timemanagement/attendance/AttendanceRecordingUi.svc/v2/\$metadata', {
            method: 'GET',
            credentials: 'include',
            headers: { 'X-CSRF-Token': 'Fetch' }
          });
          var token = metaRes.headers.get('X-CSRF-Token') || '';

          var boundary = 'batch_liteon_123';
          var body = '--' + boundary + '\\r\\n' +
            'Content-Type: application/http\\r\\n' +
            'Content-Transfer-Encoding: binary\\r\\n\\r\\n' +
            'GET TimeSheets?\$filter=assignmentId eq \\'$empId\\' and startDate le $endIso and endDate ge $startIso HTTP/1.1\\r\\n' +
            'Accept: application/json\\r\\n\\r\\n' +
            '--' + boundary + '--\\r\\n';

          var r1 = await fetch('$sfBase/odatav4/timemanagement/attendance/AttendanceRecordingUi.svc/v2/\$batch', {
            method: 'POST',
            credentials: 'include',
            headers: {
              'Content-Type': 'multipart/mixed; boundary=' + boundary,
              'X-CSRF-Token': token
            },
            body: body
          });
          var t1 = await r1.text();

          var evBody = '--' + boundary + '\\r\\n' +
            'Content-Type: application/http\\r\\n' +
            'Content-Transfer-Encoding: binary\\r\\n\\r\\n' +
            'GET TimeEvents?\$filter=assignmentId eq \\'$empId\\' HTTP/1.1\\r\\n' +
            'Accept: application/json\\r\\n\\r\\n' +
            '--' + boundary + '--\\r\\n';

          var r2 = await fetch('$sfBase/odatav4/timemanagement/timeeventprocessing/ManageClockInClockOut.svc/v2/\$batch', {
            method: 'POST',
            credentials: 'include',
            headers: {
              'Content-Type': 'multipart/mixed; boundary=' + boundary,
              'X-CSRF-Token': token
            },
            body: evBody
          });
          var t2 = await r2.text();

          return JSON.stringify({ timesheetBatch: t1, eventsBatch: t2 });
        } catch (e) {
          return JSON.stringify({ error: String(e) });
        }
      })()
    ''');
    var raw = res.toString();
    if (raw.startsWith('"') && raw.endsWith('"')) {
      raw = jsonDecode(raw) as String;
    }
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }
}
