import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/admin_api.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';

class AdminPushTab extends StatefulWidget {
  const AdminPushTab({super.key});

  @override
  State<AdminPushTab> createState() => _AdminPushTabState();
}

class _AdminPushTabState extends State<AdminPushTab> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  String _audience = 'all';
  bool _sending = false;
  String? _error;
  String? _result;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final title = _title.text.trim();
    final body = _body.text.trim();
    if (title.isEmpty || body.isEmpty) {
      setState(() => _error = 'Enter a title and message body.');
      return;
    }
    final audienceLabel = _audience == 'all'
        ? 'All app installs (topic broadcast)'
        : 'Signed-in devices only';
    final api = context.read<AdminApi>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Send push?'),
        content: Text('Audience: $audienceLabel\nTitle: $title\n\nThis cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Send')),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;

    setState(() {
      _sending = true;
      _error = null;
      _result = null;
    });
    try {
      final data = await api.sendPush(
        title: title,
        body: body,
        audience: _audience,
      );
      if (!mounted) return;
      final success = data['successCount'];
      final failure = data['failureCount'];
      setState(() {
        _result =
            'Sent to ${data['audience'] ?? _audience} — $success succeeded'
            '${failure != null && failure != 0 ? ', $failure failed' : ''}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = adminErrorMessage(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Text(
          'Broadcast a notification to the Android app. Local class reminders are unchanged.',
          style: AppText.sans(size: T.fs13, color: T.ink2),
        ),
        const SizedBox(height: 16),
        if (_error != null) ...[
          StatusBanner(kind: 'err', text: _error!),
          const SizedBox(height: 8),
        ],
        if (_result != null) ...[
          StatusBanner(kind: 'ok', text: _result!),
          const SizedBox(height: 8),
        ],
        Text('Title', style: AppText.mono(size: T.fs12, color: T.ink3)),
        TextField(
          controller: _title,
          maxLength: 120,
          enabled: !_sending,
          style: AppText.sans(size: T.fs14),
        ),
        const SizedBox(height: 8),
        Text('Message', style: AppText.mono(size: T.fs12, color: T.ink3)),
        TextField(
          controller: _body,
          maxLength: 500,
          maxLines: 5,
          enabled: !_sending,
          style: AppText.sans(size: T.fs14),
        ),
        const SizedBox(height: 8),
        Text('Audience', style: AppText.mono(size: T.fs12, color: T.ink3)),
        DropdownButtonFormField<String>(
          value: _audience,
          items: const [
            DropdownMenuItem(value: 'all', child: Text('All app installs')),
            DropdownMenuItem(value: 'signed_in', child: Text('Signed-in devices only')),
          ],
          onChanged: _sending
              ? null
              : (v) {
                  if (v != null) setState(() => _audience = v);
                },
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _sending ? null : _send,
          child: Text(_sending ? 'Sending…' : 'Send push'),
        ),
      ],
    );
  }
}
