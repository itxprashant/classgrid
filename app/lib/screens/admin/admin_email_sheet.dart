import 'package:flutter/material.dart';

import '../../api/admin_api.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';

Future<bool?> showAdminEmailSheet(
  BuildContext context, {
  required String kind,
  required String templateName,
  required Future<Map<String, dynamic>> Function() loadDraft,
  required Future<void> Function({
    required String to,
    required String subject,
    required String body,
  }) onSend,
  required AdminApi api,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: T.paper,
    builder: (ctx) => _AdminEmailSheet(
      kind: kind,
      templateName: templateName,
      loadDraft: loadDraft,
      onSend: onSend,
      api: api,
    ),
  );
}

class _AdminEmailSheet extends StatefulWidget {
  const _AdminEmailSheet({
    required this.kind,
    required this.templateName,
    required this.loadDraft,
    required this.onSend,
    required this.api,
  });

  final String kind;
  final String templateName;
  final Future<Map<String, dynamic>> Function() loadDraft;
  final Future<void> Function({
    required String to,
    required String subject,
    required String body,
  }) onSend;
  final AdminApi api;

  @override
  State<_AdminEmailSheet> createState() => _AdminEmailSheetState();
}

class _AdminEmailSheetState extends State<_AdminEmailSheet> {
  final _to = TextEditingController();
  final _subject = TextEditingController();
  final _body = TextEditingController();
  final _template = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  bool _mailOk = true;
  bool _showTemplate = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _to.dispose();
    _subject.dispose();
    _body.dispose();
    _template.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.loadDraft();
      final draft = data['draft'];
      if (draft is Map) {
        _to.text = (draft['to'] as String?) ?? '';
        _subject.text = (draft['subject'] as String?) ?? '';
        _body.text = (draft['body'] as String?) ?? '';
      }
      _mailOk = data['mailConfigured'] != false;
    } catch (e) {
      _error = adminErrorMessage(e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggleTemplate() async {
    if (_showTemplate) {
      setState(() => _showTemplate = false);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = await widget.api.fetchEmailTemplate(widget.templateName);
      _template.text = (data['body'] as String?) ?? '';
      setState(() => _showTemplate = true);
    } catch (e) {
      setState(() => _error = adminErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveTemplate() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.putEmailTemplate(widget.templateName, _template.text);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Template saved. Re-open Email to refresh draft.')),
      );
    } catch (e) {
      setState(() => _error = adminErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Send email?'),
        content: Text('Send to ${_to.text.trim()}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Send')),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSend(
        to: _to.text.trim(),
        subject: _subject.text.trim(),
        body: _body.text,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      setState(() => _error = adminErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.85,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (context, scrollController) {
          return ListView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: T.line,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Text(
                'Email ${widget.kind}',
                style: AppText.serif(size: T.fs21, weight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                )
              else ...[
                if (!_mailOk)
                  Text(
                    'SMTP is not configured on the server.',
                    style: AppText.sans(size: T.fs13, color: T.danger),
                  ),
                if (_error != null) ...[
                  Text(_error!, style: AppText.sans(size: T.fs13, color: T.danger)),
                  const SizedBox(height: 8),
                ],
                Text('To', style: AppText.mono(size: T.fs12, color: T.ink3)),
                TextField(
                  controller: _to,
                  enabled: !_busy && _mailOk,
                  keyboardType: TextInputType.emailAddress,
                  style: AppText.mono(size: T.fs14),
                ),
                const SizedBox(height: 10),
                Text('Subject', style: AppText.mono(size: T.fs12, color: T.ink3)),
                TextField(
                  controller: _subject,
                  enabled: !_busy && _mailOk,
                  style: AppText.sans(size: T.fs14),
                ),
                const SizedBox(height: 10),
                Text('Body', style: AppText.mono(size: T.fs12, color: T.ink3)),
                TextField(
                  controller: _body,
                  enabled: !_busy && _mailOk,
                  maxLines: 12,
                  style: AppText.mono(size: T.fs12),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: _busy || !_mailOk ? null : _send,
                      child: Text(_busy ? 'Working…' : 'Send email'),
                    ),
                    TextButton(
                      onPressed: _busy ? null : _toggleTemplate,
                      child: Text(_showTemplate ? 'Hide template' : 'Edit template'),
                    ),
                  ],
                ),
                if (_showTemplate) ...[
                  const SizedBox(height: 16),
                  Text(
                    'Template (${widget.templateName}.txt)',
                    style: AppText.mono(size: T.fs12, color: T.ink3),
                  ),
                  TextField(
                    controller: _template,
                    enabled: !_busy,
                    maxLines: 10,
                    style: AppText.mono(size: T.fs12),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _busy ? null : _saveTemplate,
                    child: const Text('Save template'),
                  ),
                ],
              ],
            ],
          );
        },
      ),
    );
  }
}
