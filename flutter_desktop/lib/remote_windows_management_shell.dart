import 'package:flutter/material.dart';

import 'remote_windows_dashboard.dart';
import 'remote_windows_report.dart';
import 'remote_windows_supabase.dart';
import 'windows_management_sidebar.dart';

/// Transitional shared navigation. Only routes backed by an existing
/// authorized cloud read are enabled. Full page parity is tracked by #111.
/// Never construct ManagerDesktop or any cashier authority here.
class RemoteWindowsManagementShell extends StatefulWidget {
  const RemoteWindowsManagementShell({super.key, required this.api});
  final RemoteWindowsSupabase api;

  @override
  State<RemoteWindowsManagementShell> createState() => _RemoteWindowsManagementShellState();
}

class _RemoteWindowsManagementShellState extends State<RemoteWindowsManagementShell> {
  String _page = 'dashboard';
  static bool _canOpen(String page) => page == 'dashboard' || page == 'reports';

  void _select(String page) {
    if (!_canOpen(page)) return;
    setState(() => _page = page);
  }

  @override
  Widget build(BuildContext context) {
    final condensed = MediaQuery.sizeOf(context).width < 1050;
    Widget sidebar({required bool drawer}) => WindowsManagementSidebar(
      page: _page, canOpen: _canOpen,
      onSelect: (page) {
        if (drawer) Navigator.of(context).pop();
        _select(page);
      },
    );
    return Scaffold(
      drawer: condensed ? Drawer(child: Builder(builder: (_) => sidebar(drawer: true))) : null,
      body: Row(children: [
        if (!condensed) SizedBox(width: 248, child: sidebar(drawer: false)),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            if (condensed) Builder(builder: (ctx) => IconButton(
              tooltip: 'Menüyü aç', icon: const Icon(Icons.menu),
              onPressed: () => Scaffold.of(ctx).openDrawer(),
            )),
            const Expanded(child: Padding(
              padding: EdgeInsets.all(12),
              child: Text('Bulut bağlantısı · Kullanıma hazır sayfalar', 
                style: TextStyle(fontWeight: FontWeight.w600)),
            )),
          ]),
          Expanded(child: _page == 'reports'
              ? RemoteWindowsReport(team: false, load: widget.api.salesAnalytics)
              : RemoteWindowsDashboard(api: widget.api)),
        ])),
      ]),
    );
  }
}
