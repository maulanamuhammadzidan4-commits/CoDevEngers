-- M3: lazy-created progress. Clients read via RLS and write only via RPC.

CREATE TABLE public.assignment_progress (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    assignment_id UUID NOT NULL REFERENCES public.assignments(id) ON DELETE RESTRICT,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
    status TEXT NOT NULL CHECK (status IN ('not_started', 'in_progress', 'completed')),
    completed_at TIMESTAMPTZ,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (assignment_id, student_id),
    CHECK ((status = 'completed') = (completed_at IS NOT NULL))
);

CREATE INDEX idx_assignment_progress_student ON public.assignment_progress (student_id);

ALTER TABLE public.assignment_progress ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.assignment_progress FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.assignment_progress TO authenticated;

CREATE POLICY "Students read own progress"
ON public.assignment_progress FOR SELECT TO authenticated
USING (
    student_id = (SELECT auth.uid())
    AND public.current_app_role() = 'student'::public.app_role
    AND EXISTS (SELECT 1 FROM public.assignments a
                WHERE a.id = assignment_id AND a.class_id = public.current_user_class_id())
);

CREATE POLICY "Admins and WalKel read class progress"
ON public.assignment_progress FOR SELECT TO authenticated
USING (
    (public.is_admin() OR public.is_walkel())
    AND EXISTS (SELECT 1 FROM public.assignments a
                WHERE a.id = assignment_id AND a.class_id = public.current_user_class_id())
);

-- Internal writer. Not executable by clients.
CREATE FUNCTION public.write_assignment_progress(
    p_assignment_id UUID, p_student_id UUID, p_status TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_status TEXT;
    v_row public.assignment_progress;
BEGIN
    IF p_status IS NULL OR p_status NOT IN ('not_started', 'in_progress', 'completed') THEN
        RAISE EXCEPTION 'VALIDATION_ERROR';
    END IF;

    -- FOR SHARE blocks a concurrent archive until this write commits.
    SELECT a.status INTO v_status
    FROM public.assignments a
    WHERE a.id = p_assignment_id AND a.class_id = public.current_user_class_id()
    FOR SHARE;

    IF NOT FOUND THEN RAISE EXCEPTION 'ASSIGNMENT_NOT_FOUND'; END IF;
    IF v_status = 'archived' THEN RAISE EXCEPTION 'ASSIGNMENT_ARCHIVED'; END IF;

    INSERT INTO public.assignment_progress AS p
        (assignment_id, student_id, status, completed_at, updated_at)
    VALUES (p_assignment_id, p_student_id, p_status,
            CASE WHEN p_status = 'completed' THEN now() END, now())
    ON CONFLICT (assignment_id, student_id) DO UPDATE SET
        status = EXCLUDED.status,
        completed_at = CASE WHEN EXCLUDED.status = 'completed'
                            THEN COALESCE(p.completed_at, EXCLUDED.completed_at) END,
        updated_at = EXCLUDED.updated_at
    RETURNING * INTO v_row;

    RETURN to_jsonb(v_row) - 'id';
END;
$$;

CREATE FUNCTION public.set_assignment_progress(p_assignment_id UUID, p_status TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    IF auth.uid() IS NULL THEN RAISE EXCEPTION 'UNAUTHENTICATED'; END IF;
    IF public.current_app_role() IS DISTINCT FROM 'student'::public.app_role THEN
        RAISE EXCEPTION 'FORBIDDEN';
    END IF;
    RETURN public.write_assignment_progress(p_assignment_id, auth.uid(), p_status);
END;
$$;

CREATE FUNCTION public.admin_set_assignment_progress(
    p_assignment_id UUID, p_student_id UUID, p_status TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    IF auth.uid() IS NULL THEN RAISE EXCEPTION 'UNAUTHENTICATED'; END IF;
    IF NOT public.is_admin() THEN RAISE EXCEPTION 'FORBIDDEN'; END IF;
    IF NOT EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id = p_student_id
          AND p.role = 'student'::public.app_role
          AND p.class_id = public.current_user_class_id()
    ) THEN
        RAISE EXCEPTION 'VALIDATION_ERROR' USING DETAIL = 'target is not a student of this class';
    END IF;
    RETURN public.write_assignment_progress(p_assignment_id, p_student_id, p_status);
END;
$$;

CREATE FUNCTION public.get_assignment_progress_summary(p_assignment_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_class UUID;
    v_result JSONB;
BEGIN
    IF auth.uid() IS NULL THEN RAISE EXCEPTION 'UNAUTHENTICATED'; END IF;
    IF NOT (public.is_admin() OR public.is_walkel()) THEN RAISE EXCEPTION 'FORBIDDEN'; END IF;

    SELECT a.class_id INTO v_class
    FROM public.assignments a
    WHERE a.id = p_assignment_id AND a.class_id = public.current_user_class_id();
    IF NOT FOUND THEN RAISE EXCEPTION 'ASSIGNMENT_NOT_FOUND'; END IF;

    SELECT jsonb_build_object(
        'assignment_id', p_assignment_id,
        'total_students', count(*),
        'completed_count', count(*) FILTER (WHERE ap.status = 'completed'),
        'incomplete_count', count(*) FILTER (WHERE ap.status IS DISTINCT FROM 'completed'),
        'students', COALESCE(jsonb_agg(jsonb_build_object(
            'student_id', p.id,
            'full_name', p.full_name,
            'student_number', p.student_number,
            'status', COALESCE(ap.status, 'not_started'),
            'completed_at', ap.completed_at,
            'updated_at', ap.updated_at
        ) ORDER BY p.student_number, p.full_name, p.id), '[]'::jsonb))
    INTO v_result
    FROM public.profiles p
    LEFT JOIN public.assignment_progress ap
           ON ap.student_id = p.id AND ap.assignment_id = p_assignment_id
    WHERE p.class_id = v_class AND p.role = 'student'::public.app_role;

    RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.write_assignment_progress(UUID, UUID, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.set_assignment_progress(UUID, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_set_assignment_progress(UUID, UUID, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_assignment_progress_summary(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_assignment_progress(UUID, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_set_assignment_progress(UUID, UUID, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_assignment_progress_summary(UUID) TO authenticated;
