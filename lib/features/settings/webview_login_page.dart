// 通用 WebView 登录页面
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../core/services/cookie_service.dart';
import '../../core/utils/app_logger.dart';
import '../../shared/i18n/app_localizations.dart';

class WebViewLoginPage extends StatefulWidget {
  final String title;
  final String loginUrl;
  final String domain;
  final String? successUrl;
  final List<String>? requiredCookies;
  final String? userAgent;

  const WebViewLoginPage({
    super.key,
    required this.title,
    required this.loginUrl,
    required this.domain,
    this.successUrl,
    this.requiredCookies,
    this.userAgent,
  });

  @override
  State<WebViewLoginPage> createState() => _WebViewLoginPageState();
}

enum _StatusPresentation { info, retry, error }

class _WebViewLoginPageState extends State<WebViewLoginPage> {
  WebViewController? _controller;
  final CookieService _cookieService = CookieService();
  bool _isLoading = true;
  String Function(AppLocalizations) _statusMessage = (loc) => loc.loading;
  _StatusPresentation _statusPresentation = _StatusPresentation.info;
  bool _loginDetected = false;

  @override
  void initState() {
    super.initState();
    // 确保每次打开页面时都是全新状态
    _loginDetected = false;
    _isLoading = true;
    _setStatus((loc) => loc.loginClearingCookies);
    _clearWebViewCookiesAndInit();
  }

  void _setStatus(
    String Function(AppLocalizations) message, [
    _StatusPresentation presentation = _StatusPresentation.info,
  ]) {
    _statusMessage = message;
    _statusPresentation = presentation;
  }

  /// 先清理 WebView Cookie，再初始化 WebView
  Future<void> _clearWebViewCookiesAndInit() async {
    try {
      final cookieManager = WebViewCookieManager();
      await cookieManager.clearCookies();
      AppLogger.debug('WebView Cookie 已清理，准备加载登录页面');
    } catch (e) {
      AppLogger.error('清理 WebView Cookie 失败', e);
    }
    if (!mounted) return;
    _initWebView();
  }

