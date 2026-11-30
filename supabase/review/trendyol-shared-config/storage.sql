-- REVIEW ONLY. Not a deployment migration. Requires existing nohut_private.restaurants.
-- Ciphertext envelope, never a plaintext credential column.
create table nohut_private.trendyol_shared_config (
 restaurant_id uuid primary key references nohut_private.restaurants(restaurant_id),
 revision bigint not null check(revision between 1 and 9007199254740991),
 iv text not null check(iv ~ '^[0-9a-f]{24}$'),
 ciphertext text not null check(ciphertext ~ '^[0-9a-f]+$' and length(ciphertext) between 34 and 16384 and length(ciphertext)%2=0),
 updated_at timestamptz not null default clock_timestamp()
);
alter table nohut_private.trendyol_shared_config enable row level security;
revoke all on nohut_private.trendyol_shared_config from public,anon,authenticated,service_role;
-- No client policies or grants. A narrowly scoped server storage role is
-- a separate deployment requirement. No access granted in review SQL.
