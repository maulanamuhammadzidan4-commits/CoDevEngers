-- Private bucket for assignment photos and its authorization.

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('assignment-photos', 'assignment-photos', FALSE, 10485760,
        ARRAY['image/jpeg', 'image/png', 'image/webp'])
ON CONFLICT (id) DO UPDATE SET
    public = FALSE,
    file_size_limit = EXCLUDED.file_size_limit,
    allowed_mime_types = EXCLUDED.allowed_mime_types;

-- These two were created by hand in production; create them only where missing.
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'storage'
                   AND tablename = 'objects' AND policyname = 'Admins manage assignment photos') THEN
        CREATE POLICY "Admins manage assignment photos"
        ON storage.objects FOR ALL TO authenticated
        USING (bucket_id = 'assignment-photos' AND public.is_admin())
        WITH CHECK (bucket_id = 'assignment-photos' AND public.is_admin());
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'storage'
                   AND tablename = 'objects' AND policyname = 'Class members read assignment photos') THEN
        CREATE POLICY "Class members read assignment photos"
        ON storage.objects FOR SELECT TO authenticated
        USING (bucket_id = 'assignment-photos'
               AND split_part(name, '/', 1) = public.current_user_class_id()::text
               AND public.current_app_role() IN ('student'::public.app_role, 'walkel'::public.app_role));
    END IF;
END $$;

-- RESTRICTIVE policies are a ceiling: no permissive policy can exceed them.
CREATE POLICY "Assignment photos class ceiling"
ON storage.objects AS RESTRICTIVE FOR ALL TO authenticated
USING (
    bucket_id <> 'assignment-photos'
    OR (split_part(name, '/', 1) = public.current_user_class_id()::text
        AND public.current_app_role() IN
            ('admin'::public.app_role, 'student'::public.app_role, 'walkel'::public.app_role))
)
WITH CHECK (
    bucket_id <> 'assignment-photos'
    OR (public.is_admin() AND EXISTS (
        SELECT 1 FROM public.assignments a
        WHERE a.class_id = public.current_user_class_id()
          AND a.class_id::text = split_part(objects.name, '/', 1)
          AND a.id::text = split_part(objects.name, '/', 2)
          AND a.status = 'active'))
);

-- Only admins may delete; a restrictive DELETE policy leaves reads untouched.
CREATE POLICY "Assignment photos delete ceiling"
ON storage.objects AS RESTRICTIVE FOR DELETE TO authenticated
USING (bucket_id <> 'assignment-photos' OR public.is_admin());

CREATE POLICY "Assignment photos deny anon"
ON storage.objects AS RESTRICTIVE FOR ALL TO anon
USING (bucket_id <> 'assignment-photos')
WITH CHECK (bucket_id <> 'assignment-photos');

-- RLS alone is not enough: Storage writes the final row as a superuser, and a
-- signed upload URL can be used after the assignment was archived. Triggers
-- still run then. The row lock also serializes uploads with archive_assignment.
CREATE FUNCTION public.guard_assignment_photo_object()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_status TEXT;
    c_uuid CONSTANT TEXT := '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
BEGIN
    IF TG_OP = 'UPDATE' AND OLD.bucket_id = 'assignment-photos'
       AND NEW.bucket_id IS DISTINCT FROM OLD.bucket_id THEN
        RAISE EXCEPTION 'VALIDATION_ERROR' USING DETAIL = 'assignment photos cannot leave their bucket';
    END IF;
    -- A rename or move must not take a file away from an archived assignment.
    IF TG_OP = 'UPDATE' AND OLD.bucket_id = 'assignment-photos' THEN
        SELECT a.status INTO v_status
        FROM public.assignments a
        WHERE a.id::text = pg_catalog.split_part(OLD.name, '/', 2)
        FOR SHARE;
        IF v_status = 'archived' THEN RAISE EXCEPTION 'ASSIGNMENT_ARCHIVED'; END IF;
    END IF;

    IF NEW.bucket_id IS DISTINCT FROM 'assignment-photos' THEN
        RETURN NEW;
    END IF;

    IF NEW.name !~ ('^' || c_uuid || '/' || c_uuid || '/' || c_uuid || '\.(jpg|jpeg|png|webp|JPG|JPEG|PNG|WEBP)$') THEN
        RAISE EXCEPTION 'VALIDATION_ERROR' USING DETAIL = 'invalid object path';
    END IF;

    SELECT a.status INTO v_status
    FROM public.assignments a
    WHERE a.id = pg_catalog.split_part(NEW.name, '/', 2)::uuid
      AND a.class_id = pg_catalog.split_part(NEW.name, '/', 1)::uuid
    FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'ASSIGNMENT_NOT_FOUND'; END IF;
    IF v_status <> 'active' THEN RAISE EXCEPTION 'ASSIGNMENT_ARCHIVED'; END IF;

    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.guard_assignment_photo_object() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER guard_assignment_photo_object_trigger
BEFORE INSERT OR UPDATE OF bucket_id, name, version, metadata ON storage.objects
FOR EACH ROW EXECUTE FUNCTION public.guard_assignment_photo_object();
