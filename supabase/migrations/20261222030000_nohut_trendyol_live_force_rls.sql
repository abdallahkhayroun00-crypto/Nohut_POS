-- House rule: every nohut_private table forces row level security.
alter table nohut_private.trendyol_live force row level security;
alter table nohut_private.trendyol_live_key force row level security;
