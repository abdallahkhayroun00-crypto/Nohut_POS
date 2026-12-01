#!/usr/bin/env bash
# Disposable GitHub Actions PostgreSQL only. No external database connection.
set -euo pipefail
container=$1
db=$2
owner=$3
case "$db" in nohut_synthetic|nohut_cloud_plain) ;; *) exit 2 ;; esac
psql_ci() { docker exec -i "$container" psql -X -qAt -v ON_ERROR_STOP=1 -U "$owner" -d "$db" "$@"; }
psql_ci < supabase/review/staff-first-link/concurrency-fixture.review.sql
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# A holds an uncommitted invitation and identity locks.
psql_ci > "$tmp/a" <<'SQL' &
begin;
select staff_first_link_ci.attempt('A','staff_ci_shared_alias');
\echo INVITE_HELD
select pg_sleep(6);
commit;
SQL
a_pid=$!
for i in $(seq 1 60); do
  if grep -qx INVITE_HELD "$tmp/a"; then break; fi
  sleep 0.1
done
grep -qx INVITE_HELD "$tmp/a"
# B has a distinct authority epoch; it must fail on the identity lock
# while A's transaction remains open, not revoke or replace A's invitation.
[ "$(psql_ci -c "select staff_first_link_ci.attempt('B','staff_ci_shared_alias')")" = busy ]
kill -0 "$a_pid"
# A second request for the same employee must wait on A's authority lock.
psql_ci > "$tmp/duplicate" <<'SQL' &
set application_name='staff-first-link-ci-duplicate';
set statement_timeout='15s';
select staff_first_link_ci.attempt('A','staff_ci_other_alias');
SQL
b_pid=$!
blocked=false
for i in $(seq 1 30); do
  if [ "$(psql_ci -c "select exists(select 1 from pg_stat_activity where application_name='staff-first-link-ci-duplicate' and wait_event_type='Lock')")" = t ]; then
    blocked=true
    break
  fi
  sleep 0.1
done
wait "$a_pid"
wait "$b_pid"
[ "$blocked" = true ]
grep -qx issued "$tmp/a"
grep -qx duplicate "$tmp/duplicate"
# After commit, B still cannot take the globally reserved alias.
[ "$(psql_ci -c "select staff_first_link_ci.attempt('B','staff_ci_shared_alias')")" = duplicate ]
# A failed attempt must leave no invite behind; rollback of B's own
# first-link transaction must not reserve its identity permanently.
psql_ci <<'SQL'
begin;
select staff_first_link_ci.attempt('B','staff_ci_unique_alias');
rollback;
SQL
[ "$(psql_ci -c "select staff_first_link_ci.attempt('B','staff_ci_unique_alias')")" = issued ]
[ "$(psql_ci -c "select count(*) from nohut_private.cloud_activation_invites i join staff_first_link_ci.fixture f on f.restaurant=i.restaurant_id")" = 2 ]
[ "$(psql_ci -c "select count(*) from nohut_private.cloud_activation_invites i join staff_first_link_ci.fixture f on f.restaurant=i.restaurant_id where f.label='A' and i.username='staff_ci_shared_alias' and i.revoked_at is null and i.consumed_at is null")" = 1 ]
[ "$(psql_ci -c "select count(*) from nohut_private.app_users u join staff_first_link_ci.fixture f on f.restaurant=u.restaurant_id where not u.is_owner")" = 0 ]
echo 'PASS: overlapping first links preserve one invite per employee, global alias collision denied, rollback safe'
