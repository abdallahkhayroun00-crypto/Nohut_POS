import 'package:flutter/material.dart';

import 'pin_pad.dart';
import 'style.dart';

/// Someone to tap on the sign-in screen (owner 2026-12-22): photo, then PIN.
class SignInPerson {
  const SignInPerson({required this.username, required this.name, this.photo});
  final String username, name;
  final String? photo;
  static List<SignInPerson> list(Object? raw) => [
    for (final j in raw is List ? raw : const []) if (j is Map && '${j['username'] ?? ''}'.isNotEmpty)
      SignInPerson(username: '${j['username']}', photo: j['photoUrl'] as String?,
        name: '${j['name'] ?? ''}'.trim().isEmpty ? '${j['username']}' : '${j['name']}'.trim())];
}

class PeoplePicker extends StatelessWidget {
  const PeoplePicker({super.key, required this.people, required this.onPick});
  final List<SignInPerson> people;
  final ValueChanged<SignInPerson> onPick;

  @override
  Widget build(BuildContext context) => Wrap(alignment: WrapAlignment.center, spacing: 16, runSpacing: 14, children: [
    for (final p in people) SizedBox(width: 124, child: InkWell(
      key: ValueKey('person-${p.username}'), borderRadius: BorderRadius.circular(20), onTap: () => onPick(p),
      child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Column(children: [
        SignInPicture(photo: p.photo, name: p.name, size: 100, letter: true),
        const SizedBox(height: 10),
        Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: context.nohut.heading, height: 1.15)),
      ])))),
  ]);
}
