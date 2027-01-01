-- M2: assignment lifecycle columns, validation, and client privileges.

ALTER TABLE public.assignments
    ADD COLUMN status TEXT NOT NULL DEFAULT 'active',
    ADD COLUMN archived_at TIMESTAMPTZ,
    ADD COLUMN retain_files BOOLEAN NOT NULL DEFAULT FALSE,
    ADD CONSTRAINT assignments_status_valid CHECK (status IN ('active', 'archived')),
    ADD CONSTRAINT assignments_archive_consistent
        CHECK ((status = 'archived') = (archived_at IS NOT NULL));

COMMENT ON COLUMN public.assignments.archived_at IS 'Set once by the archive process; never by clients';
COMMENT ON COLUMN public.assignments.retain_files IS 'Suspends photo deletion; does not block archiving';

CREATE INDEX idx_assignments_class_status_order
    ON public.assignments (class_id, status, assigned_at DESC, id DESC);

CREATE FUNCTION public.guard_assignment_write()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF auth.uid() IS NOT NULL THEN
            NEW.created_by := auth.uid();
        END IF;
    ELSE
        IF NEW.class_id IS DISTINCT FROM OLD.class_id
           OR NEW.created_by IS DISTINCT FROM OLD.created_by THEN
            RAISE EXCEPTION 'VALIDATION_ERROR' USING DETAIL = 'class_id and created_by are immutable';
        END IF;
        NEW.updated_at := now();
    END IF;

    -- Only checked when the link changes, so old rows stay editable.
    IF NEW.subject_id IS NOT NULL
       AND (TG_OP = 'INSERT' OR NEW.subject_id IS DISTINCT FROM OLD.subject_id)
       AND NOT EXISTS (
           SELECT 1 FROM public.subjects s
           WHERE s.id = NEW.subject_id AND s.class_id = NEW.class_id
       ) THEN
        RAISE EXCEPTION 'VALIDATION_ERROR' USING DETAIL = 'subject belongs to another class';
    END IF;

    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.guard_assignment_write() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER guard_assignment_write_trigger
BEFORE INSERT OR UPDATE ON public.assignments
FOR EACH ROW EXECUTE FUNCTION public.guard_assignment_write();

-- No DELETE, and no client writes to server-managed columns.
REVOKE ALL ON public.assignments FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.assignments TO authenticated;
GRANT INSERT (class_id, subject_id, title, description, assigned_at, due_at, attachment_path)
    ON public.assignments TO authenticated;
GRANT UPDATE (subject_id, title, description, assigned_at, due_at, attachment_path)
    ON public.assignments TO authenticated;
