-- Finans month projection: agent push, finance.view gating, tenant isolation,
-- monotonic revision, secret-key rejection.
begin;
do $$
declare
  r_a uuid := 'f3000000-0000-4000-8000-000000000001';
  r_b uuid := 'f4000000-0000-4000-8000-000000000002';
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
  v_payload jsonb; v_res jsonb; v_caught boolean;
begin
  insert into nohut_private.restaurants(restaurant_id) values (r_a), (r_b);
  insert into nohut_private.authority_epochs(restaurant_id, authority_epoch)
    values (r_a, 'f3000000-0000-4000-8000-000000000091'), (r_b, 'f4000000-0000-4000-8000-000000000092');
  insert into nohut_private.app_users(user_id, restaurant_id, username, pos_employee_id, role_template, is_owner)
  values (u_owner_a, r_a, 'owner_fin_a', 1, 'Yönetici', true), (u_staff_a, r_a, 'staff_fin_a', 2, 'Personel', false),
         (u_owner_b, r_b, 'owner_fin_b', 1, 'Yönetici', true);
  perform nohut_private.enroll_device(u_owner_a, dev_owner_a, ses_owner_a, 'yonetici', 'Owner A');
  perform nohut_private.enroll_device(u_staff_a, dev_staff_a, ses_staff_a, 'personel', 'Staff A');
  perform nohut_private.enroll_device(u_owner_b, dev_owner_b, ses_owner_b, 'yonetici', 'Owner B');
  insert into nohut_private.windows_agents(restaurant_id, authority_epoch, windows_device_id, token_sha256, expires_at)
  values (r_a, 'f3000000-0000-4000-8000-000000000091', 'f3000000-0000-4000-8000-000000000401', sha256(convert_to(tok_a, 'UTF8')), now() + interval '1 day');

  perform set_config('request.jwt.claims', json_build_object('sub', u_owner_a, 'session_id', ses_owner_a)::text, true);
  v_res := public.nohut_finance_month_view(dev_owner_a, 'yonetici', 1, '2026-12');
  assert v_res->>'status' = 'ok' and v_res->'view' = 'null'::jsonb and (v_res->'syncMeta'->>'hasData')::boolean = false, 'empty read';
  assert public.nohut_finance_month_view(dev_owner_a, 'yonetici', 1, '2026-13')->>'status' = 'invalid_month', 'bad month';

  v_payload := jsonb_build_object('month', '2026-12', 'sourceRevision', 10, 'calculatedAt', now(),
    'view', jsonb_build_object('month', '2026-12', 'summary', jsonb_build_object('totalExpensesCents', 12345), 'materials', '[]'::jsonb));
  v_res := public.nohut_agent_report_finance_month(tok_a, v_payload);
  assert v_res->>'status' = 'ok', 'push ok';
  v_res := public.nohut_agent_report_finance_month(tok_a, jsonb_set(v_payload, '{sourceRevision}', '9'));
  assert v_res->>'status' = 'stale_ignored', 'older revision ignored';
  v_res := public.nohut_finance_month_view(dev_owner_a, 'yonetici', 1, '2026-12');
  assert (v_res->'view'->'summary'->>'totalExpensesCents')::int = 12345 and (v_res->'syncMeta'->>'sourceRevision')::int = 10, 'read back';

  -- view month must equal payload month; secrets rejected; bad token refused
  begin perform public.nohut_agent_report_finance_month(tok_a, jsonb_set(v_payload, '{view,month}', '"2026-11"')); v_caught := false;
  exception when others then v_caught := true; end;
  assert v_caught, 'month mismatch';
  begin perform public.nohut_agent_report_finance_month(tok_a, jsonb_set(v_payload, '{view,apiKey}', '"x"')); v_caught := false;
  exception when others then v_caught := true; end;
  assert v_caught, 'secret key rejected';
  begin perform public.nohut_agent_report_finance_month(repeat('z', 64), v_payload); v_caught := false;
  exception when others then v_caught := true; end;
  assert v_caught, 'bad token';

  -- staff without finance.view and the other tenant see nothing
  perform set_config('request.jwt.claims', json_build_object('sub', u_staff_a, 'session_id', ses_staff_a)::text, true);
  assert public.nohut_finance_month_view(dev_staff_a, 'personel', 1, '2026-12')->>'status' = 'forbidden', 'staff forbidden';
  perform set_config('request.jwt.claims', json_build_object('sub', u_owner_b, 'session_id', ses_owner_b)::text, true);
  v_res := public.nohut_finance_month_view(dev_owner_b, 'yonetici', 1, '2026-12');
  assert v_res->'view' = 'null'::jsonb, 'other tenant isolated';
end $$;
rollback;
