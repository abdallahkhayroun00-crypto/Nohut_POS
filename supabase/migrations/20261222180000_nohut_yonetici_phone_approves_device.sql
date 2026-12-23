-- Owner 2026-12-22: a signed-in Yönetici (or the owner) may accept another
-- phone of an EXISTING Yönetici account from their own phone, with the same
-- 6-digit code. New Yönetici accounts and a new PIN (pin_reset) stay on the
-- Nohut POS; a phone may still reject them. Additive: two functions patched from their live definitions.
do $mig$
declare
  def text;
  n int;
  patch record;
begin
  for patch in
    select * from (values
      ('nohut_private.device_decide(uuid,uuid,boolean,text,uuid)',
       E'if p_actor is distinct from ''windows'' then return',
       E'if p_actor is distinct from ''windows'' and coalesce(p_actor, '''') not like ''phone:%'' then return'),
      -- Under the row lock: a pending request may turn into pin_reset.
      ('nohut_private.device_decide(uuid,uuid,boolean,text,uuid)',
       E'if r.state <> ''pending'' then return jsonb_build_object(''status'', r.state); end if;',
       E'if r.state <> ''pending'' then return jsonb_build_object(''status'', r.state); end if;\n  if p_actor <> ''windows'' and coalesce(p_approve, false) and r.kind <> ''device'' then return jsonb_build_object(''status'', ''pos_only''); end if;'),
      ('public.nohut_decide_link(uuid,text,uuid,boolean,text)',
       E'then\n    return jsonb_build_object(''status'', ''pos_only'');\n  end if;\n  select * into r',
       E'then\n    if not (u.is_owner or u.role_template = ''Yönetici'') then\n      return jsonb_build_object(''status'', ''forbidden'');\n    end if;\n    return nohut_private.device_decide(u.restaurant_id, p_request_id, p_approve, ''phone:'' || u.username, u.user_id);\n  end if;\n  select * into r')
    ) v(fn, anchor, replacement)
  loop
    def := pg_get_functiondef(patch.fn::regprocedure);
    n := (length(def) - length(replace(def, patch.anchor, ''))) / length(patch.anchor);
    if n <> 1 then
      raise exception 'anchor for % found % times: %', patch.fn, n, patch.anchor;
    end if;
    execute replace(def, patch.anchor, patch.replacement);
  end loop;
end
$mig$;
