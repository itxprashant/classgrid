import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/admin_api.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import 'admin_common.dart';

class AdminUsersTab extends StatefulWidget {
  const AdminUsersTab({super.key});

  @override
  State<AdminUsersTab> createState() => _AdminUsersTabState();
}

class _AdminUsersTabState extends State<AdminUsersTab> {
  static const _pageSize = 50;
  String _client = '';
  String _q = '';
  final _qCtrl = TextEditingController();
  int _offset = 0;
  int _total = 0;
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  String? _error;

  AdminApi get _api => context.read<AdminApi>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _qCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _api.fetchUsers(
        limit: _pageSize,
        offset: _offset,
        client: _client,
        q: _q,
      );
      final items = (data['users'] as List? ?? [])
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

  void _applySearch() {
    setState(() {
      _q = _qCtrl.text.trim().toLowerCase();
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
                      value: _client,
                      decoration: const InputDecoration(labelText: 'Client', isDense: true),
                      items: const [
                        DropdownMenuItem(value: '', child: Text('All clients')),
                        DropdownMenuItem(value: 'web', child: Text('Web')),
                        DropdownMenuItem(value: 'android', child: Text('App')),
                      ],
                      onChanged: (v) {
                        setState(() {
                          _client = v ?? '';
                          _offset = 0;
                        });
                        _load();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _qCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Search',
                        isDense: true,
                        hintText: 'name or kerberos',
                      ),
                      style: AppText.sans(size: T.fs13),
                      onSubmitted: (_) => _applySearch(),
                      onEditingComplete: _applySearch,
                    ),
                  ),
                ],
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () {
                    setState(() {
                      _client = '';
                      _q = '';
                      _qCtrl.clear();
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
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '$_total user${_total == 1 ? '' : 's'}',
              style: AppText.mono(size: T.fs12, color: T.ink3),
            ),
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : _items.isEmpty
                  ? EmptyState(message: 'No users match these filters.')
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                        itemCount: _items.length,
                        separatorBuilder: (_, _) => Divider(height: 1, color: T.line),
                        itemBuilder: (context, i) {
                          final row = _items[i];
                          final kerberos = row['kerberos']?.toString() ?? '';
                          final name = row['name']?.toString() ?? '';
                          final showName = name.isNotEmpty &&
                              name.toLowerCase() != kerberos.toLowerCase();
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              showName ? name : kerberos,
                              style: AppText.sans(size: T.fs14, weight: FontWeight.w500),
                            ),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (showName)
                                    Text(kerberos, style: AppText.mono(size: T.fs11, color: T.ink3)),
                                  Text(
                                    '${formatClient(row['client'] as String?)} · '
                                    '${formatAdminDate(row['lastLoginAt'] as String?)} · '
                                    '${row['loginCount'] ?? 0} login${(row['loginCount'] as num?)?.toInt() == 1 ? '' : 's'}',
                                    style: AppText.sans(size: T.fs12, color: T.ink2),
                                  ),
                                ],
                              ),
                            ),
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
                Text(
                  'Page $page of $pageCount · $_total',
                  style: AppText.mono(size: T.fs12, color: T.ink3),
                ),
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
