import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'browser_storage.dart';
import 'main.dart' show NohutPersonelApp;
import 'manager_main.dart' show NohutOwnerApp;
import 'style.dart';
import 'web_sign_in.dart';

/// One restaurant browser app for everyone (served by Windows at /app/):
/// "Kim olarak giriyorsunuz?" picks Personel or Yönetim, both in one download.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  useBrowserStorageIfNeeded();
  runApp(const NohutWebApp());
}

class NohutWebApp extends StatefulWidget {
  const NohutWebApp({super.key});
  @override
  State<NohutWebApp> createState() => _NohutWebAppState();
}

class _NohutWebAppState extends State<NohutWebApp> {
  static const _key = 'web_role';
  final _storage = const FlutterSecureStorage();
  String? role;
  bool askRole = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final asked = Uri.base.queryParameters['rol'];
    String? saved;
    try {
      saved = await _storage.read(key: _key);
    } catch (_) {}
    final next = asked == 'yonetici' || asked == 'personel' ? asked! : saved == 'yonetici' ? 'yonetici' : 'personel';
    if (mounted) setState(() => role = next);
  }

  void _switch(String next, String username) {
    WebSignIn.carriedUsername = username;
    _storage.write(key: _key, value: next).catchError((_) {});
    setState(() {
      role = next;
      askRole = false;
    });
  }

  Widget _gate(String current, WebLogin login) =>
      WebSignIn(role: current, login: login, onRole: _switch, askRole: askRole);

  @override
  Widget build(BuildContext context) {
    final r = role;
    if (r == null) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: NohutStyle.theme,
        darkTheme: NohutStyle.darkTheme,
        home: const Scaffold(body: Center(child: CircularProgressIndicator())),
      );
    }
    return r == 'yonetici'
        ? NohutOwnerApp(key: const ValueKey('yonetim'), signIn: (login) => _gate('yonetici', login))
        : NohutPersonelApp(key: const ValueKey('personel'), signIn: (login) => _gate('personel', login));
  }
}
