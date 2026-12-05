DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'bemba_app') THEN
        CREATE ROLE bemba_app WITH LOGIN;
    END IF;
END
$$;

GRANT rds_iam TO bemba_app;

GRANT CONNECT ON DATABASE bembafarma TO bemba_app;
GRANT USAGE ON SCHEMA public TO bemba_app;

GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO bemba_app;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO bemba_app;

ALTER DEFAULT PRIVILEGES IN SCHEMA public
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO bemba_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA public
    GRANT USAGE, SELECT ON SEQUENCES TO bemba_app;

SELECT rolname, rolcanlogin
FROM pg_roles
WHERE rolname = 'bemba_app';