  void _initWebView() {
    if (!mounted) return;
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(
        widget.userAgent ??
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (String url) {
            if (!mounted) return;
            setState(() {
              _isLoading = true;
              _setStatus((loc) => loc.loading);
            });
          },
          onPageFinished: (String url) async {
            if (!mounted) return;
            setState(() {
              _isLoading = false;
              _setStatus(
                (loc) => loc.loginSiteManualPrompt.replaceAll(
                  '{site}',
                  widget.title,
                ),
              );
            });
          },
          onWebResourceError: (WebResourceError error) {
            AppLogger.error('WebView 加载错误');
            AppLogger.error('WebView 错误描述', error.description);
            AppLogger.error('WebView 错误码', error.errorCode);
            AppLogger.error('WebView 错误类型', error.errorType);
            AppLogger.error('WebView 错误 URL', error.url);

            if (mounted) {
              setState(() {
                _isLoading = false;
                final code = error.errorCode;
                final description = error.description;
                final String Function(AppLocalizations)? reason =
                    switch (code) {
                      -1 => (loc) => loc.webLoginUnknownError,
                      -2 => (loc) => loc.webLoginServerNotResponding,
                      -6 => (loc) => loc.webLoginConnectionRefused,
                      -7 => (loc) => loc.webLoginConnectionTimedOut,
                      -8 => (loc) => loc.webLoginConnectionClosed,
                      -10 => (loc) => loc.webLoginDnsError,
                      -11 => (loc) => loc.webLoginCannotConnect,
                      _ => null,
                    };
                _setStatus(
                  (loc) => loc.webLoginErrorWithCode
                      .replaceAll('{code}', '$code')
                      .replaceAll(
                        '{message}',
                        reason?.call(loc) ??
                            loc.webLoginLoadFailed.replaceAll(
                              '{error}',
                              description,
                            ),
                      ),
                  reason == null
                      ? _StatusPresentation.error
                      : _StatusPresentation.retry,
                );
              });
            }
          },
          onNavigationRequest: (NavigationRequest request) {
            if (!mounted) return NavigationDecision.navigate;
            // 如果跳转到指定的成功 URL，说明登录成功
            if (widget.successUrl != null &&
                (request.url == widget.successUrl ||
                    request.url.startsWith(widget.successUrl!))) {
              _onLoginSuccess();
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.loginUrl));

    setState(() {
      _controller = controller;
    });
  }

  /// 保存 Cookie
  Future<void> _saveCookies(String cookieString) async {
    try {
      // 清理 Cookie 字符串
      String cleanCookies = cookieString
          .replaceAll('"', '')
          .replaceAll('\\n', '')
          .trim();

      await _cookieService.saveCookie(widget.domain, cleanCookies);

      if (mounted) {
        setState(() {
          _setStatus((loc) => loc.loginCookiesSaved);
        });

        // 延迟后关闭页面
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted) {
            Navigator.of(context).pop(true);
          }
        });
      }
    } catch (e) {
      AppLogger.error('保存 Cookie 失败', e);
      if (mounted) {
        setState(() {
          _setStatus(
            (loc) => loc.loginCookieSaveFailed.replaceAll('{error}', '$e'),
            _StatusPresentation.error,
          );
        });
      }
    }
  }

  /// 登录成功处理
  Future<void> _onLoginSuccess() async {
    final controller = _controller;
    if (!mounted || controller == null) return;
    try {
      // 获取所有 Cookie
      final cookies = await controller.runJavaScriptReturningResult(
        'document.cookie',
      );

      await _saveCookies(cookies.toString());
    } catch (e) {
      AppLogger.error('获取 Cookie 失败', e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final hasError = _statusPresentation == _StatusPresentation.error;
    return Scaffold(
      appBar: AppBar(
        title: Text(loc.loginSiteTitle.replaceAll('{site}', widget.title)),
        actions: [
          TextButton(
            onPressed: _controller == null
                ? null
                : () async {
                    final controller = _controller;
                    if (controller == null) return;
                    try {
                      // 获取当前 Cookie
                      final cookies = await controller
                          .runJavaScriptReturningResult('document.cookie');
                      final cookieString = cookies.toString();

                      AppLogger.debug('手动保存 Cookie: 已获取 Cookie');

                      if (cookieString.isNotEmpty) {
                        // 直接保存，不管有没有检测到登录状态
                        _loginDetected = true;
                        await _saveCookies(cookieString);
                      } else {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(loc.loginCookiesUnavailable),
                            ),
                          );
                        }
                      }
                    } catch (e) {
                      AppLogger.error('获取 Cookie 失败', e);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              loc.loginCookieReadFailed.replaceAll(
                                '{error}',
                                '$e',
                              ),
                            ),
                          ),
                        );
                      }
                    }
                  },
            child: Text(loc.loginSaveCookies),
          ),
        ],
      ),
      body: Column(
        children: [
          // 状态栏
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            color: _loginDetected
                ? Colors.green.withValues(alpha: 0.1)
                : hasError
                ? Colors.red.withValues(alpha: 0.1)
                : Theme.of(context).colorScheme.surfaceContainerHighest,
            child: Row(
              children: [
                if (_isLoading)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  Icon(
                    _loginDetected
                        ? Icons.check_circle
                        : hasError
                        ? Icons.error_outline
                        : Icons.info_outline,
                    size: 16,
                    color: _loginDetected
                        ? Colors.green
                        : hasError
                        ? Colors.red
                        : null,
                  ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _statusMessage(loc),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                // 错误时显示重试按钮
                if (_statusPresentation != _StatusPresentation.info)
                  TextButton.icon(
                    onPressed: () {
                      setState(() {
                        _isLoading = true;
                        _setStatus((loc) => loc.loginReloading);
                      });
                      _controller?.reload();
                    },
                    icon: const Icon(Icons.refresh, size: 16),
                    label: Text(loc.retry),
                  ),
              ],
            ),
          ),

          // WebView
          Expanded(
            child: _controller == null
                ? const Center(child: CircularProgressIndicator())
                : WebViewWidget(controller: _controller!),
          ),
        ],
      ),
    );
  }
}
