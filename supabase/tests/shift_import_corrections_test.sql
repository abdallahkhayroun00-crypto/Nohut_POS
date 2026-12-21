\set ON_ERROR_STOP on
-- Windows "Mesai Aktar" (PR 165) audit shapes: byId null with the Windows
-- manager label, and an empty creation entry. Synthetic data only.
begin;
do $$
declare r uuid:=gen_random_uuid(); u uuid:=gen_random_uuid(); p jsonb; closed jsonb; bad jsonb;
begin
  insert into nohut_private.restaurants(restaurant_id) values(r);
  perform nohut_private.apply_employee_projection(r,1,
    '[{"id":1,"name":"Synthetic owner","active":true},{"id":2,"name":"Synthetic staff","active":true}]');
  insert into nohut_private.app_users(user_id,restaurant_id,username,pos_employee_id,role_template,is_owner)
    values(u,r,'syntheticimportowner',1,'Yönetici',true);
  p:='[{"id":"mw_imp_1_0","employeeId":2,"employeeName":"Synthetic staff","source":"manual",
      "start":"2026-12-14T13:22:00.000Z","end":"2026-12-14T17:41:00.000Z","breakMinutes":0,"note":"Yönetici aktarımı",
      "createdAt":"2026-12-21T14:10:00.000Z","updatedAt":"2026-12-21T14:10:00.000Z",
      "corrections":[{"at":"2026-12-21T14:10:00.000Z","byId":null,"by":"Yönetici (Windows POS)",
        "before":{"start":null,"end":null,"breakMinutes":null},
        "after":{"start":"2026-12-14T13:22:00.000Z","end":"2026-12-14T17:41:00.000Z","breakMinutes":0},
        "reason":"Yönetici ekledi (personel mesajından aktarım)"}]},
    {"id":"mw_open","employeeId":2,"employeeName":"Synthetic staff","source":"manual",
      "start":"2026-12-18T07:00:00.000Z","breakMinutes":0,"note":"",
      "createdAt":"2026-12-18T07:00:00.000Z","updatedAt":"2026-12-18T07:00:00.000Z","corrections":[]}]';
  perform nohut_private.apply_shift_projection(r,2,p);
  closed:=jsonb_set(jsonb_set(p,'{1,end}','"2026-12-18T19:07:00.000Z"'),'{1,corrections}',
    '[{"at":"2026-12-21T14:10:00.000Z","byId":null,"by":"Yönetici (Windows POS)",
      "before":{"start":"2026-12-18T07:00:00.000Z","end":null,"breakMinutes":0},
      "after":{"start":"2026-12-18T07:00:00.000Z","end":"2026-12-18T19:07:00.000Z","breakMinutes":0},
      "reason":"Yönetici ekledi (personel mesajından aktarım)"}]');
  perform nohut_private.apply_shift_projection(r,3,closed);
  -- Re-sending the same set is stable.
  perform nohut_private.apply_shift_projection(r,4,closed);
  if (select count(*) from nohut_private.shift_corrections c
      join nohut_private.employee_source_ids s on s.restaurant_id=c.restaurant_id and s.employee_id=c.corrected_by and s.local_id=1
      where c.restaurant_id=r)<>2
    or (select before_start from nohut_private.shift_corrections where restaurant_id=r and shift_id='mw_imp_1_0')
       <> '2026-12-14T13:22:00Z'::timestamptz
    or (select ended_at from nohut_private.shifts where restaurant_id=r and shift_id='mw_open')
       <> '2026-12-18T19:07:00Z'::timestamptz then
    raise exception 'import corrections not stored as owner'; end if;
  -- Nothing wider: another label, a later empty entry, a non-owner restaurant.
  foreach bad in array array[
    jsonb_set(closed,'{0,corrections,0,by}','"Synthetic staff"'),
    jsonb_set(closed,'{1,corrections}',(closed#>'{1,corrections}')||
      '[{"at":"2026-12-21T14:20:00.000Z","byId":null,"by":"Yönetici (Windows POS)","before":{"start":null,"end":null,"breakMinutes":null},"after":{"start":"2026-12-18T07:00:00.000Z","end":"2026-12-18T19:07:00.000Z","breakMinutes":0},"reason":"x"}]'),
    jsonb_set(closed,'{0,corrections,0,byId}','"1"')
  ] loop
    begin perform nohut_private.apply_shift_projection(r,5,bad);
      raise exception 'invalid import correction accepted'; exception when invalid_parameter_value then null; end;
  end loop;
  update nohut_private.app_users set active=false where restaurant_id=r;
  begin perform nohut_private.apply_shift_projection(r,5,closed||jsonb_build_array(jsonb_set(closed->0,'{id}','"mw_imp_other"')));
    raise exception 'import accepted without an owner'; exception when invalid_parameter_value then null; end;
end $$;
rollback;
