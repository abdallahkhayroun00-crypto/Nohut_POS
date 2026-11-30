#!/usr/bin/env bash
# Disposable database only; run after table-cash-executor.test.sql.
set -euo pipefail
container="$1"
db="$2"
run() { docker exec -i "$container" psql -X -v ON_ERROR_STOP=1 -U postgres -d "$db" "$@"; }
t=10000000-0000-4000-8000-000000000001
a=20000000-0000-4000-8000-000000000001
b=20000000-0000-4000-8000-000000000002
p=30000000-0000-4000-8000-000000000001
o=40000000-0000-4000-8000-000000000002
r=50000000-0000-4000-8000-000000000002
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Hold the committed result's transaction open while another independent
# connection attempts the same request (simulated lost acknowledgement).
run >"$tmp/first" 2>&1 <<SQL &
begin;
select nohut_v7_review.execute_command('$t','$a','$r','open_table',
 jsonb_build_object('order_id','$o','table_no',3,'product_id','$p','qty',1));
select pg_sleep(2);
commit;
SQL
pid=$!
# Wait for the first connection to enter its explicit sleep, rather than
# assuming a fixed process startup time.
ready=false
for i in $(seq 1 80); do
  if [ "$(run -Atc "select count(*) from pg_stat_activity where datname=current_database() and query like 'select pg_sleep(2)%' and wait_event='PgSleep'")" -gt 0 ]; then
    ready=true; break
  fi
  sleep 0.05
done
test "$ready" = true
run -c "select nohut_v7_review.execute_command('$t','$a','$r','open_table',jsonb_build_object('order_id','$o','table_no',3,'product_id','$p','qty',1))" >"$tmp/retry" 2>&1
wait "$pid"
test "$(run -Atc "select count(*) from nohut_v7_review.orders where id='$o'")" = 1
test "$(run -Atc "select count(*) from nohut_v7_review.line where request_id='$r'")" = 1
# Both devices observed version 1. Exactly one may record full cash.
pay1=50000000-0000-4000-8000-000000000003
pay2=50000000-0000-4000-8000-000000000004
pay() { run -c "select nohut_v7_review.execute_command('$t','$1','$2','cash_payment',jsonb_build_object('order_id','$o','expected_version',1,'amount',15000,'received',15000))"; }
pay "$a" "$pay1" >"$tmp/pay1" 2>&1 & x=$!
pay "$b" "$pay2" >"$tmp/pay2" 2>&1 & y=$!
s1=0; s2=0
wait "$x" || s1=$?
wait "$y" || s2=$?
if [ "$s1" = 0 ] && [ "$s2" != 0 ]; then grep -q stale_version "$tmp/pay2"
elif [ "$s2" = 0 ] && [ "$s1" != 0 ]; then grep -q stale_version "$tmp/pay1"
else cat "$tmp/pay1" "$tmp/pay2"; exit 1
fi
test "$(run -Atc "select count(*) from nohut_v7_review.cash_payment where order_id='$o'")" = 1
test "$(run -Atc "select paid from nohut_v7_review.orders where id='$o'")" = 15000
echo 'PASS: independent PostgreSQL sessions, exactly one order line and cash payment'
