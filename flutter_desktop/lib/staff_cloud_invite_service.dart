/// Production composition for staff first-link, intentionally release-gated.
/// No compile-time flag, preference, or local user action can enable the
/// unreleased path. Changing the gate requires a reviewed source change.
library;

import 'dart:convert';
import 'dart:io';

import 'agent_provisioning.dart';
import 'agent_setup_ui.dart';
import 'cloud_account_link_plan.dart';
import 'cloud_invite_dispatch_guard.dart';
import 'first_sync_ui.dart';
import 'local_accounts.dart';
import 'pos_logic.dart';
import 'pos_store.dart';
import 'staff_cloud_invite_dialog.dart';
import 'supabase_agent_transport.dart';
import 'sync_outbox.dart';
import 'windows_agent_setup.dart';
import 'windows_vault.dart';

// Keep false until reviewed SQL migration, recovery/lifecycle checks,
// #104 recovery and real owner MFA/device activation are verified.
const staffCloudFirstLinkReleased = false;

/// No network, vault reads or DB changes occur when the release gate is shut.
StaffCloudInviteIssuer? releasedStaffCloudInviteIssuer({
  required PosStore store,
  required LocalAuth auth,
  required bool Function() authorityReady,
}) {
  if (!staffCloudFirstLinkReleased || !Platform.isWindows) return null;
  final file = FirstSyncController.agentVaultFile(store.filePath);
  final vault = WindowsVault(file);
  return composeStaffCloudInviteIssuer(
    store: store, auth: auth, authorityReady: authorityReady,
    loadAgent: () => AgentCredentials.load(vault),
    createProvisioner: () => AgentProvisioner(secrets: WindowsAgentSecrets(vault),
      state: FileProvisioningState(File('${file.path}.device'))));
}

/// Shared composition; injection exists for disposable synthetic tests only.
/// The production caller above is the only live application entry point.
StaffCloudInviteIssuer composeStaffCloudInviteIssuer({
  required PosStore store,
  required LocalAuth auth,
  required bool Function() authorityReady,
  required Future<AgentCredentials?> Function() loadAgent,
  required AgentProvisioner Function() createProvisioner,
}) {
  return ({required plan, required revalidate, required email,
      required password, required totpCode}) async {
    final db = store.authDatabase;
    void requireReady() {
      if (!authorityReady() ||
          !outboxEnabled(db) ||
          syncStateValue(db, 'initial_sync_state') != 'active' ||
          syncStateValue(db, 'sync_stopped') == '1' ||
          syncStateValue(db, 'last_sync_error') != null ||
          syncStateValue(db, 'remote_execution_blocked') != null ||
          db.select('SELECT 1 FROM sync_outbox WHERE acked_at IS NULL LIMIT 1').isNotEmpty) {
        throw const ProvisioningException('cloud_sync_not_ready');
      }
    }

    CloudAccountLinkPlan freshPlan() {
      requireReady();
      final uiPlan = revalidate();
      final users = auth.users();
      final matches = users.where((u) => u['userId'] == plan.localUserId).toList();
      if (matches.length != 1) throw const ProvisioningException('cloud_link_stale');
      final live = CloudAccountLinkPlan.prepare(user: matches.single, users: users,
        employees: asMaps(store.read().data['employees']), explicitAlias: plan.cloudUsername);
      for (final candidate in [uiPlan, live]) {
        if (candidate.localUserId != plan.localUserId ||
            candidate.localUsername != plan.localUsername ||
            jsonEncode(candidate.invitationArgs()) != jsonEncode(plan.invitationArgs())) {
          throw const ProvisioningException('cloud_link_stale');
        }
      }
      return live;
    }

    freshPlan();
    final guard = CloudInviteDispatchGuard(db);
    if (guard.status(plan.employeeId) != null) {
      throw const ProvisioningException('cloud_invite_reconciliation_required');
    }
    final AgentCredentials? agent;
    try { agent = await loadAgent(); }
    catch (_) { throw const ProvisioningException('cloud_sync_not_ready'); }
    if (agent == null) throw const ProvisioningException('cloud_sync_not_ready');
    freshPlan();
    final provisioner = createProvisioner();
    try {
      // Provisioner verifies owner, server checkpoint and reserves the
      // employee atomically just before dispatch, with no legacy fallback.
      return await provisioner.issueExistingStaffCloudInvite(agent: agent, plan: plan,
        revalidate: freshPlan, guard: guard, email: email, password: password,
        totpCode: totpCode);
    } finally {
      provisioner.close();
    }
  };
}
