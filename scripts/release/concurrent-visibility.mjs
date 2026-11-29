// Independent race regression; synthetic localhost database ONLY. No migrations
// are changed. A scheduling hook temporarily wraps the existing gate, retaining
// its exact decision, while a second connection promotes the next generation.
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
const { Client } = createRequire(new URL('../../supabase/ci/package.json', import.meta.url))('pg');
const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
const host = process.env.PGHOST ?? '127.0.0.1';
const database = process.env.PGDATABASE ?? '';
if (process.env.NOHUT_SYNTHETIC_TEST !== '1' ||
    !['127.0.0.1', '::1'].includes(host) ||
    !/^synthetic_release_visibility_[a-z0-9_]+$/.test(database)) {
  throw new Error('Explicit synthetic flag, loopback host and disposable synthetic_release_visibility_* database required');
}
const config = { host, port: Number(process.env.PGPORT ?? 5432), database,
  user: process.env.PGUSER ?? 'postgres', connectionTimeoutMillis: 5000 };
const restaurant = 'c1000000-0000-4000-8000-000000000001';
const migration = 'c1000000-0000-4000-8000-000000000021';
const device = 'c1000000-0000-4000-8000-000000000042';
const claims = JSON.stringify({ sub: 'c1000000-0000-4000-8000-000000000041',
  session_id: 'c1000000-0000-4000-8000-000000000043', role: 'authenticated' });
const clients = [];
async function connect() {
  const client = new Client(config); await client.connect(); clients.push(client);
  await client.query("set statement_timeout='15000'");
  return client;
}

