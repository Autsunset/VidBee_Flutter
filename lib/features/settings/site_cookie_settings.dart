import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/cookie_service.dart';
import '../../shared/i18n/app_localizations.dart';
import 'bilibili_login_page.dart';
import 'cookie_settings_section.dart';
import 'webview_login_page.dart';

class SiteCookieSettings extends StatefulWidget {
  const SiteCookieSettings({super.key});

  @override
  State<SiteCookieSettings> createState() => _SiteCookieSettingsState();
}

class _SiteCookieSettingsState extends State<SiteCookieSettings> {
  final _cookieService = CookieService();
  Map<String, String> _cookies = {};
  Map<String, String> _cookieFilePaths = {};

  @override
  void initState() {
    super.initState();
    _refreshCookieState();
  }

  Future<void> _loadCookies() async {
    final cookies = await _cookieService.getAllCookies();
    if (mounted) setState(() => _cookies = cookies);
  }

  Future<void> _refreshCookieState() async {
    final cookies = await _cookieService.getAllCookies();
    final paths = await _cookieService.getAllCookieFilePaths();
    if (!mounted) return;
    setState(() {
      _cookies = cookies;
      _cookieFilePaths = paths;
    });
  }

  String? _cookieFileLabel(AppLocalizations loc) {
    if (_cookieFilePaths.isEmpty) return null;
    if (_cookieFilePaths.length == 1) return _cookieFilePaths.values.first;
    return loc.cookieImportedSummary.replaceAll(
      '{count}',
      '${_cookieFilePaths.length}',
    );
  }

  Future<void> _removeCookie(String domain) async {
    final loc = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(loc.clear),
        content: Text(loc.clearCookieConfirm.replaceAll('{domain}', domain)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(loc.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            child: Text(loc.ok),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _cookieService.removeCookie(domain);
    await _cookieService.clearCookieFileForDomain(domain);
    await _refreshCookieState();
    if (mounted) {
      _showFeedback(
        loc.cookieCleared.replaceAll('{domain}', domain),
        color: Colors.green,
      );
    }
  }

  Future<void> _importCookieFile() async {
    final loc = AppLocalizations.of(context)!;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['txt'],
        dialogTitle: loc.selectCookieFile,
      );
      if (result == null || result.files.isEmpty || !mounted) return;
      final filePath = result.files.single.path;
      if (filePath == null) return;
      final imported = await _cookieService.importNetscapeCookieFile(filePath);
      if (!mounted) return;
      if (imported) {
        await _refreshCookieState();
        if (mounted) _showFeedback(loc.cookieFileImported, color: Colors.green);
      } else {
        _showFeedback(loc.cookieFileImportFailed, color: Colors.red);
      }
    } catch (error) {
      if (mounted) _showFeedback('Error: $error', color: Colors.red);
    }
  }

  Future<void> _clearCookieFile() async {
    final loc = AppLocalizations.of(context)!;
    final paths = await _cookieService.getAllCookieFilePaths();
    for (final domain in paths.keys) {
      await _cookieService.clearCookieFileForDomain(domain);
    }
    await _cookieService.clearCookieFile();
    if (!mounted) return;
    setState(() => _cookieFilePaths = {});
    _showFeedback(loc.cookieFileCleared);
  }

