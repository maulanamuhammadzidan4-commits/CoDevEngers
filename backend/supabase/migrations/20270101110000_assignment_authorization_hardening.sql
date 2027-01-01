-- Hardening of M2-M4: class-scoped assignment access, archived immutability,
-- and integrity of the class links the authorization depends on.

DROP POLICY "Admins manage assignments" ON public.assignments;
CREATE POLICY "Admins manage assignments"
ON public.assignments FOR ALL TO authenticated
USING (public.is_admin() AND class_id = public.current_user_class_id())
WITH CHECK (public.is_admin() AND class_id = public.current_user_class_id());

DROP POLICY "WalKel read assignments" ON public.assignments;
CREATE POLICY "WalKel read assignments"
ON public.assignments FOR SELECT TO authenticated
USING (public.is_walkel() AND class_id = public.current_user_class_id());

CREATE OR REPLACE FUNCTION public.guard_assignment_write()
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
        -- Applies to every caller. Only retention protection may still change.
        IF OLD.status = 'archived'
           AND (pg_catalog.to_jsonb(NEW) - 'retain_files' - 'updated_at')
               IS DISTINCT FROM (pg_catalog.to_jsonb(OLD) - 'retain_files' - 'updated_at') THEN
            RAISE EXCEPTION 'ASSIGNMENT_ARCHIVED';
        END IF;
        IF NEW.class_id IS DISTINCT FROM OLD.class_id
           OR NEW.created_by IS DISTINCT FROM OLD.created_by THEN
            RAISE EXCEPTION 'VALIDATION_ERROR' USING DETAIL = 'class_id and created_by are immutable';
        END IF;
        NEW.updated_at := now();
    END IF;

    IF NEW.subject_id IS NOT NULL
       AND (TG_OP = 'INSERT' OR NEW.subject_id IS DISTINCT FROM OLD.subject_id) THEN
        -- FOR SHARE blocks a concurrent move of the subject to another class.
        PERFORM 1 FROM public.subjects s
        WHERE s.id = NEW.subject_id AND s.class_id = NEW.class_id
        FOR SHARE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'VALIDATION_ERROR' USING DETAIL = 'subject belongs to another class';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE FUNCTION public.guard_subject_class_change()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM public.assignments a
               WHERE a.subject_id = OLD.id AND a.class_id <> NEW.class_id) THEN
        RAISE EXCEPTION 'VALIDATION_ERROR' USING DETAIL = 'subject is used by assignments of another class';
    END IF;
    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.guard_subject_class_change() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER guard_subject_class_change_trigger
BEFORE UPDATE OF class_id ON public.subjects
FOR EACH ROW WHEN (OLD.class_id IS DISTINCT FROM NEW.class_id)
EXECUTE FUNCTION public.guard_subject_class_change();

-- Every class check reads profiles.class_id, and admins may update profiles,
-- so a signed-in user must not be able to move a profile between classes.
CREATE OR REPLACE FUNCTION public.protect_profile_identity()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    IF auth.uid() IS NOT NULL THEN
        IF NEW.role IS DISTINCT FROM OLD.role THEN
            RAISE EXCEPTION 'Profile role cannot be changed through the application';
        END IF;
        IF NEW.id IS DISTINCT FROM OLD.id THEN
            RAISE EXCEPTION 'Profile identity cannot be changed';
        END IF;
        IF NEW.class_id IS DISTINCT FROM OLD.class_id THEN
            RAISE EXCEPTION 'Profile class cannot be changed through the application';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;
