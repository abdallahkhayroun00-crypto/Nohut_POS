import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/local_accounts.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/staff_cloud_invite_service.dart';

void main() {
  test('production release gate does not read authority or mutate local data', () {
    final dir = Directory.systemTemp.createTempSync('nohut-staff-release-');
    final store = PosStore(databaseFile: '${dir.path}/synthetic.sqlite3');
    try {
      final auth = LocalAuth(store.authDatabase);
      final before = store.read().revision;
      expect(staffCloudFirstLinkReleased, isFalse);
      final issuer = releasedStaffCloudInviteIssuer(store: store, auth: auth,
        authorityReady: () => throw StateError('Release gate must not call readiness'));
      expect(issuer, isNull);
      expect(store.read().revision, before);
      expect(auth.users(), isEmpty);
    } finally {
      store.dispose();
      dir.deleteSync(recursive: true);
    }
  });
}