  Future<void> _loginBilibili() async {
    final loc = AppLocalizations.of(context)!;
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (context) => const BilibiliLoginPage()),
    );
    if (result == true) await _onLoginSuccess(loc, 'Bilibili');
  }

  Future<void> _loginYouTube() async {
    final loc = AppLocalizations.of(context)!;
    final prefs = await SharedPreferences.getInstance();
    final customUA = prefs.getString('custom_ua') ?? '';
    if (!mounted) return;
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (context) => WebViewLoginPage(
          title: 'YouTube',
          loginUrl: 'https://www.youtube.com/',
          domain: 'youtube.com',
          successUrl: 'https://www.youtube.com/',
          userAgent: customUA.isNotEmpty
              ? customUA
              : 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
        ),
      ),
    );
    if (result == true) await _onLoginSuccess(loc, 'YouTube');
  }

  Future<void> _onLoginSuccess(AppLocalizations loc, String site) async {
    await _refreshCookieState();
    if (mounted) {
      _showFeedback(
        loc.loginSuccessWithSite.replaceAll('{site}', site),
        color: Colors.green,
      );
    }
  }

  void _showFeedback(String message, {Color? color}) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message), backgroundColor: color));
  }

  Future<void> _editCookie([String? domain]) => showDialog<void>(
    context: context,
    builder: (context) => _CookieEditorDialog(
      domain: domain,
      onSave: (domain, cookie) async {
        await _cookieService.saveCookie(domain, cookie);
        await _loadCookies();
      },
    ),
  );

  Future<void> _clearAllCookies() {
    final loc = AppLocalizations.of(context)!;
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(loc.clearAllCookies),
        content: Text(loc.clearAllCookiesConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(loc.cancel),
          ),
          FilledButton(
            onPressed: () async {
              await _cookieService.clearAllCookies();
              await _loadCookies();
              if (!context.mounted) return;
              Navigator.of(context).pop();
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text(loc.allCookiesCleared)));
            },
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            child: Text(loc.clearAction),
          ),
        ],
      ),
    );
  }

  bool? _buttonTextInherits(ButtonStyle? style) =>
      style?.textStyle?.resolve(const <WidgetState>{})?.inherit;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return CookieSettingsSection(
      key: ValueKey((
        theme.textTheme.labelLarge?.inherit,
        _buttonTextInherits(theme.filledButtonTheme.style),
        _buttonTextInherits(theme.outlinedButtonTheme.style),
        _buttonTextInherits(theme.textButtonTheme.style),
      )),
      loc: loc,
      cookies: _cookies,
      cookieFilePath: _cookieFileLabel(loc),
      onImportCookieFile: _importCookieFile,
      onClearCookieFile: _clearCookieFile,
      onLoginBilibili: _loginBilibili,
      onLoginYouTube: _loginYouTube,
      onEditBilibiliCookie: () => _editCookie('bilibili.com'),
      onEditYouTubeCookie: () => _editCookie('youtube.com'),
      onRemoveBilibiliCookie: () => _removeCookie('bilibili.com'),
      onRemoveYouTubeCookie: () => _removeCookie('youtube.com'),
      onAddOtherCookies: _editCookie,
      onClearAllCookies: _clearAllCookies,
    );
  }
}

class _CookieEditorDialog extends StatefulWidget {
  const _CookieEditorDialog({required this.domain, required this.onSave});

  final String? domain;
  final Future<void> Function(String domain, String cookie) onSave;

  @override
  State<_CookieEditorDialog> createState() => _CookieEditorDialogState();
}

class _CookieEditorDialogState extends State<_CookieEditorDialog> {
  final _domainController = TextEditingController();
  final _cookieController = TextEditingController();

  @override
  void dispose() {
    _domainController.dispose();
    _cookieController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final loc = AppLocalizations.of(context)!;
    final domain = widget.domain ?? _domainController.text;
    final cookie = _cookieController.text;
    if (domain.isEmpty || cookie.isEmpty) return;
    await widget.onSave(domain, cookie);
    if (!mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(loc.cookieSavedForDomain.replaceAll('{domain}', domain)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final domain = widget.domain;
    return AlertDialog(
      title: Text(domain == null ? loc.addCookie : '$domain Cookie'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (domain == null)
            TextField(
              controller: _domainController,
              decoration: InputDecoration(
                labelText: loc.domainLabel,
                hintText: loc.domainHint,
                border: const OutlineInputBorder(),
              ),
            )
          else ...[
            Text(
              loc.cookiePasteHint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Text(
              loc.cookieHowToGet.replaceAll('{domain}', domain),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 16),
          TextField(
            controller: _cookieController,
            decoration: InputDecoration(
              labelText: 'Cookie',
              hintText: loc.pasteCookieHint,
              border: const OutlineInputBorder(),
            ),
            maxLines: 5,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(loc.cancel),
        ),
        FilledButton(onPressed: _save, child: Text(loc.save)),
      ],
    );
  }
}
