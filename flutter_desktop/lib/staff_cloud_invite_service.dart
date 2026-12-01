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
import 'staff_cloud_invite_inspection.dart';
import 'staff_cloud_invite_renewal.dart';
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

/// Inspection shares the release gate but not the issuance readiness rule:
/// stopped sync may be diagnosed without advancing ACK or clearing a guard.
/// The server still checks the current live agent and registered owner device.
StaffCloudInviteInspector? releasedStaffCloudInviteInspector({
  required PosStore store,
  required LocalAuth auth,
}) {
  if (!staffCloudFirstLinkReleased || !Platform.isWindows) return null;
  return ({required plan,required revalidate,required email,
    required password,required totpCode}) async {
    void verifyLocal() {
      final uiPlan=revalidate();
      final users=auth.users();
      final matches=users.where((u)=>u['userId']==plan.localUserId).toList();
      if(matches.length!=1)throw const ProvisioningException('cloud_link_stale');
      final live=CloudAccountLinkPlan.prepare(user:matches.single,users:users,
        employees:asMaps(store.read().data['employees']),explicitAlias:plan.cloudUsername);
      for(final candidate in [uiPlan,live]){
        if(candidate.localUserId!=plan.localUserId ||
          candidate.localUsername!=plan.localUsername ||
          jsonEncode(candidate.invitationArgs())!=jsonEncode(plan.invitationArgs())){
          throw const ProvisioningException('cloud_link_stale');
        }
      }
    }
    verifyLocal();
    final file=FirstSyncController.agentVaultFile(store.filePath);
    final vault=WindowsVault(file);
    final AgentCredentials? agent;
    try {agent=await AgentCredentials.load(vault);}
    catch(_){throw const ProvisioningException('cloud_sync_not_ready');}
    final epoch=syncStateValue(store.authDatabase,'authority_epoch');
    if(agent==null||epoch==null||
        epoch.replaceAll('-','').toLowerCase()!=agent.authorityEpoch.replaceAll('-','').toLowerCase()||
        syncStateValue(store.authDatabase,'remote_execution_blocked')!=null){
      throw const ProvisioningException('cloud_sync_not_ready');
    }
    verifyLocal();
    final p=AgentProvisioner(secrets:WindowsAgentSecrets(vault),
      state:FileProvisioningState(File('${file.path}.device')));
    try{
      final status=await p.inspectExistingStaffCloudInvite(agent:agent,plan:plan,
        email:email,password:password,totpCode:totpCode);
      verifyLocal();
      return status;
    }finally{p.close();}
  };
}

/// Explicit renewal has the same closed release gate as initial issuance.
/// Both preview and confirmation re-read the local identity and sync fence.
/// The transport reserves the exact previous generation before mutation.
StaffCloudInviteRenewal? releasedStaffCloudInviteRenewal({
  required PosStore store,
  required LocalAuth auth,
  required bool Function() authorityReady,
}) {
  if (!staffCloudFirstLinkReleased || !Platform.isWindows) return null;
  final file=FirstSyncController.agentVaultFile(store.filePath);
  final vault=WindowsVault(file);
  final guard=CloudInviteDispatchGuard(store.authDatabase);
  CloudAccountLinkPlan fresh(CloudAccountLinkPlan plan,CloudAccountLinkPlan Function() revalidate){
    final db=store.authDatabase;
    if(!authorityReady()||!outboxEnabled(db)||syncStateValue(db,'initial_sync_state')!='active'||
      syncStateValue(db,'sync_stopped')=='1'||syncStateValue(db,'last_sync_error')!=null||
      syncStateValue(db,'remote_execution_blocked')!=null||
      db.select('SELECT 1 FROM sync_outbox WHERE acked_at IS NULL LIMIT 1').isNotEmpty){
      throw const ProvisioningException('cloud_sync_not_ready');
    }
    if(!const {'issued','dispatch_started'}.contains(guard.status(plan.employeeId))){
      throw const ProvisioningException('cloud_invite_reconciliation_required');
    }
    final ui=revalidate(),users=auth.users();
    final matches=users.where((u)=>u['userId']==plan.localUserId).toList();
    if(matches.length!=1)throw const ProvisioningException('cloud_link_stale');
    final live=CloudAccountLinkPlan.prepare(user:matches.single,users:users,
      employees:asMaps(store.read().data['employees']),explicitAlias:plan.cloudUsername);
    for(final candidate in [ui,live]){
      if(candidate.localUserId!=plan.localUserId||candidate.localUsername!=plan.localUsername||
        jsonEncode(candidate.invitationArgs())!=jsonEncode(plan.invitationArgs())){
        throw const ProvisioningException('cloud_link_stale');
      }
    }
    return live;
  }
  Future<AgentCredentials> load() async{
    final AgentCredentials? agent;
    try{agent=await AgentCredentials.load(vault);}
    catch(_){throw const ProvisioningException('cloud_sync_not_ready');}
    final epoch=syncStateValue(store.authDatabase,'authority_epoch');
    if(agent==null||epoch==null||epoch.replaceAll('-','').toLowerCase()!=
      agent.authorityEpoch.replaceAll('-','').toLowerCase()){
      throw const ProvisioningException('cloud_sync_not_ready');
    }
    return agent;
  }
  AgentProvisioner provisioner()=>AgentProvisioner(secrets:WindowsAgentSecrets(vault),
    state:FileProvisioningState(File('${file.path}.device')));
  return (
    preview:({required plan,required revalidate,required email,required password,required totpCode})async{
      fresh(plan,revalidate);
      final agent=await load();
      fresh(plan,revalidate);
      final p=provisioner();
      try{
        final result=await p.previewExistingStaffInviteRenewal(agent:agent,plan:plan,
          email:email,password:password,totpCode:totpCode);
        fresh(plan,revalidate);
        if(guard.renewalStatus(plan.employeeId,result.inviteId)!=null){
          throw const ProvisioningException('cloud_invite_reconciliation_required');
        }
        return result;
      }finally{p.close();}
    },
    renew:({required plan,required revalidate,required expectedInviteId,required confirmed,
      required email,required password,required totpCode})async{
      if(!confirmed)throw const ProvisioningException('cloud_invite_reconciliation_required');
      fresh(plan,revalidate);
      final agent=await load();
      fresh(plan,revalidate);
      final p=provisioner();
      try{
        return await p.renewExistingStaffCloudInvite(agent:agent,plan:plan,
          revalidate:()=>fresh(plan,revalidate),guard:guard,expectedInviteId:expectedInviteId,
          confirmed:confirmed,email:email,password:password,totpCode:totpCode);
      }finally{p.close();}
    },
  );
}
