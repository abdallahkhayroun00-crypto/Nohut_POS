// Read-only identity reconciliation for #111.
// Inputs must come from the existing trusted local store and authenticated
// provider identity/profile, not browser form fields. This checker does not
// enroll devices, grant access, create sessions, copy PINs or write anything.
enum OwnerIdentityMatch {
  matched,
  invalidExpectedMapping,
  localOwnerMismatch,
  localEmployeeMismatch,
  cloudOwnerMismatch,
  cloudEmployeeMismatch,
}

OwnerIdentityMatch reconcileOwnerIdentity({
  required List<Map<String,dynamic>> localAccounts,
  required List<Map<String,dynamic>> localEmployees,
  required String expectedLocalUserId,
  required String expectedLocalUsername,
  required String expectedCloudUserId,
  required String expectedCloudUsername,
  required String verifiedProviderUserId,
  required Map<String,dynamic> verifiedCloudProfile,
}) {
  final uuid = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
  final alias = RegExp(r'^[a-z0-9][a-z0-9._-]{2,31}$');
  if (expectedLocalUserId.isEmpty || expectedLocalUsername.trim().isEmpty ||
      !uuid.hasMatch(expectedCloudUserId) ||
      !alias.hasMatch(expectedCloudUsername)) {
    return OwnerIdentityMatch.invalidExpectedMapping;
  }
  final owners = localAccounts.where((u)=>u['isOwner']==true).toList();
  if (owners.length!=1) return OwnerIdentityMatch.localOwnerMismatch;
  final owner = owners.single;
  if (owner['active']!=true || owner['userId']!=expectedLocalUserId ||
      owner['username']!=expectedLocalUsername || owner['role']!='Yönetici' ||
      localAccounts.where((u)=>u['userId']==expectedLocalUserId).length!=1) {
    return OwnerIdentityMatch.localOwnerMismatch;
  }
  final id = owner['employeeId'];
  if (id is! int || id<=0 ||
      localAccounts.where((u)=>u['employeeId']==id).length!=1) {
    return OwnerIdentityMatch.localEmployeeMismatch;
  }
  final employees=localEmployees.where((e)=>e['id']==id).toList();
  if (employees.length!=1 || employees.single['active']!=true) {
    return OwnerIdentityMatch.localEmployeeMismatch;
  }
  if (verifiedProviderUserId!=expectedCloudUserId ||
      verifiedCloudProfile['status']!='ok' ||
      verifiedCloudProfile['is_owner']!=true ||
      verifiedCloudProfile['role']!='Yönetici' ||
      verifiedCloudProfile['username']!=expectedCloudUsername ||
      verifiedCloudProfile['mfa']!=true) {
    return OwnerIdentityMatch.cloudOwnerMismatch;
  }
  final cloudId=verifiedCloudProfile['employee_id'];
  if (cloudId is! int || cloudId!=id) return OwnerIdentityMatch.cloudEmployeeMismatch;
  return OwnerIdentityMatch.matched;
}
