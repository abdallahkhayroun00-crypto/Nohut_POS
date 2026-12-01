\set ON_ERROR_STOP on
begin;
do $$
declare r uuid:=gen_random_uuid(); p jsonb; bad jsonb;
begin
  insert into nohut_private.restaurants(restaurant_id) values(r);
  perform nohut_private.apply_employee_projection(r,1,'[{"id":2,"name":"Synthetic staff","active":true}]');
  p:='[{"id":"vp_long_0","employeeId":2,"employeeName":"Synthetic staff","date":"2026-11-27","start":"05:00","end":"23:00","endsNextDay":false,"dayOff":false,"breakMinutes":0,"note":"","cancelled":false,"createdAt":"2026-11-26T10:00:00Z","createdBy":"Synthetic staff","updatedAt":"2026-11-26T10:00:00Z","updatedBy":"Synthetic staff","history":[]}]';
  perform nohut_private.apply_plan_projection(r,2,p);
  if not exists(select 1 from nohut_private.shift_plans where restaurant_id=r
    and end_minute-start_minute=1080 and break_minutes=0 and not ends_next_day) then
    raise exception '18-hour plan lost';
  end if;
  if exists(select 1 from nohut_private.shifts where restaurant_id=r) then
    raise exception 'planned shift created actual attendance';
  end if;
  foreach bad in array array[
    jsonb_set(p,'{0,endsNextDay}','true'),
    jsonb_set(p,'{0,dayOff}','true'),
    jsonb_set(p,'{0,start}','"25:00"')
  ] loop
    begin
      perform nohut_private.apply_plan_projection(r,3,bad);
      raise exception 'invalid interval accepted';
    exception when invalid_parameter_value then null;
    end;
  end loop;
  perform nohut_private.apply_shift_projection(r,4,'[{"id":"mw_long_0","employeeId":2,"employeeName":"Synthetic staff","start":"2026-11-26T02:00:00Z","end":"2026-11-26T20:00:00Z","source":"manual","breakMinutes":0,"note":"","createdAt":"2026-11-27T10:00:00Z","updatedAt":"2026-11-27T10:00:00Z","corrections":[]}]'::jsonb);
  if not exists(select 1 from nohut_private.shifts where restaurant_id=r and shift_id='mw_long_0'
    and ended_at-started_at=interval '18 hours' and break_minutes=0 and source='manual') then
    raise exception '18-hour manual attendance lost';
  end if;
end $$;
rollback;
