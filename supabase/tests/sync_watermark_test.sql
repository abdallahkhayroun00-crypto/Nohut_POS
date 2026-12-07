-- Watermark: authorized, tenant-scoped, changes when facts change, carries no business data.
begin;
do $$
declare
  r1 uuid := 'e1000000-0000-4000-8000-000000000001';
  r2 uuid := 'e2000000-0000-4000-8000-000000000002';
  ep1 uuid := 'e1000000-0000-4000-8000-000000000091';
  ep2 uuid := 'e2000000-0000-4000-8000-000000000092';
  owner1 uuid := 'e1000000-0000-4000-8000-000000000011';
  nobody uuid := 'e1000000-0000-4000-8000-000000000012';
  owner2 uuid := 'e2000000-0000-4000-8000-000000000021';
  dev1 uuid := 'e1000000-0000-4000-8000-000000000111';
  dev0 uuid := 'e1000000-0000-4000-8000-000000000112';
  dev2 uuid := 'e2000000-0000-4000-8000-000000000121';
  s1 uuid := 'e1000000-0000-4000-8000-000000000211';
  s0 uuid := 'e1000000-0000-4000-8000-000000000212';
  s2 uuid := 'e2000000-0000-4000-8000-000000000221';
  a jsonb; b jsonb; c jsonb;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r1), (r2);
  insert into nohut_private.authority_epochs(restaurant_id, authority_epoch) values (r1, ep1), (r2, ep2);
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner)
  values (owner1, r1, 'sahip_wm', 1, 'Yönetici', true), (nobody, r1, 'kimse_wm', 2, 'Personel', false), (owner2, r2, 'baska_wm', 1, 'Yönetici', true);
  perform nohut_private.enroll_device(owner1, dev1, s1, 'yonetici', 'P1');
  perform nohut_private.enroll_device(nobody, dev0, s0, 'yonetici', 'P0');
  perform nohut_private.enroll_device(owner2, dev2, s2, 'yonetici', 'P2');
  insert into nohut_private.sync_checkpoints(restaurant_id, authority_epoch, last_acked_seq, last_acked_revision) values (r1, ep1, 5, 7), (r2, ep2, 900, 900);

  perform set_config('request.jwt.claims', json_build_object('sub', owner1, 'session_id', s1)::text, true);
  a := public.nohut_sync_watermark(dev1, 'yonetici');
  assert a->>'status' = 'ok' and a->'marks'->>'ledger' = '5:7', 'ledger mark from own tenant only';
  assert a::text !~* 'amount|kurus|phone|name', 'no business data';
  assert public.nohut_sync_watermark(dev1, 'personel')->>'status' <> 'ok', 'device is bound to its client';

  update nohut_private.sync_checkpoints set last_acked_seq = 6, last_acked_revision = 8 where restaurant_id = r1;
  b := public.nohut_sync_watermark(dev1, 'yonetici');
  assert b->'marks'->>'ledger' = '6:8' and b->'marks' <> a->'marks', 'marker changes when facts change';
  c := public.nohut_sync_watermark(dev1, 'yonetici');
  assert c->'marks' = b->'marks', 'stable when nothing changes';

  perform set_config('request.jwt.claims', json_build_object('sub', nobody, 'session_id', s0)::text, true);
  assert public.nohut_sync_watermark(dev0, 'yonetici')->>'status' <> 'ok', 'no dashboard.view -> refused';
  perform set_config('request.jwt.claims', json_build_object('sub', owner2, 'session_id', s2)::text, true);
  assert public.nohut_sync_watermark(dev2, 'yonetici')->'marks'->>'ledger' = '900:900', 'other tenant sees only its own';
end $$;
rollback;
