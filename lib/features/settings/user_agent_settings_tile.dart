import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../shared/i18n/app_localizations.dart';

class UserAgentSettingsTile extends StatefulWidget {
  const UserAgentSettingsTile({super.key});

  @override
  State<UserAgentSettingsTile> createState() => _UserAgentSettingsTileState();
}

class _UserAgentSettingsTileState extends State<UserAgentSettingsTile> {
  String _userAgent = '';

  @override
  void initState() {
    super.initState();
    _loadUserAgent();
  }

  Future<void> _loadUserAgent() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _userAgent = prefs.getString('custom_ua') ?? '');
  }

  Future<void> _editUserAgent() async {
    final loc = AppLocalizations.of(context)!;
    final result = await showDialog<({String value, bool restored})>(
      context: context,
      builder: (context) => _UserAgentDialog(initialValue: _userAgent),
    );
    if (result == null || !mounted) return;
    setState(() => _userAgent = result.value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('custom_ua', result.value);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(result.restored ? loc.uaRestoredDefault : loc.uaSaved),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final label = _userAgent.isEmpty
        ? loc.systemDefault
        : _userAgent.length > 30
        ? '${_userAgent.substring(0, 30)}...'
        : _userAgent;
    return ListTile(
      leading: const Icon(Icons.code),
      title: Text(loc.customUA),
      subtitle: Text(label),
      trailing: const Icon(Icons.chevron_right),
      onTap: _editUserAgent,
    );
  }
}

class _UserAgentDialog extends StatefulWidget {
  const _UserAgentDialog({required this.initialValue});

  final String initialValue;

  @override
  State<_UserAgentDialog> createState() => _UserAgentDialogState();
}

class _UserAgentDialogState extends State<_UserAgentDialog> {
  late final _controller = TextEditingController(text: widget.initialValue);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(loc.customUA),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.orange.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Colors.orange.withValues(alpha: 0.3),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          color: Colors.orange.shade700,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          loc.importantNote,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: Colors.orange.shade700,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      loc.bilibiliUaWarning,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: Colors.orange.shade800,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(loc.customUaDescription, style: theme.textTheme.bodySmall),
              const SizedBox(height: 8),
              Text(
                loc.commonUaExamples,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _controller,
                decoration: InputDecoration(
                  labelText: 'User-Agent',
                  hintText: loc.pasteUaHint,
                  border: const OutlineInputBorder(),
                ),
                maxLines: 3,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(loc.cancel),
        ),
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop((value: '', restored: true)),
          child: Text(loc.restoreDefault),
        ),
        FilledButton(
          onPressed: () => Navigator.of(
            context,
          ).pop((value: _controller.text, restored: false)),
          child: Text(loc.save),
        ),
      ],
    );
  }
}
