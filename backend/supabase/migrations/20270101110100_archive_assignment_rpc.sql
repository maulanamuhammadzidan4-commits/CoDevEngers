-- Admin-initiated archive. Eligible only while fewer than 10 students are incomplete.

CREATE FUNCTION public.archive_assignment(p_assignment_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_row public.assignments;
    v_incomplete BIGINT;
BEGIN
    IF auth.uid() IS NULL THEN RAISE EXCEPTION 'UNAUTHENTICATED'; END IF;
    IF NOT public.is_admin() THEN RAISE EXCEPTION 'FORBIDDEN'; END IF;

    -- Conflicts with the FOR SHARE taken by progress writes and photo uploads,
    -- so the count below (new snapshot, READ COMMITTED) includes their result.
    SELECT * INTO v_row
    FROM public.assignments a
    WHERE a.id = p_assignment_id AND a.class_id = public.current_user_class_id()
    FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'ASSIGNMENT_NOT_FOUND'; END IF;

    SELECT count(*) INTO v_incomplete
    FROM public.profiles p
    WHERE p.class_id = v_row.class_id
      AND p.role = 'student'::public.app_role
      AND NOT EXISTS (SELECT 1 FROM public.assignment_progress ap
                      WHERE ap.assignment_id = v_row.id
                        AND ap.student_id = p.id
                        AND ap.status = 'completed');

    -- Repeated calls return the original archived_at.
    IF v_row.status <> 'archived' THEN
        IF v_incomplete >= 10 THEN RAISE EXCEPTION 'ASSIGNMENT_NOT_ARCHIVABLE'; END IF;
        UPDATE public.assignments SET status = 'archived', archived_at = now()
        WHERE id = v_row.id
        RETURNING * INTO v_row;
    END IF;

    RETURN pg_catalog.jsonb_build_object(
        'assignment_id', v_row.id, 'status', v_row.status,
        'archived_at', v_row.archived_at, 'incomplete_count', v_incomplete);
END;
$$;

REVOKE ALL ON FUNCTION public.archive_assignment(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.archive_assignment(UUID) TO authenticated;
