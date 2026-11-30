-- Disposable fixture; no actual users, grants, credentials or Google requests.
begin;
create table if not exists auth.sessions(id uuid primary key,user_id uuid not null,not_after timestamptz);
do $$
declare t uuid:='71000000-0000-4000-8000-000000000001';u uuid:='72000000-0000-4000-8000-000000000001';d uuid:='73000000-0000-4000-8000-000000000001';s uuid:='74000000-0000-4000-8000-000000000001';
begin
 insert into nohut_private.restaurants(restaurant_id) values(t);
 insert into nohut_private.app_users(user_id,restaurant_id,username,role_template,is_owner) values(u,t,'synthetic-personel','Personel',false);
 insert into nohut_private.devices(device_id,user_id,client,pin_verifier) values(d,u,'personel','synthetic');
 insert into nohut_private.sessions(session_id,user_id,device_id) values(s,u,d);
 insert into auth.sessions(id,user_id,not_after) values(s,u,null);
 begin perform nohut_private.google_operation_guard(u,s,d,'personel',1,'review_page');raise exception 'ungranted read';exception when insufficient_privilege then null;end;
 insert into nohut_private.user_grants(user_id,operation_id,granted_by) values(u,'reviews.view',u);
 if nohut_private.google_operation_guard(u,s,d,'personel',1,'review_page')<>t then raise exception 'read denied';end if;
 begin perform nohut_private.google_operation_guard(u,s,d,'personel',1,'review_reply');raise exception 'read implies reply';exception when insufficient_privilege then null;end;
 insert into nohut_private.user_grants(user_id,operation_id,granted_by) values(u,'reviews.reply',u);
 if nohut_private.google_operation_guard(u,s,d,'personel',1,'review_reply')<>t then raise exception 'reply denied';end if;
 begin perform nohut_private.google_operation_guard(u,s,d,'personel',1,'profile_edit');raise exception 'reply implies edit';exception when insufficient_privilege then null;end;
 begin perform nohut_private.google_operation_guard(u,s,d,'personel',1,'save');raise exception 'credential operation allowed';exception when insufficient_privilege then null;end;
 begin perform nohut_private.google_operation_guard(u,s,d,'yonetici',1,'review_page');raise exception 'client spoof';exception when insufficient_privilege then null;end;
 delete from nohut_private.user_grants where user_id=u and operation_id='reviews.reply';
 update nohut_private.app_users set permission_version=2 where user_id=u;
 begin perform nohut_private.google_operation_guard(u,s,d,'personel',1,'review_page');raise exception 'stale version';exception when insufficient_privilege then null;end;
 begin perform nohut_private.google_operation_guard(u,s,d,'personel',2,'review_reply');raise exception 'revoked reply';exception when insufficient_privilege then null;end;
 if nohut_private.google_operation_guard(u,s,d,'personel',2,'review_page')<>t then raise exception 'valid read denied';end if;
 update nohut_private.devices set revoked_at=now() where device_id=d;
 begin perform nohut_private.google_operation_guard(u,s,d,'personel',2,'review_page');raise exception 'revoked device';exception when insufficient_privilege then null;end;
 if has_function_privilege('authenticated','nohut_private.google_operation_guard(uuid,uuid,uuid,text,bigint,text)','execute') then raise exception 'public guard';end if;
end $$;
rollback;
