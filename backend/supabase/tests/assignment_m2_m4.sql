-- Run after local_stub.sql and all migrations. Rolls everything back.
\set ON_ERROR_STOP 1
BEGIN;

CREATE FUNCTION pg_temp.u(n int) RETURNS uuid LANGUAGE sql AS
$$ select ('00000000-0000-0000-0000-' || lpad(n::text,12,'0'))::uuid $$;
CREATE FUNCTION pg_temp.act(n int) RETURNS void LANGUAGE sql AS
$$ select set_config('test.uid', coalesce(pg_temp.u(n)::text,''), true) $$;
CREATE FUNCTION pg_temp.fails(q text, expected text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN EXECUTE q;
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE '%'||expected||'%' THEN RAISE 'wrong error for %: %', q, SQLERRM; END IF;
    RETURN;
  END;
  RAISE 'expected failure (%): %', expected, q;
END $$;
CREATE FUNCTION pg_temp.eq(got bigint, want bigint, label text) RETURNS void LANGUAGE plpgsql AS
$$ BEGIN IF got IS DISTINCT FROM want THEN RAISE '%: got %, want %', label, got, want; END IF; END $$;

-- class 101 (A): admin 1, walkel 2, students 3..14 (12). class 102 (B): admin 20, student 21.
-- class 103: no students (admin 30). class 104: one student (admin 40, student 41).
INSERT INTO classes(id,name) SELECT pg_temp.u(n), n::text FROM unnest(array[101,102,103,104]) n;
INSERT INTO auth.users(id) SELECT pg_temp.u(n) FROM unnest(array[1,2,20,21,30,40,41]) n;
INSERT INTO auth.users(id) SELECT pg_temp.u(n) FROM generate_series(3,14) n;
INSERT INTO profiles(id,class_id,full_name,role)
SELECT pg_temp.u(n), pg_temp.u(c), 'u'||n, r::app_role FROM (VALUES
 (1,101,'admin'),(2,101,'walkel'),(20,102,'admin'),(21,102,'student'),
 (30,103,'admin'),(40,104,'admin'),(41,104,'student')) v(n,c,r);
INSERT INTO profiles(id,class_id,full_name,role)
SELECT pg_temp.u(n), pg_temp.u(101), 'u'||n, 'student' FROM generate_series(3,14) n;
INSERT INTO subjects(id,class_id,name) VALUES (pg_temp.u(202), pg_temp.u(102), 'B');
INSERT INTO assignments(id,class_id,title) SELECT pg_temp.u(n+200), pg_temp.u(n), 't'
  FROM unnest(array[101,103,104]) n;

SET LOCAL ROLE authenticated;

-- M2
SELECT pg_temp.act(1);
SELECT pg_temp.fails($q$delete from assignments$q$, 'permission denied');
SELECT pg_temp.fails($q$update assignments set status='archived'$q$, 'permission denied');
SELECT pg_temp.fails($q$update assignments set retain_files=true$q$, 'permission denied');
SELECT pg_temp.fails($q$insert into assignments(class_id,subject_id,title) values (pg_temp.u(101),pg_temp.u(202),'x')$q$, 'VALIDATION_ERROR');
INSERT INTO assignments(class_id,title) VALUES (pg_temp.u(101),'new');
SELECT pg_temp.eq((select count(*) from assignments where title='new' and created_by=pg_temp.u(1)),1,'created_by');
SELECT pg_temp.act(3);
SELECT pg_temp.fails($q$insert into assignments(class_id,title) values (pg_temp.u(101),'x')$q$, 'row-level security');

-- M3
SELECT pg_temp.fails($q$insert into assignment_progress(assignment_id,student_id,status) values (pg_temp.u(301),pg_temp.u(3),'in_progress')$q$, 'permission denied');
SELECT set_assignment_progress(pg_temp.u(301),'completed');
SELECT pg_temp.eq((select count(*) from assignment_progress),1,'own row');
SELECT pg_temp.fails($q$select admin_set_assignment_progress(pg_temp.u(301),pg_temp.u(4),'completed')$q$, 'FORBIDDEN');
SELECT pg_temp.fails($q$select get_assignment_progress_summary(pg_temp.u(301))$q$, 'FORBIDDEN');
SELECT pg_temp.fails($q$select write_assignment_progress(pg_temp.u(301),pg_temp.u(4),'completed')$q$, 'permission denied');
SELECT pg_temp.fails($q$select set_assignment_progress(pg_temp.u(303),'completed')$q$, 'ASSIGNMENT_NOT_FOUND');
SELECT pg_temp.fails($q$select set_assignment_progress(pg_temp.u(301),'done')$q$, 'VALIDATION_ERROR');
SELECT pg_temp.act(4);
SELECT pg_temp.eq((select count(*) from assignment_progress),0,'other student hidden');
SELECT pg_temp.act(2);
SELECT pg_temp.eq((select count(*) from assignment_progress),1,'walkel reads');
SELECT pg_temp.fails($q$select set_assignment_progress(pg_temp.u(301),'completed')$q$, 'FORBIDDEN');
SELECT pg_temp.fails($q$select admin_set_assignment_progress(pg_temp.u(301),pg_temp.u(3),'not_started')$q$, 'FORBIDDEN');
SELECT pg_temp.eq((get_assignment_progress_summary(pg_temp.u(301))->>'incomplete_count')::int,11,'12 students');
SELECT pg_temp.act(1);
SELECT admin_set_assignment_progress(pg_temp.u(301),pg_temp.u(4),'completed');
SELECT pg_temp.fails($q$select admin_set_assignment_progress(pg_temp.u(301),pg_temp.u(21),'completed')$q$, 'VALIDATION_ERROR');
SELECT pg_temp.fails($q$select admin_set_assignment_progress(pg_temp.u(301),pg_temp.u(2),'completed')$q$, 'VALIDATION_ERROR');
SELECT pg_temp.act(30);
SELECT pg_temp.eq((get_assignment_progress_summary(pg_temp.u(303))->>'total_students')::int,0,'0 students');
SELECT pg_temp.act(40);
SELECT pg_temp.eq((get_assignment_progress_summary(pg_temp.u(304))->>'total_students')::int,1,'1 student');
SELECT pg_temp.act(20);
SELECT pg_temp.eq((select count(*) from assignment_progress),0,'other-class admin');
SELECT pg_temp.fails($q$select get_assignment_progress_summary(pg_temp.u(301))$q$, 'ASSIGNMENT_NOT_FOUND');

-- M4
SELECT pg_temp.act(3);
INSERT INTO assignment_labels(assignment_id,name,visibility) VALUES (pg_temp.u(301),'  mine  ','private');
SELECT pg_temp.eq((select count(*) from assignment_labels where name='mine'),1,'trim');
SELECT pg_temp.fails($q$insert into assignment_labels(assignment_id,name,visibility) values (pg_temp.u(301),'   ','private')$q$, 'check constraint');
SELECT pg_temp.fails($q$insert into assignment_labels(assignment_id,student_id,name,visibility) values (pg_temp.u(301),pg_temp.u(4),'x','private')$q$, 'permission denied');
INSERT INTO assignment_labels(assignment_id,name,visibility) SELECT pg_temp.u(301),'p'||n,'public' FROM generate_series(1,5) n;
SELECT pg_temp.fails($q$insert into assignment_labels(assignment_id,name,visibility) values (pg_temp.u(301),'p6','public')$q$, 'PUBLIC_LABEL_LIMIT_REACHED');
SELECT pg_temp.fails($q$update assignment_labels set visibility='public' where name='mine'$q$, 'PUBLIC_LABEL_LIMIT_REACHED');
UPDATE assignment_labels SET name='p1b' WHERE name='p1';
SELECT pg_temp.act(4);
SELECT pg_temp.eq((select count(*) from assignment_labels),5,'public only');
WITH d AS (DELETE FROM assignment_labels RETURNING 1) SELECT pg_temp.eq((select count(*) from d),0,'delete others');
SELECT pg_temp.act(2);
SELECT pg_temp.eq((select count(*) from assignment_labels),0,'walkel sees none');
SELECT pg_temp.fails($q$insert into assignment_labels(assignment_id,name,visibility) values (pg_temp.u(301),'w','private')$q$, 'row-level security');
SELECT pg_temp.act(21);
SELECT pg_temp.eq((select count(*) from assignment_labels),0,'other class');
SELECT pg_temp.fails($q$insert into assignment_labels(assignment_id,name,visibility) values (pg_temp.u(301),'x','public')$q$, 'row-level security');
SELECT pg_temp.act(1);
SELECT pg_temp.eq((select count(*) from assignment_labels),6,'admin sees private');

-- Archived: no progress changes by anyone; reads still work.
RESET ROLE;
UPDATE assignments SET status='archived', archived_at=now() WHERE id=pg_temp.u(301);
SET LOCAL ROLE authenticated;
SELECT pg_temp.act(3);
SELECT pg_temp.fails($q$select set_assignment_progress(pg_temp.u(301),'in_progress')$q$, 'ASSIGNMENT_ARCHIVED');
SELECT pg_temp.act(1);
SELECT pg_temp.fails($q$select admin_set_assignment_progress(pg_temp.u(301),pg_temp.u(4),'in_progress')$q$, 'ASSIGNMENT_ARCHIVED');
SELECT pg_temp.act(2);
SELECT pg_temp.eq((get_assignment_progress_summary(pg_temp.u(301))->>'completed_count')::int,2,'walkel reads archived');

SET LOCAL ROLE anon;
SELECT pg_temp.fails($q$select * from assignments$q$, 'permission denied');
SELECT pg_temp.fails($q$select * from assignment_progress$q$, 'permission denied');
SELECT pg_temp.fails($q$select * from assignment_labels$q$, 'permission denied');
SELECT pg_temp.fails($q$select set_assignment_progress(pg_temp.u(301),'completed')$q$, 'permission denied');

ROLLBACK;
\echo ALL M2-M4 TESTS PASSED
