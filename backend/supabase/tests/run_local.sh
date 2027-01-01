#!/usr/bin/env bash
# Usage: PGHOST=... PGUSER=postgres ./run_local.sh   (local PostgreSQL only, never a Supabase URL)
set -euo pipefail
cd "$(dirname "$0")"
case "${PGHOST:-/}" in /*|localhost|127.0.0.1) ;; *) echo "Refusing non-local PGHOST"; exit 1;; esac
DB=cde_assignment_test
dropdb --if-exists $DB; createdb $DB
P="psql -d $DB -v ON_ERROR_STOP=1 -qtA"
export PGOPTIONS="-c client_min_messages=warning"
$P -f local_stub.sql
for f in ../migrations/*.sql; do $P -f "$f" >/dev/null; done
$P -f assignment_m2_m4.sql | grep PASSED

# Concurrency: 12 sessions race to add a public label; exactly 5 may win.
u() { printf '00000000-0000-0000-0000-%012d' "$1"; }
$P -c "insert into classes(id,name) values ('$(u 100)','c');
 insert into auth.users(id) values ('$(u 1)');
 insert into profiles(id,class_id,full_name,role) values ('$(u 1)','$(u 100)','s','student');
 insert into assignments(id,class_id,title) values ('$(u 300)','$(u 100)','t')"
race() { # $1 = statement with __N__ placeholder
  for n in $(seq 1 12); do
    $P -c "begin; set local role authenticated; set local test.uid='$(u 1)'; ${1//__N__/$n}; select pg_sleep(0.3); commit" >/dev/null 2>&1 &
  done; wait
}
public_count() { $P -c "select count(*) from assignment_labels where visibility='public'"; }

race "insert into assignment_labels(assignment_id,name,visibility) values ('$(u 300)','n__N__','public')"
[ "$(public_count)" = 5 ] || { echo "FAIL concurrent insert: $(public_count)"; exit 1; }

$P -c "delete from assignment_labels;
 insert into assignment_labels(assignment_id,student_id,name,visibility)
 select '$(u 300)','$(u 1)','v'||n,'private' from generate_series(1,12) n"
race "update assignment_labels set visibility='public' where name='v__N__'"
[ "$(public_count)" = 5 ] || { echo "FAIL concurrent visibility change: $(public_count)"; exit 1; }
echo "CONCURRENCY TESTS PASSED"
dropdb $DB
