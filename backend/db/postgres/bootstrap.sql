DO $$
DECLARE
    r text;
    roles text[] := ARRAY['bemba_app', 'bemba_pagos', 'bemba_fiscal', 'bemba_jobs'];
BEGIN
    FOREACH r IN ARRAY roles LOOP
        IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN
            EXECUTE format('CREATE ROLE %I WITH LOGIN', r);
        END IF;

        EXECUTE format('GRANT rds_iam TO %I', r);
        EXECUTE format('GRANT CONNECT ON DATABASE bembafarma TO %I', r);
        EXECUTE format('GRANT USAGE ON SCHEMA public TO %I', r);
        EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO %I', r);
        EXECUTE format('GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO %I', r);
        EXECUTE format('ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO %I', r);
        EXECUTE format('ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO %I', r);
    END LOOP;
END
$$;

SELECT rolname, rolcanlogin
FROM pg_roles
WHERE rolname LIKE 'bemba_%'
ORDER BY rolname;
