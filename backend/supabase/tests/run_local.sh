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
$P -f assignment_hardening.sql | grep PASSED

# Concurrency: 12 sessions race to add a public label; exactly 5 may win.
u() { printf '00000000-0000-0000-0000-%012d' "$1"; }
$P -c "insert into classes(id,name) values ('$(u 100)','c');
 insert into auth.users(id) values ('$(u 1)');
 insert into profiles(id,class_id,full_name,role) values ('$(u 1)','$(u 100)','s','student');
 insert into assignments(id,class_id,title) values ('$(u 300)','$(u 100)','t')"
rm -f /tmp/cde_race.log
race() { # $1 = statement with __N__ placeholder
  for n in $(seq 1 12); do
    $P -c "begin; set local role authenticated; set local test.uid='$(u 1)'; ${1//__N__/$n}; select pg_sleep(0.3); commit" >/dev/null 2>>/tmp/cde_race.log &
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

# Label visibility changes racing with deletes and inserts: never above 5.
for round in 1 2 3; do
  $P -c "delete from assignment_labels;
   insert into assignment_labels(assignment_id,student_id,name,visibility)
   select '$(u 300)','$(u 1)','v'||n, case when n<=5 then 'public' else 'private' end from generate_series(1,12) n"
  race "do \$x\$ begin if __N__ <= 3 then delete from assignment_labels where name='v__N__';
        else update assignment_labels set visibility='public' where name='v'||(__N__); end if; end \$x\$"
  [ "$(public_count)" -le 5 ] || { echo "FAIL update/delete: $(public_count)"; exit 1; }
  $P -c "delete from assignment_labels;
   insert into assignment_labels(assignment_id,student_id,name,visibility)
   select '$(u 300)','$(u 1)','v'||n,'private' from generate_series(1,12) n"
  race "do \$x\$ begin if __N__ % 2 = 0 then insert into assignment_labels(assignment_id,name,visibility) values ('$(u 300)','i__N__','public');
        else update assignment_labels set visibility='public' where name='v__N__'; end if; end \$x\$"
  [ "$(public_count)" = 5 ] || { echo "FAIL insert/update: $(public_count)"; exit 1; }
done
echo "LABEL MIXED CONCURRENCY PASSED"

# Archive against other writers, two independent connections each.
$P -c "insert into auth.users(id) select ('00000000-0000-0000-0000-'||lpad(n::text,12,'0'))::uuid from generate_series(2,12) n;
 insert into profiles(id,class_id,full_name,role)
 select ('00000000-0000-0000-0000-'||lpad(n::text,12,'0'))::uuid,'$(u 100)','s'||n,
        case when n=2 then 'admin' else 'student' end::app_role from generate_series(2,12) n;
 insert into subjects(id,class_id,name) values ('$(u 200)','$(u 100)','m');
 insert into classes(id,name) values ('$(u 101)','d')"
# students: 1,3..12 (11). Two completed -> 9 incomplete.
reset_task() { # $1 = assignment number
  $P -c "insert into assignments(id,class_id,title) values ('$(u $1)','$(u 100)','r');
   insert into assignment_progress(assignment_id,student_id,status,completed_at)
   values ('$(u $1)','$(u 3)','completed',now()),('$(u $1)','$(u 4)','completed',now())"
}
as_admin() { echo "set local role authenticated; set local test.uid='$(u 2)';"; }
pair() { # $1 runs first and holds its locks for 1s; $2 starts meanwhile. Sets OUT2.
  $P -c "begin; $1; select pg_sleep(1); commit" >/dev/null & first=$!
  sleep 0.4; OUT2=$($P -c "begin; $2; commit" 2>&1) || true; wait $first
}
status_of() { $P -c "select status from assignments where id='$(u $1)'"; }
expect() { case "$OUT2" in *"$1"*) ;; *) echo "FAIL $2: $OUT2"; exit 1;; esac; }
archive() { echo "$(as_admin) select archive_assignment('$(u $1)')"; }
progress() { echo "$(as_admin) select admin_set_assignment_progress('$(u $1)','$(u 3)','in_progress')"; }
upload() { echo "insert into storage.objects(bucket_id,name) values ('assignment-photos','$(u 100)/$(u $1)/$(u 999).jpg')"; }

reset_task 601; pair "$(progress 601)" "$(archive 601)"
expect ASSIGNMENT_NOT_ARCHIVABLE "progress then archive"; [ "$(status_of 601)" = active ] || exit 1
reset_task 602; pair "$(archive 602)" "$(progress 602)"
expect ASSIGNMENT_ARCHIVED "archive then progress"
reset_task 603; pair "$(archive 603)" "$(upload 603)"
expect ASSIGNMENT_ARCHIVED "archive then upload"
reset_task 604
$P -c "begin; $(upload 604); select pg_sleep(1.5); commit" >/dev/null & first=$!
sleep 0.4; OUT2=$($P -c "begin; set local lock_timeout='200ms'; $(archive 604); commit" 2>&1) || true; wait $first
expect "lock timeout" "archive waits for upload"
pair "insert into assignments(class_id,subject_id,title) values ('$(u 100)','$(u 200)','s')" \
     "update subjects set class_id='$(u 101)' where id='$(u 200)'"
expect VALIDATION_ERROR "assignment insert then subject move"
echo "ARCHIVE RACE TESTS PASSED"
if grep -qi deadlock /tmp/cde_race.log; then echo "FAIL: deadlock"; exit 1; fi
dropdb $DB
