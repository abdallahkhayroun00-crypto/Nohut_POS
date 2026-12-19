/// First sign-in of a phone (owner 2026-12-18): someone types a new username
/// and PIN in the Nohut app, and the POS shows "Yeni cihaz · Onayla?" within
/// seconds. Approving makes the account a member with the chosen role (and,
/// optionally, links it to an employee so Mesai and maaş show their own
/// records). Nothing is approved without this tap.
library;

import 'package:flutter/material.dart';

class DeviceLinkRequest {
  DeviceLinkRequest({required this.id, required this.username, required this.role, required this.label, this.requestedAt});
  final String id, username, role, label;
  final DateTime? requestedAt;

  static DeviceLinkRequest? fromJson(Map<String, dynamic> j) {
    final id = j['requestId'], user = j['username'];
    if (id is! String || user is! String) return null;
    return DeviceLinkRequest(
      id: id,
      username: user,
      role: j['role'] == 'Yönetici' ? 'Yönetici' : 'Personel',
      label: '${j['label'] ?? ''}',
      requestedAt: DateTime.tryParse('${j['requestedAt']}')?.toLocal(),
    );
  }
}

/// What the owner chose: approve with [role] / [employeeId], or reject.
class DeviceLinkDecision {
  const DeviceLinkDecision.approve(this.role, this.employeeId) : approve = true;
  const DeviceLinkDecision.reject() : approve = false, role = null, employeeId = null;
  final bool approve;
  final String? role;
  final int? employeeId;
}

const deviceLinkRoles = ['Personel', 'Müdür', 'Yönetici'];

class DeviceApprovalDialog extends StatefulWidget {
  const DeviceApprovalDialog({super.key, required this.request, required this.employees});
  final DeviceLinkRequest request;

  /// Active employees (id → name) the account may be linked to.
  final Map<int, String> employees;

  @override
  State<DeviceApprovalDialog> createState() => _DeviceApprovalDialogState();
}

class _DeviceApprovalDialogState extends State<DeviceApprovalDialog> {
  late String role = widget.request.role;
  int? employee;

  @override
  void initState() {
    super.initState();
    // A username that matches an employee's first name is preselected.
    final u = widget.request.username.toLowerCase();
    for (final e in widget.employees.entries) {
      final first = e.value.trim().split(RegExp(r'\s+')).first.toLowerCase();
      if (first.isNotEmpty && (u == first || u.startsWith(first))) {
        employee = e.key;
        break;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    final t = r.requestedAt;
    final when = t == null ? '' : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return AlertDialog(
      key: const ValueKey('device-approval-dialog'),
      title: const Text('Yeni cihaz girişi'),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(r.username, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('${r.role} olarak giriş istiyor'
              '${r.label.isEmpty ? '' : ' · ${r.label}'}'
              '${when.isEmpty ? '' : ' · $when'}',
              style: TextStyle(color: muted)),
          const SizedBox(height: 18),
          DropdownButtonFormField<String>(
            key: const ValueKey('device-approval-role'),
            initialValue: role,
            decoration: const InputDecoration(labelText: 'Yetki'),
            items: [for (final x in deviceLinkRoles) DropdownMenuItem(value: x, child: Text(x))],
            onChanged: (v) => setState(() => role = v ?? role),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int?>(
            key: const ValueKey('device-approval-employee'),
            initialValue: employee,
            decoration: const InputDecoration(labelText: 'Çalışan (mesai ve maaş için)'),
            items: [
              const DropdownMenuItem<int?>(value: null, child: Text('Bağlama')),
              for (final e in widget.employees.entries) DropdownMenuItem<int?>(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) => setState(() => employee = v),
          ),
          const SizedBox(height: 12),
          Text('Tanımıyorsanız Reddet’e basın. Onaylanan kişi bu yetkiyle her yerden '
              'kullanıcı adı ve PIN ile girer.',
              style: TextStyle(color: muted, fontSize: 12.5)),
        ]),
      ),
      actions: [
        TextButton(
          key: const ValueKey('device-approval-reject'),
          onPressed: () => Navigator.pop(context, const DeviceLinkDecision.reject()),
          child: const Text('Reddet'),
        ),
        TextButton(
          key: const ValueKey('device-approval-later'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Sonra'),
        ),
        FilledButton.icon(
          key: const ValueKey('device-approval-approve'),
          onPressed: () => Navigator.pop(context, DeviceLinkDecision.approve(role, employee)),
          icon: const Icon(Icons.check),
          label: const Text('Onayla'),
        ),
      ],
    );
  }
}
