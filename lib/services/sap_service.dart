import 'dart:async';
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
  static const String mobileUserAgent =
      'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

  WebViewController? _bridge;
  String? assignmentUuid;
  String? employeeId;
  String employeeName = 'Nhân viên LITEON';

  int _reqSeq = 0;
  final Map<String, Completer<String>> _pendingCalls = {};

  void attachBridge(WebViewController controller) {
    _bridge = controller;
  }

  /// Receives async completion messages posted by JS via `SapBridge.postMessage(...)`.
  /// Required because Android Chromium `runJavaScriptReturningResult` returns `{}` for JS Promises.
  void onBridgeMessage(String message) {
    try {
      final decoded = jsonDecode(message);
      if (decoded is Map<String, dynamic>) {
        final reqId = decoded['id']?.toString();
        if (reqId != null && _pendingCalls.containsKey(reqId)) {
          final completer = _pendingCalls.remove(reqId)!;
          if (!completer.isCompleted) {
            completer.complete(message);
          }
        }
      }
    } catch (_) {}
  }

  /// Runs an async JS function body inside the WebView and awaits its resolved JSON payload.
  Future<Map<String, dynamic>?> _runAsyncJs(
    String asyncBody, {
    Duration timeout = const Duration(seconds: 22),
  }) async {
    if (_bridge == null) return null;
    final reqId = 'sap_${++_reqSeq}_${DateTime.now().millisecondsSinceEpoch}';
    final completer = Completer<String>();
    _pendingCalls[reqId] = completer;

    final script = '''
      (async function() {
        var __id = ${jsonEncode(reqId)};
        try {
          var __out = await (async function() {
            $asyncBody
          })();
          if (window.SapBridge) {
            window.SapBridge.postMessage(JSON.stringify({ id: __id, ok: true, data: __out }));
          }
        } catch (err) {
          if (window.SapBridge) {
            window.SapBridge.postMessage(JSON.stringify({ id: __id, ok: false, error: String(err) }));
          }
        }
      })();
    ''';

    try {
      await _bridge!.runJavaScript(script);
      final raw = await completer.future.timeout(timeout);
      final msg = jsonDecode(raw) as Map<String, dynamic>;
      if (msg['ok'] == true) {
        final data = msg['data'];
        if (data is Map<String, dynamic>) return data;
        return {'value': data};
      }
      return {'error': msg['error']?.toString() ?? 'JS error'};
    } catch (e) {
      _pendingCalls.remove(reqId);
      return null;
    }
  }

  /// Helper that runs a same-origin fetch inside the authenticated SAP WebView.
  Future<Map<String, dynamic>?> _jsFetchText(
    String path, {
    Map<String, String>? extraHeaders,
  }) async {
    final headersJson = jsonEncode({
      'Accept': 'application/json',
      'Accept-Language': 'vi-VN',
      'SuccessFactors-Accept-Language': 'vi_VN',
      ...?extraHeaders,
    });
    return _runAsyncJs('''
      var url = ${jsonEncode('$sfBase$path')};
      var r = await fetch(url, {
        method: 'GET',
        credentials: 'include',
        headers: $headersJson
      });
      var txt = await r.text();
      return { status: r.status, ok: r.ok, body: txt };
    ''');
  }

  Future<dynamic> _jsGetJson(String path) async {
    final res = await _jsFetchText(path);
    if (res == null || res['ok'] != true) return null;
    final raw = (res['body'] ?? '').toString().trim();
    if (raw.isEmpty) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveCredentials(String email, String password) async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = email.trim();
    await prefs.setString('liteon_email', trimmed);
    await prefs.setString('liteon_password', password);
    if (trimmed.contains('@')) {
      employeeId = trimmed.split('@').first;
    }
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
          return JSON.stringify({
            href: window.location.href || '',
            hash: window.location.hash || ''
          });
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

    if (assignmentUuid == null && employeeId != null) {
      final summaryInfo = await _jsGetJson(
          "/rest/timemanagement/attendance/v1/timeSheetSummaries?assignmentId=$employeeId");
      if (summaryInfo is Map) {
        final resObj = summaryInfo['x-sap-sf-resource'];
        if (resObj is Map) {
          final sel = resObj['actions']?['manageTimeSheet']?['intent']
              ?['params']?['selected_user'];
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

  Future<List<Map<String, dynamic>>> fetchTimeTypeBalances(
      String dateIso) async {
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

  Future<List<Map<String, dynamic>>> fetchTimeAccountBalances(
      String dateIso) async {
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

  /// Queries SAP OData v4 `AttendanceRecordingUi.svc/v2/TimeSheetSummary(...)` (expanded days,
  /// attendances, absences, plannedAttendanceSegments, valuationResults) and
  /// `ManageClockInClockOut.svc/v2/TimeEvents`, trying direct GET first and falling back
  /// automatically to OData v4 `$batch` multipart POST when SAP enforces `$batch`.
  Future<Map<String, dynamic>> fetchAttendanceAndClockEvents(
    String shiftDateIso,
    String weekStartIso,
    String weekEndNextDayIso,
  ) async {
    final empId = employeeId ?? assignmentUuid;
    if (_bridge == null || empId == null) {
      return {
        'odataSummary': null,
        'days': <Map<String, dynamic>>[],
        'valuationResults': <Map<String, dynamic>>[],
        'events': <Map<String, dynamic>>[],
        'unauthorized': false,
      };
    }

    const selectFields =
        'shiftDate,startDate,endDate,approvalStatusText,approvalStatusKey,'
        'assignmentId,plannedWorkingTimeHoursAndMinutes,'
        'recordedWorkingTimeHoursAndMinutes,userDisplayName';
    const expandFields =
        'valuationResults(\$select=timeTypeGroupName,value,previousValue,timeCategory,inHoursAndMinutes),'
        'days(\$expand=attendances(\$expand=attendanceType),absences,plannedAttendanceSegments)';

    final summaryRelUrl =
        "TimeSheetSummary(assignmentId='$empId',shiftDate=$shiftDateIso)"
        "?\$select=$selectFields&\$expand=$expandFields&sap-language=VI";

    final eventsFilter =
        "timestampLocal ge ${weekStartIso}T00:00:00Z and "
        "timestampLocal lt ${weekEndNextDayIso}T00:00:59Z and "
        "assignmentId eq '$empId'";
    final eventsRelUrl =
        "TimeEvents?\$filter=${eventsFilter.replaceAll(' ', '%20')}"
        "&\$expand=timeEventTypeNav&\$orderby=timestampLocal&sap-language=VI";

    final result = await _runAsyncJs('''
      var attBase = ${jsonEncode('$sfBase/odatav4/timemanagement/attendance/AttendanceRecordingUi.svc/v2/')};
      var cicoBase = ${jsonEncode('$sfBase/odatav4/timemanagement/timeeventprocessing/ManageClockInClockOut.svc/v2/')};
      var summaryRel = ${jsonEncode(summaryRelUrl)};
      var eventsRel = ${jsonEncode(eventsRelUrl)};

      function extractBatchResult(batchText) {
        if (!batchText) return { status: 0, json: null };
        var httpMatch = batchText.match(/HTTP\/1\.[01]\s+(\d{3})/);
        var innerStatus = httpMatch ? parseInt(httpMatch[1], 10) : 0;

        // Split by MIME multipart parts ("Content-Type: application/http") regardless of boundary string
        var parts = batchText.split(/Content-Type:\s*application\/http/i);
        for (var i = 1; i < parts.length; i++) {
          var p = parts[i];
          var pm = p.match(/HTTP\/1\.[01]\s+(\d{3})/);
          var pStatus = pm ? parseInt(pm[1], 10) : innerStatus;
          var braceIdx = p.indexOf('{');
          var lastBrace = p.lastIndexOf('}');
          if (braceIdx !== -1 && lastBrace > braceIdx) {
            var candidate = p.slice(braceIdx, lastBrace + 1);
            try {
              var parsed = JSON.parse(candidate);
              if (parsed && !parsed.error) {
                return { status: pStatus || 200, json: parsed };
              }
              if (parsed && parsed.error) {
                return { status: pStatus || 400, json: null, error: parsed.error };
              }
            } catch (_) {}
          }
          if (pStatus >= 400) {
            return { status: pStatus, json: null };
          }
        }
        return { status: innerStatus, json: null };
      }

      async function queryOData(serviceBase, relUrl) {
        var hdrs = {
          'Accept': 'application/json',
          'Accept-Language': 'vi-VN',
          'SuccessFactors-Accept-Language': 'vi_VN',
          'X-Requested-With': 'XMLHttpRequest'
        };
        var r = await fetch(serviceBase + relUrl, {
          method: 'GET',
          credentials: 'include',
          headers: hdrs
        });
        if (r.ok) {
          var txt = await r.text();
          try {
            return { status: r.status, json: JSON.parse(txt) };
          } catch (_) {}
        }
        if (r.status === 401) {
          return { status: 401, json: null };
        }
        if (r.status === 404) {
          var errTxt = await r.text().catch(function() { return ''; });
          if (errTxt.indexOf('Entity not found') !== -1) {
            return { status: 404, json: null };
          }
        }

        // Fallback: OData v4 \$batch POST (how SAPUI5 executes these exact queries)
        var metaRes = await fetch(serviceBase + '\$metadata?sap-language=VI', {
          method: 'GET',
          credentials: 'include',
          headers: {
            'X-CSRF-Token': 'Fetch',
            'X-Requested-With': 'XMLHttpRequest'
          }
        });
        if (metaRes.status === 401) {
          return { status: 401, json: null };
        }
        var csrf = metaRes.headers.get('X-CSRF-Token') || metaRes.headers.get('x-csrf-token') || '';
        var boundary = 'batch_liteon_' + Date.now();
        var batchBody =
          '--' + boundary + '\\r\\n' +
          'Content-Type: application/http\\r\\n' +
          'Content-Transfer-Encoding: binary\\r\\n\\r\\n' +
          'GET ' + relUrl + ' HTTP/1.1\\r\\n' +
          'Accept: application/json;odata.metadata=minimal;IEEE754Compatible=true\\r\\n' +
          'Accept-Language: vi-VN\\r\\n' +
          'SuccessFactors-Accept-Language: vi_VN\\r\\n\\r\\n' +
          '--' + boundary + '--\\r\\n';

        var batchHeaders = {
          'Content-Type': 'multipart/mixed;boundary=' + boundary,
          'Accept': 'multipart/mixed',
          'Accept-Language': 'vi-VN',
          'SuccessFactors-Accept-Language': 'vi_VN',
          'X-Requested-With': 'XMLHttpRequest'
        };
        if (csrf) batchHeaders['X-CSRF-Token'] = csrf;

        var bRes = await fetch(serviceBase + '\$batch', {
          method: 'POST',
          credentials: 'include',
          headers: batchHeaders,
          body: batchBody
        });
        if (bRes.status === 401) {
          return { status: 401, json: null };
        }
        var bText = await bRes.text();
        var parsedBatch = extractBatchResult(bText);
        return {
          status: parsedBatch.status || bRes.status,
          json: parsedBatch.json
        };
      }

      var sOut = await queryOData(attBase, summaryRel);
      var eOut = await queryOData(cicoBase, eventsRel);
      return {
        summaryStatus: sOut.status,
        summaryJson: sOut.json,
        eventsStatus: eOut.status,
        eventsJson: eOut.json
      };
    ''', timeout: const Duration(seconds: 25));

    if (result == null) {
      return {
        'odataSummary': null,
        'days': <Map<String, dynamic>>[],
        'valuationResults': <Map<String, dynamic>>[],
        'events': <Map<String, dynamic>>[],
        'unauthorized': false,
        'notFound': false,
      };
    }

    final unauthorized =
        result['summaryStatus'] == 401 || result['eventsStatus'] == 401;
    final notFound = result['summaryStatus'] == 404;

    Map<String, dynamic>? odataSummary;
    final rawSummary = result['summaryJson'];
    if (rawSummary is Map<String, dynamic>) {
      odataSummary = rawSummary;
      final disp = rawSummary['userDisplayName']?.toString().trim();
      if (disp != null && disp.isNotEmpty) {
        employeeName = disp;
      }
    }

    final days = (odataSummary?['days'] as List?)
            ?.whereType<Map<String, dynamic>>()
            .toList() ??
        <Map<String, dynamic>>[];

    final valuationResults = (odataSummary?['valuationResults'] as List?)
            ?.whereType<Map<String, dynamic>>()
            .toList() ??
        <Map<String, dynamic>>[];

    final rawEvents = result['eventsJson'];
    List<Map<String, dynamic>> events = [];
    if (rawEvents is Map && rawEvents['value'] is List) {
      events =
          (rawEvents['value'] as List).whereType<Map<String, dynamic>>().toList();
    }

    return {
      'odataSummary': odataSummary,
      'days': days,
      'valuationResults': valuationResults,
      'events': events,
      'unauthorized': unauthorized,
      'notFound': notFound,
    };
  }
}
