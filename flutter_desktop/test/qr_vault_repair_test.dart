// Local QR publisher access code: an unreadable DPAPI file is reported with
// the operation and Win32 code, set aside (never deleted) and replaced.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/qr_publisher_client.dart';
import 'package:nohut_falafel_desktop/windows_vault.dart';

class _BrokenThenFresh extends WindowsVault {
  _BrokenThenFresh(super.file);
  Map<String, dynamic>? saved;
  bool broken = true;
  @override
  Future<Map<String, dynamic>?> load() async {
    if (broken) throw VaultException('decrypt', 13);
    return saved;
  }

  @override
  Future<void> save(Map<String, dynamic> fields) async {
    saved = fields;
    broken = false;
  }
}

void main() {
  test('VaultException names the operation and the Win32 code, no secret', () {
    final e = VaultException('decrypt', 13);
    expect(e, isA<FormatException>());
    expect(e.message, contains('açma'));
    expect(e.message, contains('Win32 13'));
    expect(VaultException('encrypt', 5).message, contains('yazma'));
  });

  test('unreadable token file: set aside, fresh code made, repair reported', () async {
    final dir = Directory.systemTemp.createTempSync('nohut-qrvault');
    try {
      final file = File('${dir.path}/qr-publisher-credentials.dpapi')..writeAsStringSync('opaque-old');
      final vault = _BrokenThenFresh(file);
      final client = QrPublisherClient('${dir.path}/db', vaultOverride: vault);
      final code = await client.localAccessCode();
      expect(code.length, greaterThanOrEqualTo(32));
      expect(vault.saved!['token'], code);
      expect(file.existsSync(), isFalse, reason: 'moved aside');
      final kept = dir.listSync().whereType<File>().where((f) => f.path.contains('.unreadable-')).toList();
      expect(kept, hasLength(1));
      expect(kept.single.readAsStringSync(), 'opaque-old');
      expect(client.lastRepair, contains('yanına ayrıldı'));
      expect(client.lastRepair, contains('Win32 13'));
      expect(await client.localAccessCode(), code, reason: 'stable afterwards');
    } finally {
      dir.deleteSync(recursive: true);
    }
  });
}
