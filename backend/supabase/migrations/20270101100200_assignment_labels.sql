-- M4: labels. WalKel and anon have no access.

CREATE TABLE public.assignment_labels (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    assignment_id UUID NOT NULL REFERENCES public.assignments(id) ON DELETE RESTRICT,
    student_id UUID NOT NULL DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE RESTRICT,
    name TEXT NOT NULL CHECK (char_length(name) BETWEEN 1 AND 50),
    visibility TEXT NOT NULL CHECK (visibility IN ('public', 'private')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_assignment_labels_assignment ON public.assignment_labels (assignment_id, visibility);
CREATE INDEX idx_assignment_labels_student ON public.assignment_labels (student_id);

ALTER TABLE public.assignment_labels ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.assignment_labels FROM PUBLIC, anon, authenticated;
GRANT SELECT, DELETE ON public.assignment_labels TO authenticated;
GRANT INSERT (assignment_id, name, visibility) ON public.assignment_labels TO authenticated;
GRANT UPDATE (name, visibility) ON public.assignment_labels TO authenticated;

CREATE POLICY "Admins manage class labels"
ON public.assignment_labels FOR ALL TO authenticated
USING (public.is_admin() AND EXISTS (SELECT 1 FROM public.assignments a
       WHERE a.id = assignment_id AND a.class_id = public.current_user_class_id()))
WITH CHECK (public.is_admin() AND EXISTS (SELECT 1 FROM public.assignments a
       WHERE a.id = assignment_id AND a.class_id = public.current_user_class_id()));

CREATE POLICY "Students read visible labels"
ON public.assignment_labels FOR SELECT TO authenticated
USING (
    public.current_app_role() = 'student'::public.app_role
    AND (visibility = 'public' OR student_id = (SELECT auth.uid()))
    AND EXISTS (SELECT 1 FROM public.assignments a
                WHERE a.id = assignment_id AND a.class_id = public.current_user_class_id())
);

CREATE POLICY "Students create own labels"
ON public.assignment_labels FOR INSERT TO authenticated
WITH CHECK (
    public.current_app_role() = 'student'::public.app_role
    AND student_id = (SELECT auth.uid())
    AND EXISTS (SELECT 1 FROM public.assignments a
                WHERE a.id = assignment_id AND a.class_id = public.current_user_class_id())
);

CREATE POLICY "Students update own labels"
ON public.assignment_labels FOR UPDATE TO authenticated
USING (
    public.current_app_role() = 'student'::public.app_role
    AND student_id = (SELECT auth.uid())
    AND EXISTS (SELECT 1 FROM public.assignments a
                WHERE a.id = assignment_id AND a.class_id = public.current_user_class_id())
)
WITH CHECK (student_id = (SELECT auth.uid()));

CREATE POLICY "Students delete own labels"
ON public.assignment_labels FOR DELETE TO authenticated
USING (
    public.current_app_role() = 'student'::public.app_role
    AND student_id = (SELECT auth.uid())
    AND EXISTS (SELECT 1 FROM public.assignments a
                WHERE a.id = assignment_id AND a.class_id = public.current_user_class_id())
);

CREATE FUNCTION public.normalize_assignment_label()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    NEW.name := regexp_replace(NEW.name, '^\s+|\s+$', '', 'g');
    IF TG_OP = 'UPDATE' THEN NEW.updated_at := now(); END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER normalize_assignment_label_trigger
BEFORE INSERT OR UPDATE ON public.assignment_labels
FOR EACH ROW EXECUTE FUNCTION public.normalize_assignment_label();

-- AFTER trigger: runs only once RLS has accepted the row. The advisory lock
-- serializes writers per assignment (assumes READ COMMITTED, the default).
CREATE FUNCTION public.enforce_public_label_limit()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('assignment_label:' || NEW.assignment_id::text, 0));

    IF (SELECT count(*) FROM public.assignment_labels l
        WHERE l.assignment_id = NEW.assignment_id AND l.visibility = 'public') > 5 THEN
        RAISE EXCEPTION 'PUBLIC_LABEL_LIMIT_REACHED';
    END IF;
    RETURN NULL;
END;
$$;

CREATE TRIGGER enforce_public_label_limit_trigger
AFTER INSERT OR UPDATE OF visibility ON public.assignment_labels
FOR EACH ROW WHEN (NEW.visibility = 'public')
EXECUTE FUNCTION public.enforce_public_label_limit();

REVOKE ALL ON FUNCTION public.normalize_assignment_label() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.enforce_public_label_limit() FROM PUBLIC, anon, authenticated;
