-- Scope timeout exclusively to the existing authenticated, bounded promotion RPC.
-- Preserve function body, owner, ACL, migration data, and global role settings.
alter function public.nohut_agent_promote_initial_sync_chunk(text, uuid, integer, text, integer) set statement_timeout = '15s';
notify pgrst, 'reload schema';
