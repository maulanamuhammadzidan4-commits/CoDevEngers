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
CREATE FUNCTION pg_temp.rows(q text) RETURNS bigint LANGUAGE plpgsql AS
$$ declare n bigint; begin execute q; get diagnostics n = row_count; return n; end $$;
CREATE FUNCTION pg_temp.path(c int, a int, f int) RETURNS text LANGUAGE sql AS
$$ select pg_temp.u(c)||'/'||pg_temp.u(a)||'/'||pg_temp.u(f)||'.jpg' $$;
CREATE FUNCTION pg_temp.up(c int, a int, f int) RETURNS text LANGUAGE sql AS
$$ select format('insert into storage.objects(bucket_id,name) values (%L,%L)','assignment-photos',pg_temp.path(c,a,f)) $$;

-- A broader legacy policy must not get past the restrictive ceiling.
CREATE POLICY legacy_broad ON storage.objects FOR ALL TO authenticated, anon USING (true) WITH CHECK (true);

-- class 101: admin 1, walkel 2, students 11..22 (12). class 102: admin 50, walkel 51, student 52.
-- 103: 0 students (admin 60). 104: 1. 105: 9. 106: 10.
INSERT INTO classes(id,name) SELECT pg_temp.u(n), n::text FROM generate_series(101,106) n;
CREATE TEMP TABLE people(n int, c int, r text);
INSERT INTO people VALUES (1,101,'admin'),(2,101,'walkel'),(50,102,'admin'),(51,102,'walkel'),
 (52,102,'student'),(60,103,'admin'),(70,104,'admin'),(80,105,'admin'),(90,106,'admin');
INSERT INTO people SELECT n,101,'student' FROM generate_series(11,22) n;
INSERT INTO people VALUES (71,104,'student');
INSERT INTO people SELECT 800+n,105,'student' FROM generate_series(1,9) n;
INSERT INTO people SELECT 900+n,106,'student' FROM generate_series(1,10) n;
-- The 37-account trigger counts all users; it is not under test here.
ALTER TABLE auth.users DISABLE TRIGGER enforce_auth_user_limit_trigger;
INSERT INTO auth.users(id) SELECT pg_temp.u(n) FROM people;
INSERT INTO profiles(id,class_id,full_name,role) SELECT pg_temp.u(n),pg_temp.u(c),'u'||n,r::app_role FROM people;
INSERT INTO subjects(id,class_id,name) VALUES (pg_temp.u(201),pg_temp.u(101),'A'),(pg_temp.u(209),pg_temp.u(101),'free');
INSERT INTO assignments(id,class_id,subject_id,title) VALUES (pg_temp.u(300),pg_temp.u(101),pg_temp.u(201),'t');
INSERT INTO assignments(id,class_id,title)
  SELECT pg_temp.u(n), pg_temp.u(c), 't' FROM (VALUES (301,101),(309,101),(310,101),(311,101),(312,101),
  (400,102),(503,103),(504,104),(505,105),(506,106)) v(n,c);
-- incomplete = 12 - completed: 301 -> 0, 309 -> 9, 310 -> 10, 311 -> 11. Others stay missing/in_progress.
INSERT INTO assignment_progress(assignment_id,student_id,status,completed_at)
  SELECT pg_temp.u(a), pg_temp.u(10+s), 'completed', now()
  FROM (VALUES (301,12),(309,3),(310,2),(311,1)) v(a,k), generate_series(1,k) s;
INSERT INTO assignment_progress(assignment_id,student_id,status)
  VALUES (pg_temp.u(310),pg_temp.u(20),'in_progress');

SET LOCAL ROLE authenticated;

-- Cross-class isolation on assignments.
SELECT pg_temp.act(1);
SELECT pg_temp.eq((select count(*) from assignments where class_id<>pg_temp.u(101)),0,'admin other class');
SELECT pg_temp.eq(pg_temp.rows($q$update assignments set title='z' where id=pg_temp.u(400)$q$),0,'admin update other class');
SELECT pg_temp.fails($q$insert into assignments(class_id,title) values (pg_temp.u(102),'x')$q$,'row-level security');
SELECT pg_temp.act(2);
SELECT pg_temp.eq((select count(*) from assignments),6,'walkel own class only');
SELECT pg_temp.act(51);
SELECT pg_temp.eq((select count(*) from assignments),1,'walkel class B');

-- Class links cannot be rewritten by a signed-in admin.
SELECT pg_temp.act(1);
SELECT pg_temp.fails($q$update profiles set class_id=pg_temp.u(102) where id=pg_temp.u(1)$q$,'Profile class');
SELECT pg_temp.fails($q$update subjects set class_id=pg_temp.u(102) where id=pg_temp.u(201)$q$,'VALIDATION_ERROR');
SELECT pg_temp.eq(pg_temp.rows($q$update subjects set class_id=pg_temp.u(102) where id=pg_temp.u(209)$q$),1,'unused subject moves');