let owner, reader, writer, wrapped = false, reading, promoting;
try {
  owner = await connect(); reader = await connect(); writer = await connect();
  const existing = await owner.query('select count(*)::int n from nohut_private.restaurants');
  assert.equal(existing.rows[0].n, 0, 'Use a fresh migrated disposable database');
  // Reuse the audited manifest/batch fixture, stopping before promotion.
  const fixture = readFileSync(new URL('./fixtures/partial-import-visibility.sql', import.meta.url), 'utf8');
  const split = fixture.indexOf('  -- Promote 1 batch');
  assert.ok(split > 0, 'Snapshot fixture preparation marker required');
  await owner.query(fixture.slice(0, split) + `
    insert into nohut_private.authority_epochs(restaurant_id,authority_epoch,retired_at)
      values(r1,'c1000000-0000-4000-8000-000000000012',clock_timestamp());
    insert into nohut_private.sync_migrations(restaurant_id,migration_id,authority_epoch,snapshot_revision,snapshot_seq,schema_version,manifest_sha256,status)
      values(r1,'c1000000-0000-4000-8000-000000000022','c1000000-0000-4000-8000-000000000012',1,1,1,repeat('a',64),'active');
    perform nohut_private.apply_employee_projection(r1,1,'[{"id":1,"name":"Verified Old Generation","active":true,"payrollEligible":false}]');
    insert into nohut_private.app_users(user_id,restaurant_id,username,role_template,is_owner,active,pos_employee_id,permission_version)
      values('c1000000-0000-4000-8000-000000000041',r1,'synthetic_race_owner','Yönetici',true,true,1,1);
    perform nohut_private.enroll_device('c1000000-0000-4000-8000-000000000041','c1000000-0000-4000-8000-000000000042','c1000000-0000-4000-8000-000000000043','personel','Synthetic race phone');
    assert nohut_private.authorize('c1000000-0000-4000-8000-000000000041','c1000000-0000-4000-8000-000000000043','c1000000-0000-4000-8000-000000000042','personel','shifts.self',1)='ok';
    assert nohut_private.is_projection_snapshot_visible(r1);
    end $$;commit;`);
  // Instrument scheduling only, not the value or authorization decision. The
  // original function, its permissions and any transaction locks remain intact.
  await owner.query(`begin;
    alter function nohut_private.is_projection_snapshot_visible(uuid) rename to re07_original_visibility;
    create function nohut_private.is_projection_snapshot_visible(p uuid) returns boolean
    language plpgsql stable security invoker set search_path='' as $$
    declare visible boolean; begin
      visible:=nohut_private.re07_original_visibility(p);
      if current_setting('nohut.test.pause_gate',true)='1' then
        perform pg_catalog.pg_advisory_lock(9077001);
        perform pg_catalog.pg_advisory_unlock(9077001);
      end if;
      return visible;
    end $$; commit;`);
  wrapped = true;
  await owner.query('select pg_advisory_lock(9077001)');
  await reader.query('begin'); await reader.query('set local role authenticated');
  await reader.query("select set_config('request.jwt.claims',$1,true),set_config('nohut.test.pause_gate','1',true)", [claims]);
  const readerPid = (await reader.query('select pg_backend_pid() pid')).rows[0].pid;
  const writerPid = (await writer.query('select pg_backend_pid() pid')).rows[0].pid;
  reading = reader.query('select public.nohut_workforce_own_week($1,\'personel\',1,\'2026-11-23\') result', [device])
    .then(r => ({ result: r.rows[0].result }), error => ({ error }));
  let paused = false;
  for (let i = 0; i < 250; i++) {
    const state = (await owner.query('select wait_event from pg_stat_activity where pid=$1', [readerPid])).rows[0];
    if (state?.wait_event === 'advisory') { paused = true; break; }
    await delay(20);
  }
  assert.ok(paused, 'Reader must reach the post-decision scheduling barrier');
  const manifest = (await owner.query('select manifest_sha256 from nohut_private.sync_migrations where migration_id=$1', [migration])).rows[0].manifest_sha256;
  let writerDone = false;
  promoting = writer.query('select public.nohut_agent_promote_initial_sync_chunk($1,$2,2,$3,1) result', ['7'.repeat(64), migration, manifest])
    .then(r => { writerDone = true; return { result: r.rows[0].result }; }, error => { writerDone = true; return { error }; });
  let writerBlocked = false;
  for (let i = 0; i < 250 && !writerDone; i++) {
    const state = (await owner.query('select wait_event_type from pg_stat_activity where pid=$1', [writerPid])).rows[0];
    if (state?.wait_event_type === 'Lock') { writerBlocked = true; break; }
    await delay(20);
  }
  assert.ok(writerDone || writerBlocked, 'Must establish writer completion or serialization before resuming reader');
  const completedBeforeResume = writerDone;
  await owner.query('select pg_advisory_unlock(9077001)');
  const read = await reading; await reader.query('rollback');
  const promotion = await promoting;
  if (promotion.error) throw promotion.error;
  const status = (await owner.query('select status from nohut_private.sync_migrations where migration_id=$1', [migration])).rows[0].status;
  assert.equal(status, 'verifying', 'Test must never activate the new snapshot');
  console.log(JSON.stringify({ owner: config.user, writerCommittedBeforeReadResumed: completedBeforeResume,
    writerBlocked, migrationStatus: status, employee: read.result?.employee, readError: read.error?.code }));
  if (read.error) assert.ok(['42501', '55000'].includes(read.error.code), 'Only documented denial/prerequisite errors are safe');
  else assert.equal(read.result?.employee?.name, 'Verified Old Generation',
    'RE-07B: concurrent read crossed a valid visibility decision into an unactivated generation');
  console.log('PASS concurrent generation visibility');
} catch (error) {
  console.error(`FAIL: ${error.message}`); process.exitCode = 1;
} finally {
  // Restore only the scheduling hook in this test DB. Keep synthetic fixture
  // facts for inspection; never drop arbitrary databases or real records.
  if (owner) await owner.query('select pg_advisory_unlock_all()').catch(() => {});
  if (reading) await reading;
  if (reader) await reader.query('rollback').catch(() => {});
  if (promoting) await promoting;
  if (owner) await owner.query('rollback').catch(() => {});
  if (wrapped) await owner.query(`begin; drop function nohut_private.is_projection_snapshot_visible(uuid);
    alter function nohut_private.re07_original_visibility(uuid) rename to is_projection_snapshot_visible; commit;`).catch(error => {
      console.error(`Synthetic hook restoration failed: ${error.message}`); process.exitCode = 1;
    });
  await Promise.allSettled(clients.map(client => client.end()));
}
