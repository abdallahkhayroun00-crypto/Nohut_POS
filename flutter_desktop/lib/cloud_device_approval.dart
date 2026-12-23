/// First sign-in of a phone (owner 2026-12-18): someone types a new username
/// and PIN in the Nohut app, and the POS shows "Yeni cihaz · Onayla?" within
/// seconds. Approving makes the account a member with the chosen role (and,
/// optionally, links it to an employee so Mesai and maaş show their own
/// records). Nothing is approved without this tap.
library;

import 'package:flutter/material.dart';

import 'brand.dart';
import 'notice.dart';

class DeviceLinkRequest {
  DeviceLinkRequest({required this.id, required this.username, required this.role, required this.label,
      this.requestedAt, this.kind = 'account'});
  final String id, username, role, label;
  final DateTime? requestedAt;
  /// 'account': a new person. 'device': a Yönetici / the owner on a new
  /// phone. 'pin_reset': the same, choosing a new PIN (owner 2026-12-20).
  /// For device kinds the POS shows a one-time code after Onayla.
  final String kind;
  bool get isDevice => kind == 'device' || kind == 'pin_reset';

  static DeviceLinkRequest? fromJson(Map<String, dynamic> j) {
    final id = j['requestId'], user = j['username'];
    if (id is! String || user is! String) return null;
    return DeviceLinkRequest(
      id: id,
      username: user,
      role: j['role'] == 'Yönetici' ? 'Yönetici' : 'Personel',
      label: '${j['label'] ?? ''}',
      requestedAt: DateTime.tryParse('${j['requestedAt']}')?.toLocal(),
      kind: const {'device', 'pin_reset'}.contains(j['kind']) ? '${j['kind']}' : 'account',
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

/// Who asks, for what, from which phone and when: the pop-up and the Windows
/// notification say the same.
String deviceRequestDetails(DeviceLinkRequest r) {
  final t = r.requestedAt;
  String two(int v) => v.toString().padLeft(2, '0');
  return [
    'İstek: ${r.kind == 'pin_reset' ? 'Yeni cihaz ve yeni PIN' : r.isDevice ? 'Yeni cihaz' : 'Yeni hesap'}',
    'Yetki: ${r.isDevice ? 'Yönetici' : r.role}',
    if (r.label.isNotEmpty) 'Telefon: ${r.label}',
    if (t != null) 'Saat: ${two(t.day)}.${two(t.month)} · ${two(t.hour)}:${two(t.minute)}',
  ].join('\n');
}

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
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return AlertDialog(
      key: const ValueKey('device-approval-dialog'),
      title: NoticeTitle(r.username, kicker: 'Yeni cihaz girişi', icon: Icons.phonelink_lock_outlined),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          NoticeDetails(deviceRequestDetails(r)),
          const SizedBox(height: 18),
          if (r.isDevice)
            Text('Onaylarsanız bu ekranda 6 haneli bir kod çıkar. Kişi o kodu telefonuna yazınca giriş tamamlanır. '
                'Tanımıyorsanız Reddet’e basın.',
                key: const ValueKey('device-approval-code-note'),
                style: TextStyle(color: muted, fontSize: 12.5))
          else ...[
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
          ],
        ]),
      ),
      actions: [
        TextButton(
          key: const ValueKey('device-approval-reject'),
          style: TextButton.styleFrom(foregroundColor: NohutBrand.danger),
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
          onPressed: () => Navigator.pop(context, r.isDevice
              ? const DeviceLinkDecision.approve(null, null)
              : DeviceLinkDecision.approve(role, employee)),
          icon: const Icon(Icons.check),
          label: const Text('Onayla'),
        ),
      ],
    );
  }
}

/// After "Onayla" on a Yönetici device request: the one-time code the person
/// types on the phone (valid 10 minutes, 5 tries). Shown once, never stored.
class DeviceCodeDialog extends StatelessWidget {
  const DeviceCodeDialog({super.key, required this.username, required this.code});
  final String username, code;
  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return AlertDialog(
      key: const ValueKey('device-code-dialog'),
      title: NoticeTitle('$username onaylandı', tone: NoticeTone.success, kicker: 'ONAYLANDI'),
      content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('Telefona bu kodu yazın:'),
        const SizedBox(height: 14),
        SelectableText('${code.substring(0, 3)} ${code.substring(3)}',
            key: const ValueKey('device-code-value'),
            style: const TextStyle(fontSize: 44, fontWeight: FontWeight.w900, letterSpacing: 6, color: NohutBrand.green)),
        const SizedBox(height: 10),
        Text('10 dakika geçerli · 5 deneme hakkı', style: TextStyle(color: muted)),
      ])),
      actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Tamam'))],
    );
  }
}
