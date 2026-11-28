-- Synthetic SQL integration test for Increment G (Personal & Team Performance Cloud Projections)
begin;

do $$
declare
  r_a uuid := 'f3000000-0000-4000-8000-000000000001';
  r_b uuid := 'f4000000-0000-4000-8000-000000000002';
  ep_a uuid := 'f3000000-0000-4000-8000-000000000091';
  ep_b uuid := 'f4000000-0000-4000-8000-000000000092';
  tok_a text := repeat('c', 64);
  u_owner_a uuid := 'f3000000-0000-4000-8000-000000000011';
  u_staff_a uuid := 'f3000000-0000-4000-8000-000000000012';
  u_owner_b uuid := 'f4000000-0000-4000-8000-000000000021';
  dev_owner_a uuid := 'f3000000-0000-4000-8000-000000000111';
  dev_staff_a uuid := 'f3000000-0000-4000-8000-000000000112';
  dev_owner_b uuid := 'f4000000-0000-4000-8000-000000000121';
  ses_owner_a uuid := 'f3000000-0000-4000-8000-000000000211';
  ses_staff_a uuid := 'f3000000-0000-4000-8000-000000000212';
  ses_owner_b uuid := 'f4000000-0000-4000-8000-000000000221';
  v_payload jsonb;
  v_res jsonb;
  v_caught boolean;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r_a), (r_b);
  insert into nohut_private.authority_epochs(restaurant_id, authority_epoch) values (r_a, ep_a), (r_b, ep_b);

  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner)
  values
    (u_owner_a, r_a, 'perf_owner_a', 1, 'Yönetici', true),
    (u_staff_a, r_a, 'perf_staff_a', 2, 'Personel', false),
    (u_owner_b, r_b, 'perf_owner_b', 1, 'Yönetici', true);

  insert into nohut_private.user_grants(user_id, operation_id)
  values (u_staff_a, 'shifts.self');

  perform nohut_private.enroll_device(u_owner_a, dev_owner_a, ses_owner_a, 'yonetici', 'Owner A Phone');
  perform nohut_private.enroll_device(u_staff_a, dev_staff_a, ses_staff_a, 'personel', 'Staff A Phone');
  perform nohut_private.enroll_device(u_owner_b, dev_owner_b, ses_owner_b, 'yonetici', 'Owner B Phone');

  insert into nohut_private.windows_agents(restaurant_id, authority_epoch, windows_device_id, token_sha256, expires_at)
  values (r_a, ep_a, 'f3000000-0000-4000-8000-000000000401', sha256(convert_to(tok_a, 'UTF8')), now() + interval '1 day');

  -- 1. Empty read returns null cleanly
  perform set_config('request.jwt.claims', json_build_object('sub', u_staff_a, 'session_id', ses_staff_a)::text, true);
  v_res := public.nohut_personal_performance_view(dev_staff_a, 'personel', 1, 'week');
  assert v_res->>'status' = 'ok' and v_res->'performance' = 'null'::jsonb, 'empty personal perf must return null';

  -- 2. Windows agent pushes authoritative performance snapshot
  v_payload := jsonb_build_object(
    'range', 'week',
    'businessDay', '2026-11-28',
    'from', '2026-11-23',
    'to', '2026-11-29',
    'people', jsonb_build_array(
      jsonb_build_object('employeeId', 1, 'name', 'Ahmet', 'active', true, 'orders', 15, 'tables', 10, 'pickups', 5, 'additions', 3, 'cancelled', 0, 'openOrders', 1, 'salesCents', 240000, 'averageCents', 16000, 'activeDays', 5, 'workedMinutes', 2400),
      jsonb_build_object('employeeId', 2, 'name', 'Ayşe', 'active', true, 'orders', 22, 'tables', 18, 'pickups', 4, 'additions', 6, 'cancelled', 1, 'openOrders', 0, 'salesCents', 352000, 'averageCents', 16000, 'activeDays', 6, 'workedMinutes', 2880)
    ),
    'unassigned', jsonb_build_object('orders', 2, 'salesCents', 30000),
    'totals', jsonb_build_object('orders', 39, 'salesCents', 622000, 'workedMinutes', 5280),
    'note', 'Tahsilatlar kasadan kaydedildiği için kişiye atanmaz.',
    'calculatedAt', '2026-11-28T21:00:00Z',
    'sourceRevision', 20
  );

  v_res := public.nohut_agent_report_performance(tok_a, v_payload);
  assert v_res->>'status' = 'ok' and (v_res->>'sourceRevision')::bigint = 20, 'agent push failed';

  -- 3. Stale revision ignored
  v_res := public.nohut_agent_report_performance(tok_a, jsonb_set(v_payload, '{sourceRevision}', '19'::jsonb));
  assert v_res->>'status' = 'stale_ignored', 'stale revision must be ignored';

  -- 4. Secret key rejected
  v_caught := false;
  begin
    perform public.nohut_agent_report_performance(tok_a, v_payload || jsonb_build_object('apiKey', 'secret'));
  exception when insufficient_privilege then
    v_caught := true;
  end;
  assert v_caught, 'secret key must be rejected';

  -- 5. Staff user (pos_employee_id = 2) reads ONLY their own performance; never sees employee 1
  perform set_config('request.jwt.claims', json_build_object('sub', u_staff_a, 'session_id', ses_staff_a)::text, true);
  v_res := public.nohut_personal_performance_view(dev_staff_a, 'personel', 1, 'week');
  assert v_res->>'status' = 'ok', 'staff self performance must succeed';
  assert (v_res->'performance'->>'orders')::int = 22, 'staff orders mismatch';
  assert (v_res->'performance'->>'salesCents')::bigint = 352000, 'staff salesCents mismatch';
  assert (v_res->'performance'->>'collectionsAttributed')::boolean = false, 'collectionsAttributed must be false';

  -- 6. Staff user CANNOT read team performance
  v_res := public.nohut_team_performance_view(dev_staff_a, 'personel', 1, 'week');
  assert v_res->>'status' = 'forbidden', 'staff must not read team performance';

  -- 7. Owner reads full team performance
  perform set_config('request.jwt.claims', json_build_object('sub', u_owner_a, 'session_id', ses_owner_a)::text, true);
  v_res := public.nohut_team_performance_view(dev_owner_a, 'yonetici', 1, 'week');
  assert v_res->>'status' = 'ok', 'owner team performance must succeed';
  assert jsonb_array_length(v_res->'team'->'people') = 2, 'team people count mismatch';
  assert (v_res->'team'->'totals'->>'orders')::int = 39, 'team totals mismatch';

  -- 8. Cross-tenant isolation: Owner B sees null
  perform set_config('request.jwt.claims', json_build_object('sub', u_owner_b, 'session_id', ses_owner_b)::text, true);
  v_res := public.nohut_team_performance_view(dev_owner_b, 'yonetici', 1, 'week');
  assert v_res->>'status' = 'ok' and v_res->'team' = 'null'::jsonb, 'tenant B must not see tenant A team performance';
end $$;

rollback;
