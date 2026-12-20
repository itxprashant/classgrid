import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/admin_api.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import 'admin_common.dart';

class AdminLogsTab extends StatefulWidget {
  const AdminLogsTab({super.key});

  @override
  State<AdminLogsTab> createState() => _AdminLogsTabState();
}

class _AdminLogsTabState extends State<AdminLogsTab> {
  static const _pageSize = 40;
  String _action = '';
  String _targetKind = '';
  String _since = '';
  String _actor = '';
  final _actorCtrl = TextEditingController();
  int _offset = 0;
  int _total = 0;
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  String? _error;

  static const _actions = [
    '',
    'auth.login',
    'auth.logout',
    'feedback.submitted',
    'content_report.filed',
    'admin.feedback.reviewed',
    'admin.report.reviewed',
    'admin.feedback.emailed',
    'admin.report.emailed',
    'admin.push_sent',
    'course_event.created',
    'course_event.updated',
    'course_event.deleted',
    'cancelled_class.created',
    'cancelled_class.deleted',
    'occupied_room.marked',
    'occupied_room.unmarked',
    'course_policy.upserted',
  ];

  static const _targetKinds = [
    '',
    'session',
    'app_feedback',
    'content_report',
    'course_event',
    'cancelled_class',
    'personal_event',
    'occupied_room',
    'course_policy',
    'email_template',
  ];

  AdminApi get _api => context.read<AdminApi>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _actorCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _api.fetchAuditLog(
        limit: _pageSize,
        offset: _offset,
        action: _action,
        targetKind: _targetKind,
        since: _since,
        actorKerberos: _actor,
      );
      final items = (data['entries'] as List? ?? data['items'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (!mounted) return;
      setState(() {
        _items = items;
        _total = (data['total'] as num?)?.toInt() ?? 0;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = adminErrorMessage(e);
        _loading = false;
      });
    }
  }

  void _openDetail(Map<String, dynamic> entry) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: T.paper,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        maxChildSize: 0.95,
        builder: (_, scroll) {
          final meta = entry['metadata'];
          return ListView(
            controller: scroll,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            children: [
              Text(
                formatAuditAction(entry['action'] as String?),
                style: AppText.serif(size: T.fs21, weight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Text(
                '${entry['targetKind'] ?? '—'} · ${formatAuditActor(entry)}',
                style: AppText.mono(size: T.fs12, color: T.ink3),
              ),
              const SizedBox(height: 8),
              Text(
                formatAdminDate(entry['occurredAt'] as String?),
                style: AppText.mono(size: T.fs12, color: T.ink3),
              ),
              const SizedBox(height: 12),
              Text(auditSummary(entry), style: AppText.sans(size: T.fs14)),
              const SizedBox(height: 8),
              Text(
                'Client: ${formatClient(entry['client'] as String?)} · IP: ${entry['ip'] ?? '—'}',
                style: AppText.mono(size: T.fs12, color: T.ink3),
              ),
              if (meta is Map) ...[
                const SizedBox(height: 16),
                Text('Metadata', style: AppText.mono(size: T.fs12, color: T.ink3)),
                const SizedBox(height: 6),
                SelectableText(
                  const JsonEncoder.withIndent('  ').convert(meta),
                  style: AppText.mono(size: T.fs11, color: T.ink2),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Future<void> _pickSince() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _since.isNotEmpty ? DateTime.tryParse(_since) ?? now : now,
      firstDate: DateTime(2024),
      lastDate: now.add(const Duration(days: 1)),
    );
    if (picked == null) return;
    setState(() {
      _since =
          '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
      _offset = 0;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final page = (_offset ~/ _pageSize) + 1;
    final pageCount = (_total / _pageSize).ceil().clamp(1, 999999);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _action,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Action', isDense: true),
                      items: [
                        const DropdownMenuItem(value: '', child: Text('All actions')),
                        for (final a in _actions.where((x) => x.isNotEmpty))
                          DropdownMenuItem(
                            value: a,
                            child: Text(formatAuditAction(a), overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (v) {
                        setState(() {
                          _action = v ?? '';
                          _offset = 0;
                        });
                        _load();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _targetKind,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Target', isDense: true),
                      items: [
                        const DropdownMenuItem(value: '', child: Text('All targets')),
                        for (final t in _targetKinds.where((x) => x.isNotEmpty))
                          DropdownMenuItem(value: t, child: Text(t)),
                      ],
                      onChanged: (v) {
                        setState(() {
                          _targetKind = v ?? '';
                          _offset = 0;
                        });
                        _load();
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _pickSince,
                      child: Text(_since.isEmpty ? 'Since (any)' : 'Since $_since'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _actorCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Actor',
                        isDense: true,
                        hintText: 'kerberos',
                      ),
                      style: AppText.mono(size: T.fs13),
                      onSubmitted: (_) {
                        setState(() {
                          _actor = _actorCtrl.text.trim().toLowerCase();
                          _offset = 0;
                        });
                        _load();
                      },
                      onEditingComplete: () {
                        setState(() {
                          _actor = _actorCtrl.text.trim().toLowerCase();
                          _offset = 0;
                        });
                        _load();
                      },
                    ),
                  ),
                ],
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () {
                    setState(() {
                      _action = '';
                      _targetKind = '';
                      _since = '';
                      _actor = '';
                      _actorCtrl.clear();
                      _offset = 0;
                    });
                    _load();
                  },
                  child: const Text('Clear filters'),
                ),
              ),
            ],
          ),
        ),
        if (_error != null) StatusBanner(kind: 'err', text: _error!),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : _items.isEmpty
                  ? EmptyState(message: 'No audit entries match these filters.')
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        itemCount: _items.length,
                        separatorBuilder: (_, _) => Divider(height: 1, color: T.line),
                        itemBuilder: (context, i) {
                          final row = _items[i];
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              formatAuditAction(row['action'] as String?),
                              style: AppText.sans(size: T.fs14, weight: FontWeight.w500),
                            ),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    formatAuditActor(row),
                                    style: AppText.mono(size: T.fs11, color: T.ink3),
                                  ),
                                  Text(
                                    '${formatAdminDate(row['occurredAt'] as String?)} · ${auditSummary(row)}',
                                    style: AppText.sans(size: T.fs12, color: T.ink2),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            onTap: () => _openDetail(row),
                          );
                        },
                      ),
                    ),
        ),
        if (_total > _pageSize)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Row(
              children: [
                Text('Page $page of $pageCount · $_total', style: AppText.mono(size: T.fs12, color: T.ink3)),
                const Spacer(),
                TextButton(
                  onPressed: _offset == 0
                      ? null
                      : () {
                          setState(() => _offset = (_offset - _pageSize).clamp(0, 1 << 30));
                          _load();
                        },
                  child: const Text('Prev'),
                ),
                TextButton(
                  onPressed: _offset + _pageSize >= _total
                      ? null
                      : () {
                          setState(() => _offset += _pageSize);
                          _load();
                        },
                  child: const Text('Next'),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
