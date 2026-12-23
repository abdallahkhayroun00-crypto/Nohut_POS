import 'package:flutter/material.dart';
import 'package:nohut_core/reservation_rules.dart' show staffMaxParty;

import 'brand.dart';
import 'customer_accounts.dart';
import 'pos_logic.dart';

/// Saved customers matching what staff typed so far: a few phone digits
/// ("0537") or part of the name. Phone keys compare on the last ten digits so
/// `+90 537…` and `0537…` are the same person (owner 2026-12-18).
List<Json> matchingCustomers(
  List<Json> customers,
  String phoneText,
  String nameText, {
  int limit = 5,
}) {
  var digits = customerPhoneKey(phoneText);
  if (digits.startsWith('90') && digits.length > 10)
    digits = digits.substring(2);
  if (digits.startsWith('0')) digits = digits.substring(1);
  final name = customerNameKey(nameText);
  if (digits.length < 3 && name.length < 2) return const [];
  return customers
      .where((c) {
        final key = customerPhoneKey('${c['phone'] ?? ''}');
        final byPhone = digits.length >= 3 && key.contains(digits);
        final byName =
            digits.length < 3 &&
            name.length >= 2 &&
            customerNameKey('${c['name'] ?? ''}').contains(name);
        return byPhone || byName;
      })
      .take(limit)
      .toList();
}

