-- Owner 2026-12-22: choose Personel or Yönetici, tap your own photo, enter the
-- PIN; also the first time on a phone ("for anyone who opens the link", chosen
-- on a decision card that named the exposure). Only what the screen shows:
-- username, name, photo link. No phone, e-mail, IBAN, ids or exact role.
-- Accounts without an employee (test accounts) are left out.
create function public.nohut_sign_in_people(p_client text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('status', 'ok', 'people', coalesce(jsonb_agg(
      jsonb_build_object('username', q.username, 'name', q.name, 'photoUrl', q.photo_url) order by q.name, q.username), '[]'::jsonb))
    from (
      select u.username, coalesce(e.display_name, u.username) as name, p.photo_url
        from nohut_private.app_users u
        left join nohut_private.staff_profiles p on p.user_id = u.user_id
        left join nohut_private.employee_source_ids i on i.restaurant_id = u.restaurant_id and i.local_id = u.pos_employee_id
        left join nohut_private.employees e on e.restaurant_id = i.restaurant_id and e.employee_id = i.employee_id
       where u.active and u.pos_employee_id is not null
         and case p_client
               when 'yonetici' then u.is_owner or u.role_template in ('Yönetici', 'Müdür')
               when 'personel' then not u.is_owner and u.role_template not in ('Yönetici', 'Müdür')
               else false end
       order by 2, 1 limit 40) q
$$;
revoke all on function public.nohut_sign_in_people(text) from public;
grant execute on function public.nohut_sign_in_people(text) to anon, authenticated;
