defmodule Ehos.Repo.Migrations.CreateStateChanges do
  use Ecto.Migration

  @role "ehos_app"

  # D-266 (#2442): what the database itself writes down of each change of rights, and the report it
  # adds to the audit record, as the transaction commits, when no decision explains the change.
  #
  # Both functions run as the owner, with a fixed search path and every name of ours qualified: they
  # write where the runtime role cannot, and a temporary table of the same name catches nothing.
  # Nobody else may execute them, which PostgreSQL asks for only when a trigger is made: otherwise
  # the runtime role could hang them on a temporary table and write notes of changes never made.
  def up do
    # No foreign keys: a note outlives the row it is about, and never keeps one from being deleted.
    execute("""
    CREATE TABLE public.state_changes (
      id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
      changed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
      transaction xid8 NOT NULL DEFAULT pg_current_xact_id(),
      table_name text NOT NULL,
      operation text NOT NULL,
      row_id text NOT NULL,
      columns text[] NOT NULL,
      kept jsonb NOT NULL,
      was jsonb NOT NULL,
      database_role text NOT NULL,
      address inet
    )
    """)

    # Each governance node reads the changes made since it last did, by their transaction.
    execute("CREATE INDEX state_changes_transaction_index ON public.state_changes (transaction)")

    # And one that starts reads those of the last day, by the time as audit_events keeps it.
    execute("""
    CREATE INDEX state_changes_changed_at_index
    ON public.state_changes ((changed_at AT TIME ZONE 'UTC'))
    """)

    # The default privileges gave the runtime role every right a table has.
    execute("REVOKE ALL ON public.state_changes FROM #{@role}")
    execute("REVOKE ALL ON SEQUENCE public.state_changes_id_seq FROM #{@role}")
    execute("GRANT SELECT ON public.state_changes TO #{@role}")

    execute("""
    CREATE FUNCTION public.state_changes_are_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      RAISE EXCEPTION 'state_changes is append-only (D-266)' USING ERRCODE = 'restrict_violation';
    END
    $$
    """)

    execute("""
    CREATE TRIGGER state_changes_are_append_only
    BEFORE UPDATE OR DELETE ON public.state_changes
    FOR EACH ROW EXECUTE FUNCTION public.state_changes_are_append_only()
    """)

    execute("""
    CREATE TRIGGER state_changes_are_not_truncated
    BEFORE TRUNCATE ON public.state_changes
    FOR EACH STATEMENT EXECUTE FUNCTION public.state_changes_are_append_only()
    """)

    # A trigger gives it three lists of columns, separated by spaces:
    #   1. those whose change is not traced. Every other one is, a column added later too, and the
    #      id: a row that takes another's id takes what others say of that id;
    #   2. those of the first traced once they are emptied, as a used recovery code made unused;
    #   3. those whose values are kept. Any other column that changed is only named: a password's
    #      hash, a secret, a key or an email address is never written here.
    execute("""
    CREATE FUNCTION public.trace_change_of_rights() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
    DECLARE
      untraced text[] := string_to_array(TG_ARGV[0], ' ');
      emptied text[] := string_to_array(TG_ARGV[1], ' ');
      keep text[] := string_to_array(TG_ARGV[2], ' ');
      old_row jsonb := CASE WHEN TG_OP = 'INSERT' THEN '{}' ELSE to_jsonb(OLD) END;
      new_row jsonb := CASE WHEN TG_OP = 'DELETE' THEN '{}' ELSE to_jsonb(NEW) END;
      this_row jsonb := CASE WHEN TG_OP = 'DELETE' THEN old_row ELSE new_row END;
      changed text[];
    BEGIN
      -- A column with no value reads as one that is absent, so an insert names the columns it
      -- filled and a delete those that held something.
      SELECT coalesce(array_agg(name ORDER BY name), '{}') INTO changed
      FROM jsonb_object_keys(this_row) AS name
      WHERE coalesce(old_row -> name, 'null') <> coalesce(new_row -> name, 'null');

      IF TG_OP = 'UPDATE'
        AND changed <@ untraced
        AND NOT EXISTS (
          SELECT FROM unnest(emptied) AS name
          WHERE name = ANY (changed) AND new_row -> name = 'null'
        )
      THEN
        RETURN NULL;
      END IF;

      INSERT INTO public.state_changes
        (table_name, operation, row_id, columns, kept, was, database_role, address)
      VALUES (
        TG_TABLE_NAME,
        lower(TG_OP),
        this_row ->> 'id',
        changed,
        (SELECT coalesce(jsonb_object_agg(key, value), '{}') FROM jsonb_each(this_row)
         WHERE key = ANY (keep) AND value <> 'null'),
        CASE WHEN TG_OP = 'UPDATE' THEN
          (SELECT coalesce(jsonb_object_agg(key, value), '{}') FROM jsonb_each(old_row)
           WHERE key = ANY (keep || 'id'::text) AND key = ANY (changed))
        ELSE '{}' END,
        session_user,
        inet_client_addr()
      );

      RETURN NULL;
    END
    $$
    """)

    # By the transaction alone, never by a time: a clock can step back, and a session has a time zone.
    # A report explains nothing, or one written by hand would hide the change beside it.
    execute("""
    CREATE FUNCTION public.report_change_outside() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
    BEGIN
      IF NOT EXISTS (
        SELECT FROM public.audit_events
        WHERE transaction = NEW.transaction
          AND outcome = 'allowed'
          AND action <> 'rights.change_outside'
      ) THEN
        INSERT INTO public.audit_events (id, occurred_at, via, action, outcome, details)
        VALUES (
          gen_random_uuid(),
          clock_timestamp() AT TIME ZONE 'UTC',
          'governance',
          'rights.change_outside',
          'allowed',
          jsonb_build_object(
            'change', NEW.id,
            'table', NEW.table_name,
            'operation', NEW.operation,
            'row', NEW.row_id,
            'columns', to_jsonb(NEW.columns),
            'values', NEW.kept,
            'was', NEW.was,
            'database_role', NEW.database_role,
            'address', host(NEW.address)
          )
        );
      END IF;

      RETURN NULL;
    END
    $$
    """)

    for function <- ~w(trace_change_of_rights report_change_outside),
        do: execute("REVOKE EXECUTE ON FUNCTION public.#{function}() FROM PUBLIC")

    # Deferred: a decision writes its audit row after the change.
    execute("""
    CREATE CONSTRAINT TRIGGER report_change_outside
    AFTER INSERT ON public.state_changes
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION public.report_change_outside()
    """)
  end

  def down do
    # A test rolls migrations back inside its own transaction, where reports are still due: a table
    # with a trigger due is not dropped, and the older constraints refuse a report. Each is let go.
    execute("""
    CREATE OR REPLACE FUNCTION public.report_change_outside() RETURNS trigger
    LANGUAGE plpgsql AS $$ BEGIN RETURN NULL; END $$
    """)

    execute("SET CONSTRAINTS public.report_change_outside IMMEDIATE")
    execute("DROP TABLE public.state_changes")
    execute("DROP FUNCTION public.report_change_outside()")

    # With any trigger still on it: the next migration makes them one table at a time, and one that
    # stopped part way is not recorded, so a rollback does not run its `down`.
    execute("SET LOCAL lock_timeout = '5s'")
    execute("DROP FUNCTION public.trace_change_of_rights() CASCADE")
    execute("DROP FUNCTION public.state_changes_are_append_only()")
  end
end
