import 'dart:async';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../services/sap_service.dart';
import 'home_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  bool _obscure = true;
  bool _isLoggingIn = false;
  bool _autoMode = false;
  String _statusText = '';
  String? _errorMsg;

  WebViewController? _ssoController;
  bool _submittedSso = false;
  bool _completed = false;
  bool _navigatedToTimesheet = false;
  bool _showManualWebView = false;

  @override
  void initState() {
    super.initState();
    _checkSavedAndAutoLogin();
  }

  Future<void> _checkSavedAndAutoLogin() async {
    final creds = await SapService().getSavedCredentials();
    if (!mounted) return;
    if (creds['email']!.isNotEmpty && creds['password']!.isNotEmpty) {
      _emailCtrl.text = creds['email']!;
      _passCtrl.text = creds['password']!;
      setState(() => _autoMode = true);
      _startSsoLogin();
    }
  }

  void _startSsoLogin() {
    final email = _emailCtrl.text.trim();
    final pass = _passCtrl.text;
    if (email.isEmpty || pass.isEmpty) {
      setState(() {
        _autoMode = false;
        _errorMsg = 'Vui lòng nhập đầy đủ Email và Mật khẩu SAP.';
      });
      return;
    }

    if (email.contains('@')) {
      SapService().employeeId = email.split('@').first;
    }

    setState(() {
      _isLoggingIn = true;
      _errorMsg = null;
      _statusText = 'Đang kết nối SAP SSO LITEON...';
      _submittedSso = false;
      _completed = false;
      _navigatedToTimesheet = false;
      _showManualWebView = false;
    });

    late final WebViewController ctrl;
    ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(
          'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36')
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (url) async {
            if (_completed || !mounted) return;

            // Step 1: SAP IAS SSO login page
            if (url.contains('accounts.ondemand.com')) {
              setState(() => _statusText = 'Đang tự động đăng nhập tài khoản...');
              final safeEmail = email.replaceAll("'", "\\'");
              final safePass = pass.replaceAll("'", "\\'");

              await Future.delayed(const Duration(milliseconds: 350));
              await ctrl.runJavaScript('''
                (function() {
                  function setNativeValue(el, val) {
                    var setter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value').set;
                    setter.call(el, val);
                    el.dispatchEvent(new Event('input', { bubbles: true }));
                    el.dispatchEvent(new Event('change', { bubbles: true }));
                  }
                  var u = document.querySelector('#j_username, input[name="j_username"], input[type="email"], input[id*="userid"]');
                  var p = document.querySelector('#j_password, input[name="j_password"], input[type="password"]');
                  if (u && !u.disabled && u.offsetParent !== null) {
                    setNativeValue(u, '$safeEmail');
                  }
                  if (p && !p.disabled && p.offsetParent !== null) {
                    setNativeValue(p, '$safePass');
                  }
                  var btn = document.querySelector('#logOnFormSubmit, button[type="submit"], input[type="submit"]');
                  if (btn && ((u && u.value) || (p && p.value))) {
                    setTimeout(function() { btn.click(); }, 250);
                  }
                })();
              ''');

              if (!_submittedSso) {
                _submittedSso = true;
                Future.delayed(const Duration(seconds: 2), () {
                  if (!mounted || _completed) return;
                  ctrl.runJavaScript('''
                    (function() {
                      var p = document.querySelector('#j_password, input[name="j_password"], input[type="password"]');
                      if (p && p.offsetParent !== null && !p.value) {
                        var setter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value').set;
                        setter.call(p, '$safePass');
                        p.dispatchEvent(new Event('input', { bubbles: true }));
                        var btn = document.querySelector('#logOnFormSubmit, button[type="submit"]');
                        if (btn) setTimeout(function() { btn.click(); }, 200);
                      }
                    })();
                  ''');
                });
              }

              Future.delayed(const Duration(seconds: 12), () {
                if (mounted && !_completed && _isLoggingIn && !_navigatedToTimesheet) {
                  setState(() {
                    _autoMode = false;
                    _showManualWebView = true;
                    _statusText = 'Vui lòng kiểm tra thông tin đăng nhập SAP:';
                  });
                }
              });
            }

            // Step 2: Landed on SuccessFactors -> load /sf/timesheet to resolve assignmentUuid
            if (url.contains('successfactors.com')) {
              if (!_navigatedToTimesheet && !url.contains('/sf/timesheet')) {
                _navigatedToTimesheet = true;
                setState(() => _statusText = 'Đăng nhập thành công! Đang lấy dữ liệu công...');
                await ctrl.loadRequest(Uri.parse('${SapService.sfBase}/sf/timesheet'));
                return;
              }

              SapService().attachBridge(ctrl);
              // Wait up to 12 seconds for SAP UI5 hash #/timerecords/<UUID>/...
              for (int i = 0; i < 24; i++) {
                await Future.delayed(const Duration(milliseconds: 500));
                if (!mounted || _completed) return;
                await SapService().resolveIdentity(hintUrl: url);
                if (SapService().assignmentUuid != null) break;
              }

              _completed = true;
              await SapService().saveCredentials(email, pass);

              if (!mounted) return;
              Navigator.of(context).pushReplacement(
                MaterialPageRoute(builder: (_) => const HomeScreen()),
              );
            }
          },
        ),
      )
      ..loadRequest(Uri.parse(SapService.ssoUrl));

    setState(() => _ssoController = ctrl);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          if (_ssoController != null && !_showManualWebView)
            Offstage(
              offstage: true,
              child: SizedBox(
                width: 400,
                height: 700,
                child: WebViewWidget(controller: _ssoController!),
              ),
            ),

          if (_showManualWebView && _ssoController != null)
            SafeArea(
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    color: const Color(0xFF00ACBB),
                    child: Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.close, color: Colors.white),
                          onPressed: () => setState(() {
                            _isLoggingIn = false;
                            _showManualWebView = false;
                            _ssoController = null;
                          }),
                        ),
                        Expanded(
                          child: Text(_statusText,
                              style: const TextStyle(color: Colors.white, fontSize: 13)),
                        ),
                      ],
                    ),
                  ),
                  Expanded(child: WebViewWidget(controller: _ssoController!)),
                ],
              ),
            )
          else if (_autoMode)
            // Clean Auto-Login screen on subsequent launches
            SafeArea(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'LITEON',
                        style: TextStyle(
                          color: Color(0xFF00ACBB),
                          fontSize: 38,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 3,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'CHECK CÔNG • SUCCESSFACTORS',
                        style: TextStyle(
                          color: Color(0xFF64748B),
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 36),
                      const CircularProgressIndicator(color: Color(0xFF00ACBB)),
                      const SizedBox(height: 18),
                      Text(
                        _statusText.isEmpty ? 'Đang tự động đăng nhập...' : _statusText,
                        style: const TextStyle(fontSize: 14, color: Color(0xFF334155)),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 24),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            _autoMode = false;
                            _isLoggingIn = false;
                            _ssoController = null;
                          });
                        },
                        child: const Text('Đổi tài khoản khác'),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF00ACBB).withOpacity(0.15),
                              blurRadius: 16,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: const Column(
                          children: [
                            Text(
                              'LITEON',
                              style: TextStyle(
                                color: Color(0xFF00ACBB),
                                fontSize: 34,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 2.5,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'CHECK CÔNG • SUCCESSFACTORS',
                              style: TextStyle(
                                color: Color(0xFF475569),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 1.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 28),
                      Card(
                        elevation: 2,
                        color: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(22),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Text(
                                'Đăng nhập lần đầu',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF0F172A),
                                ),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 4),
                              const Text(
                                'Chỉ cần nhập 1 lần, các lần sau app tự đăng nhập',
                                style: TextStyle(fontSize: 12, color: Colors.black54),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 18),
                              TextField(
                                controller: _emailCtrl,
                                keyboardType: TextInputType.emailAddress,
                                decoration: InputDecoration(
                                  labelText: 'Email / Mã nhân viên',
                                  hintText: 'VD: 32532776@dl.liteon.com',
                                  prefixIcon: const Icon(Icons.badge_outlined,
                                      color: Color(0xFF00ACBB)),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),
                              TextField(
                                controller: _passCtrl,
                                obscureText: _obscure,
                                decoration: InputDecoration(
                                  labelText: 'Mật khẩu',
                                  prefixIcon: const Icon(Icons.lock_outline,
                                      color: Color(0xFF00ACBB)),
                                  suffixIcon: IconButton(
                                    icon: Icon(_obscure
                                        ? Icons.visibility_off
                                        : Icons.visibility),
                                    onPressed: () =>
                                        setState(() => _obscure = !_obscure),
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                              ),
                              if (_errorMsg != null) ...[
                                const SizedBox(height: 10),
                                Text(_errorMsg!,
                                    style: const TextStyle(
                                        color: Colors.red, fontSize: 13)),
                              ],
                              if (_isLoggingIn) ...[
                                const SizedBox(height: 12),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Color(0xFF00ACBB)),
                                    ),
                                    const SizedBox(width: 10),
                                    Flexible(
                                      child: Text(_statusText,
                                          style: const TextStyle(
                                              fontSize: 12,
                                              color: Color(0xFF00ACBB))),
                                    ),
                                  ],
                                ),
                              ],
                              const SizedBox(height: 18),
                              ElevatedButton(
                                onPressed: _isLoggingIn ? null : _startSsoLogin,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF00ACBB),
                                  foregroundColor: Colors.white,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 15),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                child: const Text(
                                  'ĐĂNG NHẬP & LƯU TÀI KHOẢN',
                                  style: TextStyle(
                                      fontSize: 14, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
