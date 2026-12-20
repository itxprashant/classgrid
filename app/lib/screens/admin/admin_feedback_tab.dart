import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/admin_api.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import 'admin_common.dart';
import 'admin_email_sheet.dart';

class AdminFeedbackTab extends StatefulWidget {
  const AdminFeedbackTab({super.key});

  @override
  State<AdminFeedbackTab> createState() => _AdminFeedbackTabState();
}

class _AdminFeedbackTabState extends State<AdminFeedbackTab> {
  static const _pageSize = 40;
  String _status = 'open';
  String _category = '';
  int _offset = 0;
  int _total = 0;
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  AdminApi get _api => context.read<AdminApi>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _api.fetchFeedback(
        limit: _pageSize,
        offset: _offset,
        status: _status,
        category: _category,
      );
      final items = (data['items'] as List? ?? [])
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

  Future<void> _setStatus(Map<String, dynamic> item, String status) async {
    setState(() => _busy = true);
    try {
      await _api.patchFeedback(item['id'] as String, status);
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(adminErrorMessage(e))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _email(Map<String, dynamic> item) async {
    final id = item['id'] as String;
    final sent = await showAdminEmailSheet(
      context,
      kind: 'feedback',
      templateName: 'feedback-review',
      api: _api,
      loadDraft: () => _api.fetchFeedbackEmailDraft(id),
      onSend: ({required to, required subject, required body}) =>
          _api.sendFeedbackEmail(id, to: to, subject: subject, body: body),
    );
    if (sent == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Email sent.')),
      );
    }
  }

  void _openDetail(Map<String, dynamic> item) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: T.paper,
      builder: (ctx) {
        final canEmail = (item['kerberos'] != null && (item['kerberos'] as String).isNotEmpty) ||
            (item['reporterEmail'] != null && (item['reporterEmail'] as String).isNotEmpty);
        final status = item['status'] as String? ?? 'open';
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.7,
          maxChildSize: 0.95,
          builder: (_, scroll) => ListView(
            controller: scroll,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            children: [
              Text(
                item['category']?.toString() ?? 'Feedback',
                style: AppText.serif(size: T.fs21, weight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  statusPill(status),
                  Text(
                    '${item['kerberos'] ?? item['reporterName'] ?? 'Guest'} · ${formatClient(item['client'] as String?)}',
                    style: AppText.mono(size: T.fs12, color: T.ink3),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(item['message']?.toString() ?? '', style: AppText.sans(size: T.fs14)),
              if (item['pageContext'] != null) ...[
                const SizedBox(height: 8),
                Text(item['pageContext'].toString(), style: AppText.mono(size: T.fs12, color: T.ink3)),
              ],
              const SizedBox(height: 8),
              Text(formatAdminDate(item['createdAt'] as String?), style: AppText.mono(size: T.fs12, color: T.ink3)),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (canEmail)
                    OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () {
                              Navigator.pop(ctx);
                              _email(item);
                            },
                      child: const Text('Email user'),
                    ),
                  if (status == 'open') ...[
                    OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () {
                              Navigator.pop(ctx);
                              _setStatus(item, 'reviewed');
                            },
                      child: const Text('Mark reviewed'),
                    ),
                    OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () {
                              Navigator.pop(ctx);
                              _setStatus(item, 'dismissed');
                            },
                      child: const Text('Dismiss'),
                    ),
                    FilledButton(
                      onPressed: _busy
                          ? null
                          : () {
                              Navigator.pop(ctx);
                              _setStatus(item, 'actioned');
                            },
                      child: const Text('Mark actioned'),
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final page = (_offset ~/ _pageSize) + 1;
    final pageCount = (_total / _pageSize).ceil().clamp(1, 999999);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _status,
                  decoration: const InputDecoration(labelText: 'Queue', isDense: true),
                  items: [
                    for (final s in adminStatuses)
                      DropdownMenuItem(value: s.$1, child: Text(s.$2)),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _status = v;
                      _offset = 0;
                    });
                    _load();
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _category,
                  decoration: const InputDecoration(labelText: 'Category', isDense: true),
                  items: [
                    for (final c in adminFeedbackCategories)
                      DropdownMenuItem(value: c.$1, child: Text(c.$2)),
                  ],
                  onChanged: (v) {
                    setState(() {
                      _category = v ?? '';
                      _offset = 0;
                    });
                    _load();
                  },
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
                  ? EmptyState(message: 'No feedback in this queue.')
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        itemCount: _items.length,
                        separatorBuilder: (_, _) => Divider(height: 1, color: T.line),
                        itemBuilder: (context, i) {
                          final row = _items[i];
                          final msg = row['message']?.toString() ?? '';
                          final preview = msg.length > 100 ? '${msg.substring(0, 100)}…' : msg;
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              preview,
                              style: AppText.sans(size: T.fs14),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  statusPill(row['status']?.toString() ?? 'open'),
                                  Text(
                                    formatAdminDate(row['createdAt'] as String?),
                                    style: AppText.mono(size: T.fs11, color: T.ink3),
                                  ),
                                  Text(
                                    row['kerberos']?.toString() ??
                                        row['reporterName']?.toString() ??
                                        'Guest',
                                    style: AppText.mono(size: T.fs11, color: T.ink3),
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
                  onPressed: _offset == 0 || _busy
                      ? null
                      : () {
                          setState(() => _offset = (_offset - _pageSize).clamp(0, 1 << 30));
                          _load();
                        },
                  child: const Text('Prev'),
                ),
                TextButton(
                  onPressed: _offset + _pageSize >= _total || _busy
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