-- Photos, while active.
SELECT pg_temp.eq(pg_temp.rows(pg_temp.up(101,300,1)),1,'admin upload');
SELECT pg_temp.eq(pg_temp.rows(pg_temp.up(101,301,1)),1,'upload before archive');
SELECT pg_temp.fails(pg_temp.up(101,400,1),'ASSIGNMENT_NOT_FOUND');
SELECT pg_temp.fails(pg_temp.up(102,400,1),'row-level security');
SELECT pg_temp.fails($q$insert into storage.objects(bucket_id,name) values ('assignment-photos','a/b.jpg')$q$,'VALIDATION_ERROR');
SELECT pg_temp.act(11);
SELECT pg_temp.fails(pg_temp.up(101,300,2),'row-level security');
SELECT pg_temp.eq((select count(*) from storage.objects),2,'student reads');
SELECT pg_temp.eq(pg_temp.rows($q$delete from storage.objects$q$),0,'student delete');
SELECT pg_temp.fails($q$update storage.objects set version='s'$q$,'row-level security');
SELECT pg_temp.act(2);
SELECT pg_temp.fails(pg_temp.up(101,300,2),'row-level security');
SELECT pg_temp.eq((select count(*) from storage.objects),2,'walkel reads');
SELECT pg_temp.eq(pg_temp.rows($q$delete from storage.objects$q$),0,'walkel delete');
SELECT pg_temp.act(50);
SELECT pg_temp.eq((select count(*) from storage.objects),0,'other-class admin reads none');
SELECT pg_temp.eq(pg_temp.rows($q$delete from storage.objects$q$),0,'other-class admin delete');

-- Archive authorization and boundaries.
SELECT pg_temp.act(11);
SELECT pg_temp.fails($q$select archive_assignment(pg_temp.u(301))$q$,'FORBIDDEN');
SELECT pg_temp.act(2);
SELECT pg_temp.fails($q$select archive_assignment(pg_temp.u(301))$q$,'FORBIDDEN');
SELECT pg_temp.act(50);
SELECT pg_temp.fails($q$select archive_assignment(pg_temp.u(301))$q$,'ASSIGNMENT_NOT_FOUND');
SELECT pg_temp.act(1);
SELECT pg_temp.fails($q$update assignments set status='archived'$q$,'permission denied');
SELECT pg_temp.eq((archive_assignment(pg_temp.u(301))->>'incomplete_count')::int,0,'0 incomplete');
SELECT pg_temp.eq((archive_assignment(pg_temp.u(309))->>'incomplete_count')::int,9,'9 incomplete');
SELECT pg_temp.fails($q$select archive_assignment(pg_temp.u(310))$q$,'ASSIGNMENT_NOT_ARCHIVABLE');
SELECT pg_temp.fails($q$select archive_assignment(pg_temp.u(311))$q$,'ASSIGNMENT_NOT_ARCHIVABLE');
SELECT pg_temp.fails($q$select archive_assignment(pg_temp.u(312))$q$,'ASSIGNMENT_NOT_ARCHIVABLE');
SELECT pg_temp.act(60);
SELECT pg_temp.eq((archive_assignment(pg_temp.u(503))->>'incomplete_count')::int,0,'0 students');
SELECT pg_temp.act(70);
SELECT pg_temp.eq((archive_assignment(pg_temp.u(504))->>'incomplete_count')::int,1,'1 student');
SELECT pg_temp.act(80);
SELECT pg_temp.eq((archive_assignment(pg_temp.u(505))->>'incomplete_count')::int,9,'9 students, no rows');
SELECT pg_temp.act(90);
SELECT pg_temp.fails($q$select archive_assignment(pg_temp.u(506))$q$,'ASSIGNMENT_NOT_ARCHIVABLE');

-- archived_at is set once, even for the table owner.
RESET ROLE;
UPDATE assignments SET retain_files=true WHERE id=pg_temp.u(301);
SELECT pg_temp.fails($q$update assignments set archived_at=now()+interval '1 day' where id=pg_temp.u(301)$q$,'ASSIGNMENT_ARCHIVED');
SELECT pg_temp.fails($q$update assignments set status='active', archived_at=null where id=pg_temp.u(301)$q$,'ASSIGNMENT_ARCHIVED');
CREATE TEMP TABLE first_archive AS SELECT archived_at FROM assignments WHERE id=pg_temp.u(301);
GRANT SELECT ON first_archive TO authenticated;
SET LOCAL ROLE authenticated;
SELECT pg_temp.act(1);
SELECT pg_temp.eq((select count(*) from first_archive f
  where f.archived_at=(archive_assignment(pg_temp.u(301))->>'archived_at')::timestamptz),1,'idempotent');

