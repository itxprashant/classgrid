import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/auth_provider.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import 'admin_feedback_tab.dart';
import 'admin_logs_tab.dart';
import 'admin_overview_tab.dart';
import 'admin_push_tab.dart';
import 'admin_reports_tab.dart';
import 'admin_users_tab.dart';

/// Admin panel shell — same tabs as the web `/admin` surface.
class AdminShellScreen extends StatefulWidget {
  const AdminShellScreen({super.key});

  @override
  State<AdminShellScreen> createState() => _AdminShellScreenState();
}

class _AdminShellScreenState extends State<AdminShellScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 6, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _goTab(int index) {
    _tabs.animateTo(index);
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    if (!auth.isAdmin) {
      return ScreenShell(
        eyebrow: 'Admin',
        title: 'No access',
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: EmptyState(message: 'Your account does not have admin access.'),
        ),
      );
    }

    return Scaffold(
      backgroundColor: T.paper,
      appBar: AppBar(
        title: const SizedBox.shrink(),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(96),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Admin',
                      style: AppText.mono(size: T.fs12, color: T.ink3, letterSpacing: 0.12),
                    ),
                    Text(
                      'ClassGrid ops',
                      style: AppText.serif(size: T.fs26, weight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              TabBar(
                controller: _tabs,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                labelStyle: AppText.sans(size: T.fs13, weight: FontWeight.w600),
                unselectedLabelStyle: AppText.sans(size: T.fs13),
                tabs: const [
                  Tab(text: 'Overview'),
                  Tab(text: 'Users'),
                  Tab(text: 'Feedback'),
                  Tab(text: 'Reports'),
                  Tab(text: 'Push'),
                  Tab(text: 'Logs'),
                ],
              ),
            ],
          ),
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          AdminOverviewTab(
            onOpenFeedback: () => _goTab(2),
            onOpenReports: () => _goTab(3),
            onOpenLogs: () => _goTab(5),
          ),
          const AdminUsersTab(),
          const AdminFeedbackTab(),
          const AdminReportsTab(),
          const AdminPushTab(),
          const AdminLogsTab(),
        ],
      ),
    );
  }
}
