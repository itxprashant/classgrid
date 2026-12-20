import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/admin_api.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';

class AdminOverviewTab extends StatefulWidget {
  const AdminOverviewTab({super.key, this.onOpenFeedback, this.onOpenReports, this.onOpenLogs});

  final VoidCallback? onOpenFeedback;
  final VoidCallback? onOpenReports;
  final VoidCallback? onOpenLogs;

  @override
  State<AdminOverviewTab> createState() => _AdminOverviewTabState();
}

class _AdminOverviewTabState extends State<AdminOverviewTab> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _loading = true;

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
      final data = await context.read<AdminApi>().fetchSummary();
      if (!mounted) return;
      setState(() {
        _data = data;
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

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_error != null) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          StatusBanner(kind: 'err', text: _error!),
          TextButton(onPressed: _load, child: const Text('Retry')),
        ],
      );
    }

    final data = _data ?? {};
    final feedback = Map<String, dynamic>.from(data['feedback'] as Map? ?? {});
    final reports = Map<String, dynamic>.from(data['reports'] as Map? ?? {});
    final health = Map<String, dynamic>.from(data['health'] as Map? ?? {});
    final explorer = Map<String, dynamic>.from(data['explorer'] as Map? ?? {});
    final openReports = (reports['open'] as num?)?.toInt() ?? 0;
    final openFeedback = (feedback['open'] as num?)?.toInt() ?? 0;

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _StatChip(label: 'Open reports', value: openReports, alert: openReports > 0),
              _StatChip(label: 'Open feedback', value: openFeedback, alert: openFeedback > 0),
              _StatChip(label: 'Feedback (24h)', value: (feedback['last24h'] as num?)?.toInt() ?? 0),
              _StatChip(label: 'Feedback (7d)', value: (feedback['last7d'] as num?)?.toInt() ?? 0),
            ],
          ),
          const SizedBox(height: 20),
          Text('Health', style: AppText.mono(size: T.fs12, color: T.ink3, letterSpacing: 0.1)),
          const SizedBox(height: 8),
          _Fact(label: 'Active semester', value: '${health['activeSemester'] ?? '—'}'),
          _Fact(label: 'Catalog offered', value: '${explorer['offeredCount'] ?? '—'}'),
          _Fact(label: 'Catalog total', value: '${explorer['count'] ?? '—'}'),
          _Fact(label: 'Active catalog rows', value: '${health['catalogCount'] ?? '—'}'),
          _Fact(label: 'Enrolled students', value: '${health['enrolledStudents'] ?? '—'}'),
          _Fact(
            label: 'API cache',
            value: health['semesterDataLoaded'] == true ? 'Loaded' : 'Not loaded',
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: widget.onOpenReports,
                child: const Text('Reports inbox'),
              ),
              OutlinedButton(
                onPressed: widget.onOpenFeedback,
                child: const Text('Feedback inbox'),
              ),
              OutlinedButton(
                onPressed: widget.onOpenLogs,
                child: const Text('Audit log'),
              ),
              TextButton(onPressed: _load, child: const Text('Refresh')),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip({required this.label, required this.value, this.alert = false});

  final String label;
  final int value;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 150,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: alert ? T.accentTint : T.paper2,
        border: Border.all(color: alert ? T.accentEdge : T.line),
        borderRadius: BorderRadius.circular(T.r),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$value', style: AppText.mono(size: T.fs21, weight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(label, style: AppText.sans(size: T.fs12, color: T.ink3)),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(child: Text(label, style: AppText.sans(size: T.fs13, color: T.ink3))),
          Text(value, style: AppText.mono(size: T.fs13)),
        ],
      ),
    );
  }
}
