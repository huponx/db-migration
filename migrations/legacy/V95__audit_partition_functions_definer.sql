-- The audit worker connects as the DML-only user of the cluster: it may not CREATE a table in schema public
-- (ERROR: permission denied for schema public) and it does not own the partitions, so it could not DROP them
-- either. The two operations run as the owner of the tables (the migration user) through SECURITY DEFINER
-- functions that only touch the monthly partitions of audit_events; search_path is pinned.
CREATE OR REPLACE FUNCTION audit_ensure_partition(d date) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    from_d date := date_trunc('month', d)::date;
    to_d   date := (date_trunc('month', d) + interval '1 month')::date;
    name   text := 'audit_events_' || to_char(from_d, 'YYYYMM');
BEGIN
    IF to_regclass(name) IS NULL THEN
        EXECUTE format('CREATE TABLE %I PARTITION OF audit_events FOR VALUES FROM (%L) TO (%L)', name, from_d, to_d);
    END IF;
    RETURN name;
END $$;

-- audit_drop_partition drops the monthly partition p of audit_events when it holds no rows; it returns whether it
-- did. Any other name (or a table that is not a partition of audit_events) is refused.
CREATE FUNCTION audit_drop_partition(p text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    has boolean;
BEGIN
    IF p !~ '^audit_events_[0-9]{6}$' THEN
        RAISE EXCEPTION 'not an audit partition: %', p;
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid
        WHERE i.inhparent = to_regclass('audit_events') AND c.relname = p
    ) THEN
        RETURN false;
    END IF;
    EXECUTE format('SELECT EXISTS (SELECT 1 FROM %I)', p) INTO has;
    IF has THEN
        RETURN false;
    END IF;
    EXECUTE format('DROP TABLE %I', p);
    RETURN true;
END $$;
