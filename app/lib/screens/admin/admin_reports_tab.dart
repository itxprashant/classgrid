import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/admin_api.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import 'admin_common.dart';
import 'admin_email_sheet.dart';

class AdminReportsTab extends StatefulWidget {
  const AdminReportsTab({super.key});

  @override
  State<AdminReportsTab> createState() => _AdminReportsTabState();
}

class _AdminReportsTabState extends State<AdminReportsTab> {
  static const _pageSize = 30;
  String _status = 'open';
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
      final data = await _api.fetchReports(
        limit: _pageSize,
        offset: _offset,
        status: _status,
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

  Future<void> _setStatus(String id, String status) async {
    setState(() => _busy = true);
    try {
      await _api.patchReport(id, status);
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

  Future<void> _removeAndClose(Map<String, dynamic> report) async {
    final snap = Map<String, dynamic>.from(report['targetSnapshot'] as Map? ?? {});
    final kind = report['targetKind'] as String? ?? '';
    final label = reportContextLabel(snap, kind);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove content?'),
        content: Text('Remove reported content and mark actioned?\n\n$label'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _busy = true);
    try {
      if (kind != 'other') {
        if (kind == 'course_event') {
          await _api.deleteCourseEvent(report['targetId'] as String);
        } else if (kind == 'occupied_room') {
          await _api.deleteOccupiedRoom(report['targetId'] as String);
        } else if (kind == 'course_policy') {
          final targetId = report['targetId'] as String? ?? '';
          final parts = targetId.split(':');
          final semester = (snap['semesterCode'] as String?) ?? (parts.isNotEmpty ? parts.first : '');
          final courseCode = (snap['courseCode'] as String?) ??
              (parts.length > 1 ? parts.sublist(1).join(':') : '');
          await _api.deleteCoursePolicy(semester, courseCode);
        }
      }
      await _api.patchReport(report['id'] as String, 'actioned');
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
      kind: 'report',
      templateName: 'report-review',
      api: _api,
      loadDraft: () => _api.fetchReportEmailDraft(id),
      onSend: ({required to, required subject, required body}) =>
          _api.sendReportEmail(id, to: to, subject: subject, body: body),
    );
    if (sent == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Email sent.')),
      );
    }
  }

  void _openDetail(Map<String, dynamic> item) {
    final snap = Map<String, dynamic>.from(item['targetSnapshot'] as Map? ?? {});
    final kind = item['targetKind'] as String? ?? '';
    final status = item['status'] as String? ?? 'open';
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: T.paper,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        maxChildSize: 0.95,
        builder: (_, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            Text(
              reportContextLabel(snap, kind),
              style: AppText.serif(size: T.fs21, weight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                statusPill(status),
                Text(item['reason']?.toString() ?? '', style: AppText.sans(size: T.fs13)),
                Text(
                  item['reporterKerberos']?.toString() ?? '',
                  style: AppText.mono(size: T.fs12, color: T.ink3),
                ),
              ],
            ),
            if ((item['details'] as String?)?.isNotEmpty == true) ...[
              const SizedBox(height: 12),
              Text(item['details'].toString(), style: AppText.sans(size: T.fs14)),
            ],
            const SizedBox(height: 8),
            Text(formatAdminDate(item['createdAt'] as String?), style: AppText.mono(size: T.fs12, color: T.ink3)),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if ((item['reporterKerberos'] as String?)?.isNotEmpty == true)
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
                            _setStatus(item['id'] as String, 'reviewed');
                          },
                    child: const Text('Mark reviewed'),
                  ),
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () {
                            Navigator.pop(ctx);
                            _setStatus(item['id'] as String, 'dismissed');
                          },
                    child: const Text('Dismiss'),
                  ),
                  if (kind != 'other')
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: T.danger),
                      onPressed: _busy
                          ? null
                          : () {
                              Navigator.pop(ctx);
                              _removeAndClose(item);
                            },
                      child: const Text('Remove & close'),
                    )
                  else
                    FilledButton(
                      onPressed: _busy
                          ? null
                          : () {
                              Navigator.pop(ctx);
                              _setStatus(item['id'] as String, 'actioned');
                            },
                      child: const Text('Mark actioned'),
                    ),
                ],
              ],
            ),
          ],
        ),
      ),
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
        if (_error != null) StatusBanner(kind: 'err', text: _error!),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : _items.isEmpty
                  ? EmptyState(message: 'No reports in this queue.')
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        itemCount: _items.length,
                        separatorBuilder: (_, _) => Divider(height: 1, color: T.line),
                        itemBuilder: (context, i) {
                          final row = _items[i];
                          final snap = Map<String, dynamic>.from(row['targetSnapshot'] as Map? ?? {});
                          final kind = row['targetKind'] as String? ?? '';
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              reportContextLabel(snap, kind),
                              style: AppText.sans(size: T.fs14, weight: FontWeight.w500),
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
                                  Text(kind, style: AppText.mono(size: T.fs11, color: T.ink3)),
                                  Text(
                                    row['reporterKerberos']?.toString() ?? '',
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
