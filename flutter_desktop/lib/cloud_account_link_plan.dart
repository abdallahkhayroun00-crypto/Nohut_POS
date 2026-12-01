/// Read-only preparation of a cloud invitation from an existing local user.
/// Never read/export credential verifiers, device tokens or session records.
library;

import 'permission_catalogue.g.dart';

class CloudAccountLinkException implements Exception {
  const CloudAccountLinkException(this.code);
  final String code;
}

class CloudAccountLinkPlan {
  CloudAccountLinkPlan._(this.localUserId, this.localUsername, this.cloudUsername,
      this.employeeId, this.role, List<String> grants)
      : grants = List.unmodifiable(grants);
  final String localUserId, localUsername, cloudUsername, role;
  final int employeeId;
  final List<String> grants;

  static final _username = RegExp(r'^[a-z0-9][a-z0-9._-]{2,31}$');
  static const _roles = {'Personel', 'Müdür', 'Muhasebe', 'Yönetici'};

  /// Requires an explicit alias if the existing name is not cloud-compatible.
  /// Never transliterate names globally or allocate a new employee ID.
  factory CloudAccountLinkPlan.prepare({
    required Map<String, dynamic> user,
    required List<Map<String, dynamic>> users,
    required List<Map<String, dynamic>> employees,
    String? explicitAlias,
  }) {
    if (user['isOwner'] != false || user['active'] != true) {
      throw const CloudAccountLinkException('not_active_staff');
    }
    final id = user['employeeId'], localName = user['username'];
    final role = user['role'], localId = user['userId'];
    if (id is! int || id <= 0 || localId is! String || localId.isEmpty ||
        localName is! String || !_roles.contains(role) || role is! String) {
      throw const CloudAccountLinkException('invalid_local_link');
    }
    final profiles = employees.where((e) => e['id'] == id).toList();
    final accounts = users.where((u) => u['userId'] == localId).toList();
    if (profiles.length != 1 ||
        users.where((u) => u['employeeId'] == id).length != 1 ||
        accounts.length != 1) {
      throw const CloudAccountLinkException('ambiguous_employee');
    }
    // This is a single auth account, not the persisted POS state root.
    final liveAccount = accounts.single;
    if (profiles.single['active'] != true || liveAccount['active'] != true ||
        liveAccount['isOwner'] != false || liveAccount['employeeId'] != id ||
        liveAccount['username'] != localName || liveAccount['role'] != role) {
      throw const CloudAccountLinkException('stale_or_inactive_link');
    }
    final currentGrants = liveAccount['grants'];
    final displayedGrants = user['grants'];
    if (currentGrants is! List || displayedGrants is! List ||
        currentGrants.length != displayedGrants.length ||
        !currentGrants.toSet().containsAll(displayedGrants) ||
        !displayedGrants.toSet().containsAll(currentGrants)) {
      throw const CloudAccountLinkException('stale_or_inactive_link');
    }
    final alias = (explicitAlias ?? localName).trim().toLowerCase();
    if (!_username.hasMatch(alias)) {
      throw const CloudAccountLinkException('invalid_cloud_alias');
    }
    // Reject collision with any other local account, active or inactive.
    // Cloud uniqueness is separately enforced by the existing server RPC.
    if (users.any((u) => u['userId'] != localId &&
        '${u['username']}'.trim().toLowerCase() == alias)) {
      throw const CloudAccountLinkException('alias_collision');
    }
    final raw = user['grants'];
    if (raw is! List || raw.any((g) => g is! String ||
        !permissionCatalogue.containsKey(g))) {
      throw const CloudAccountLinkException('unknown_grants');
    }
    // Preserve the explicit permissions, never reapply a broader role default.
    // Fail closed on unexpected owner-only grants.
    if (raw.any((g) => permissionCatalogue[g]?.sensitivity == 'ownerOnly')) {
      throw const CloudAccountLinkException('owner_only_grant');
    }
    final grants = raw.cast<String>().toSet().toList()..sort();
    return CloudAccountLinkPlan._(localId, localName, alias, id, role, grants);
  }

  /// Exact arguments of the existing owner + aal2 protected cloud invite RPC.
  /// Must only be sent after independently verifying owner and restaurant.
  Map<String, Object?> invitationArgs() => {
    'p_username': cloudUsername,
    'p_pos_employee_id': employeeId,
    'p_role_template': role,
    'p_grants': List<String>.of(grants),
    'p_expires_hours': 72,
  };
}
