-- House rule: every nohut_private table forces row level security, with one
-- policy for the migration owner (the security definer functions run as it).
alter table nohut_private.trendyol_live force row level security;
alter table nohut_private.trendyol_live_key force row level security;
create policy trendyol_live_owner on nohut_private.trendyol_live
  for all to current_user using (true) with check (true);
create policy trendyol_live_key_owner on nohut_private.trendyol_live_key
  for all to current_user using (true) with check (true);