-- Archived: immutable, no uploads, labels still manageable.
SELECT pg_temp.fails($q$update assignments set title='z' where id=pg_temp.u(301)$q$,'ASSIGNMENT_ARCHIVED');
SELECT pg_temp.fails($q$update assignments set attachment_path='z' where id=pg_temp.u(301)$q$,'ASSIGNMENT_ARCHIVED');
SELECT pg_temp.fails(pg_temp.up(101,301,2),'ASSIGNMENT_ARCHIVED');
SELECT pg_temp.fails($q$update storage.objects set version='2' where name=pg_temp.path(101,301,1)$q$,'ASSIGNMENT_ARCHIVED');
SELECT pg_temp.fails($q$update storage.objects set name=pg_temp.path(101,300,9) where name=pg_temp.path(101,301,1)$q$,'ASSIGNMENT_ARCHIVED');
RESET ROLE;  -- Storage's final write and signed uploads bypass RLS
SELECT pg_temp.fails(pg_temp.up(101,301,3),'ASSIGNMENT_ARCHIVED');
SET LOCAL ROLE authenticated;
SELECT pg_temp.act(11);
INSERT INTO assignment_labels(assignment_id,name,visibility) VALUES (pg_temp.u(301),'after','public');
SELECT pg_temp.eq(pg_temp.rows($q$update assignment_labels set visibility='private'$q$),1,'label edit after archive');
SELECT pg_temp.eq(pg_temp.rows($q$delete from assignment_labels$q$),1,'label delete after archive');

-- public -> private and DELETE each free a slot.
INSERT INTO assignment_labels(assignment_id,name,visibility)
  SELECT pg_temp.u(300),'p'||n,'public' FROM generate_series(1,5) n;
INSERT INTO assignment_labels(assignment_id,name,visibility) VALUES (pg_temp.u(300),'q','private'),(pg_temp.u(300),'r','private');
UPDATE assignment_labels SET visibility='private' WHERE name='p1';
UPDATE assignment_labels SET visibility='public' WHERE name='q';
SELECT pg_temp.fails($q$update assignment_labels set visibility='public' where name='r'$q$,'PUBLIC_LABEL_LIMIT_REACHED');
DELETE FROM assignment_labels WHERE name='p2';
UPDATE assignment_labels SET visibility='public' WHERE name='r';
SELECT pg_temp.act(12);
SELECT pg_temp.eq((select count(*) from assignment_labels),5,'private isolated');

SET LOCAL ROLE anon;
SELECT pg_temp.eq((select count(*) from storage.objects),0,'anon reads none');
SELECT pg_temp.fails(pg_temp.up(101,300,5),'row-level security');
SELECT pg_temp.fails($q$select archive_assignment(pg_temp.u(300))$q$,'permission denied');
RESET ROLE;
SET LOCAL test.uid = '';

-- Privileges.
SELECT pg_temp.eq((select count(*) from pg_proc p where p.pronamespace='public'::regnamespace and p.proname in
 ('guard_assignment_write','guard_subject_class_change','guard_assignment_photo_object','write_assignment_progress',
  'normalize_assignment_label','enforce_public_label_limit')
 and (has_function_privilege('authenticated',p.oid,'execute') or has_function_privilege('anon',p.oid,'execute'))),0,'internal execute');
SELECT pg_temp.eq((select count(*) from pg_proc p where p.pronamespace='public'::regnamespace and p.proname in
 ('set_assignment_progress','admin_set_assignment_progress','get_assignment_progress_summary','archive_assignment')
 and has_function_privilege('authenticated',p.oid,'execute') and not has_function_privilege('anon',p.oid,'execute')
 and p.prosecdef and p.proconfig @> array['search_path=""']),4,'client rpcs');
SELECT pg_temp.eq((select count(*) from unnest(array['status','archived_at','retain_files','created_by','class_id']) c
 where has_column_privilege('authenticated','public.assignments',c,'update')),0,'column update');
SELECT pg_temp.eq((select count(*) from unnest(array['assignments','assignment_progress','assignment_labels']) t,
 unnest(array['select','insert','update','delete','truncate']) p
 where has_table_privilege('anon','public.'||t,p)),0,'anon tables');
SELECT pg_temp.eq((select count(*) from storage.buckets where id='assignment-photos' and not public
 and file_size_limit=10485760 and allowed_mime_types=array['image/jpeg','image/png','image/webp']),1,'bucket');

ROLLBACK;
\echo ALL HARDENING TESTS PASSED
