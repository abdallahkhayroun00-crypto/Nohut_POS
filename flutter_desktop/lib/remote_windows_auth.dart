/// Authentication boundary for a remote Windows terminal. The adapter must
/// verify identity and trusted-device status on the server, never locally.
library;

enum RemoteLoginStatus { authenticated, verificationRequired, refused, unavailable }

enum RemoteVerificationKind { ownerTotp, deviceApproval }

class RemoteLoginResult {
  const RemoteLoginResult(this.status, {this.verification});
  final RemoteLoginStatus status;
  final RemoteVerificationKind? verification;
}

/// Implementations own short-lived challenges and secure device sessions.
/// No PIN/password or token is persisted by the widget.
abstract interface class RemoteWindowsAuth {
  Future<RemoteLoginResult> login(String identifier, String pin);
  Future<RemoteLoginResult> verifyOwner(String password, String totp, {String? email});
  Future<RemoteLoginResult> checkDeviceApproval();
  Future<void> cancel();
}

bool validRemoteIdentifier(String value) {
  final v = value.trim();
  return v.isNotEmpty && v.length <= 254 && !RegExp(r'[\x00-\x20\x7f]').hasMatch(v);
}

bool validRemotePin(String value) => RegExp(r'^[0-9]{5}$').hasMatch(value);
bool validRemoteTotp(String value) => RegExp(r'^[0-9]{6}$').hasMatch(value);
