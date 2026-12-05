/// Which role this Windows installation plays (owner decision, #111).
///
/// Only the primary restaurant PC may run the authoritative store, restore,
/// backups, LAN server, printer, delivery polling, QR publisher and cloud
/// sync. Every additional PC runs the same shell with a fenced in-memory
/// mirror and none of those services.
enum DesktopAuthority {
  primary,
  secondary;

  bool get runsAuthorityServices => this == DesktopAuthority.primary;

  /// `--secondary` selects the additional-PC role; anything else is primary,
  /// so an existing installation can never lose its authority by accident.
  static DesktopAuthority fromArguments(List<String> arguments) =>
      arguments.contains('--secondary')
          ? DesktopAuthority.secondary
          : DesktopAuthority.primary;
}
