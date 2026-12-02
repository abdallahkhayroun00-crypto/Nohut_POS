/// Authentication boundary for a remote Windows terminal. The adapter must
/// verify identity and trusted-device status on the server, never locally.
library;

enum RemoteLoginStatus { authenticated, verificationRequired, refused, unavailable }

enum RemoteVerificationKind { ownerTotp, deviceApproval, deviceConfirmation }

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

/// Review-only presentation capability. The adapter must independently
/// authenticate the account and validate its pending device challenge.
/// A code must never be compared in the UI or substitute for provider auth.
/// No production adapter implements this capability yet.
abstract interface class WindowsDeviceConfirmation {
  Future<RemoteLoginResult> confirmNewDevice(String code);
}

/// Optional remembered-account capability. The display name is not proof of
/// authentication; resumeWithPin must validate the trusted device and PIN.
abstract interface class RememberedWindowsAuth {
  Future<String?> rememberedUsername();
  Future<RemoteLoginResult> resumeWithPin(String pin);
}

/// Optional synchronous check of the exact session opened by a successful PIN.
/// This is a UI revalidation hook, not a replacement for operation authorization.
abstract interface class WindowsSessionRevalidation {
  bool sessionStillAuthorized();
}

/// Optional capability; recovery must verify fresh provider password + TOTP.
abstract interface class RemotePinRecovery {
  Future<RemoteLoginResult> recoverPin(String identifier, String newPin,
      String password, String totp, {String? email});
}

bool validNewRemotePin(String value) =>
    validRemotePin(value) &&
    !RegExp(r'^(.)\1{4}$').hasMatch(value) &&
    !'0123456789'.contains(value) &&
    !'9876543210'.contains(value) &&
    !const {'12121','10101','11211','12321','69696','13579','24680'}.contains(value);

bool validRemoteIdentifier(String value) {
  final v = value.trim();
  return v.isNotEmpty && v.length <= 254 && !RegExp(r'[\x00-\x20\x7f]').hasMatch(v);
}

bool validRemotePin(String value) => RegExp(r'^[0-9]{5}$').hasMatch(value);
bool validRemoteTotp(String value) => RegExp(r'^[0-9]{6}$').hasMatch(value);