/// One form for a new staff booking (+ Masa Siparişi → Rezervasyon) and for
/// Düzenle on an existing one. Returns `{name, phone, date, time, party,
/// tables, source, note, customerId?}` or null when cancelled.
Future<Json?> showReservationForm(
  BuildContext context, {
  required List<Json> customers,
  Json initial = const {},
  String title = 'Rezervasyon Bilgisi',
  String action = 'Tamam',
  int tableCount = 5,
}) {
  final name = TextEditingController(text: '${initial['name'] ?? ''}');
  final phone = TextEditingController(text: '${initial['phone'] ?? ''}');
  final contact = TextEditingController(text: '${initial['contact'] ?? ''}');
  final today = DateTime.now()
      .toUtc()
      .add(const Duration(hours: 3))
      .toIso8601String()
      .substring(0, 10);
  final date = TextEditingController(text: '${initial['date'] ?? today}');
  final time = TextEditingController(text: '${initial['time'] ?? ''}');
  final note = TextEditingController(text: '${initial['note'] ?? ''}');
  var party = (initial['party'] as int?) ?? 2;
  final partyText = TextEditingController();
  final tables = <int>{
    ...((initial['tables'] as List?) ?? const []).cast<int>(),
  };
  var from = '${initial['source'] ?? 'Telefon'}';
  if (!const ['Telefon', 'WhatsApp', 'Instagram', 'Yerinde'].contains(from))
    from = 'Telefon';
  int? customerId = initial['customerId'] as int?;
  var picked = customerId != null;
  String? error;
  return showDialog<Json>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        final suggestions = picked
            ? const <Json>[]
            : matchingCustomers(customers, phone.text, name.text);
        bool valid() {
          final d = DateTime.tryParse(date.text.trim());
          // Instagram / walk-in bookings may come without a number.
          final phoneOk = customerPhoneKey(phone.text).length >= 10 ||
              (phone.text.trim().isEmpty && (from == 'Instagram' || from == 'Yerinde'));
          return name.text.trim().isNotEmpty &&
              phoneOk &&
              d != null &&
              RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(time.text.trim());
        }

        return AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 540,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const ValueKey('reservation-phone'),
                    controller: phone,
                    keyboardType: TextInputType.phone,
                    autofocus: initial.isEmpty,
                    decoration: InputDecoration(
                      labelText: from == 'Instagram' || from == 'Yerinde' ? 'Telefon (isteğe bağlı)' : 'Telefon *',
                      prefixIcon: Icon(Icons.phone_outlined),
                      hintText: '0537 … yazın, kayıtlı müşteri çıkar',
                    ),
                    onChanged: (_) => update(() {
                      picked = false;
                      customerId = null;
                    }),
                  ),
                  if (suggestions.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Material(
                        color: NohutBrand.warningSoft,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: const BorderSide(color: NohutBrand.warningLine),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            for (final c in suggestions)
                              ListTile(
                                dense: true,
                                leading: const Icon(
                                  Icons.person_search_outlined,
                                  color: NohutBrand.green,
                                ),
                                title: Text(
                                  '${c['name']}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                subtitle: Text('${c['phone']}'),
                                trailing: const Text(
                                  'Seç',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: NohutBrand.green,
                                  ),
                                ),
                                onTap: () => update(() {
                                  name.text = '${c['name']}';
                                  phone.text = '${c['phone']}';
                                  customerId = c['id'] as int?;
                                  picked = true;
                                }),
                              ),
                          ],
                        ),
                      ),
                    ),
                  if (picked && customerId != null)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text(
                        'Kayıtlı müşteri seçildi · geçmiş bu numaraya bağlanır',
                        style: TextStyle(
                          color: NohutBrand.green,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: name,
                    decoration: const InputDecoration(
                      labelText: 'Misafir adı *',
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                    onChanged: (_) => update(() {}),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: date,
                          decoration: const InputDecoration(
                            labelText: 'Tarih (YYYY-AA-GG) *',
                          ),
                          onChanged: (_) => update(() {}),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: time,
                          decoration: const InputDecoration(
                            labelText: 'Saat (SS:DD) *',
                            hintText: '19:30',
                          ),
                          onChanged: (_) => update(() {}),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Text('Kişi sayısı'),
                      const Spacer(),
                      IconButton.outlined(
                        onPressed: party > 1
                            ? () => update(() => party--)
                            : null,
                        icon: const Icon(Icons.remove),
                      ),
                      SizedBox(
                        width: 64,
                        // Big groups: type the number instead of pressing +.
                        child: TextField(
                          key: const ValueKey('reservation-party'),
                          controller: partyText..text = '$party'..selection = TextSelection.collapsed(offset: '$party'.length),
                          textAlign: TextAlign.center,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(isDense: true, border: InputBorder.none),
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                          onChanged: (v) {
                            final n = int.tryParse(v.trim());
                            if (n != null && n >= 1 && n <= staffMaxParty) update(() => party = n);
                          },
                        ),
                      ),
                      IconButton.outlined(
                        onPressed: party < staffMaxParty
                            ? () => update(() => party++)
                            : null,
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Masa(lar)',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const Text(
                    'İsterseniz boş bırakın: masa, misafir gelince seçilir.',
                    style: TextStyle(fontSize: 12.5, color: Colors.black54),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (var t = 1; t <= tableCount; t++)
                        FilterChip(
                          label: Text('Masa $t'),
                          selected: tables.contains(t),
                          onSelected: (on) => update(
                            () => on ? tables.add(t) : tables.remove(t),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: from,
                    decoration: const InputDecoration(labelText: 'Kaynak'),
                    items: [
                      for (final s in [
                        'Telefon',
                        'WhatsApp',
                        'Instagram',
                        'Yerinde',
                      ])
                        DropdownMenuItem(value: s, child: Text(s)),
                    ],
                    onChanged: (v) => update(() => from = v!),
                  ),
                  if (from == 'Instagram') ...[
                    const SizedBox(height: 10),
                    TextField(
                      key: const ValueKey('reservation-instagram'),
                      controller: contact,
                      maxLength: 60,
                      decoration: const InputDecoration(
                        labelText: 'Instagram adı',
                        hintText: '@kullaniciadi · numara yoksa telefon boş kalabilir',
                        prefixIcon: Icon(Icons.alternate_email),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: note,
                    maxLength: 300,
                    decoration: const InputDecoration(
                      labelText: 'Not (isteğe bağlı)',
                    ),
                  ),
                  if (error != null)
                    Text(
                      error!,
                      style: const TextStyle(
                        color: NohutBrand.danger,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Vazgeç'),
            ),
            FilledButton(
              onPressed: !valid()
                  ? null
                  : () {
                      final t = time.text.trim(), d = date.text.trim();
                      if (DateTime.tryParse('${d}T$t:00') == null) {
                        update(
                          () => error = 'Tarih YYYY-AA-GG, saat SS:DD olmalı.',
                        );
                        return;
                      }
                      Navigator.pop(ctx, {
                        'name': name.text.trim(),
                        'phone': phone.text.trim(),
                        'date': d,
                        'time': t,
                        'party': party,
                        'tables': (tables.toList()..sort()),
                        'source': from,
                        'note': note.text.trim(),
                        'contact': from == 'Instagram' ? contact.text.trim() : '',
                        'customerId': ?customerId,
                      });
                    },
              child: Text(action),
            ),
          ],
        );
      },
    ),
  );
}
