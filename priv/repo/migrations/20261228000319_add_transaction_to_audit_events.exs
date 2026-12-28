defmodule Ehos.Repo.Migrations.AddTransactionToAuditEvents do
  use Ecto.Migration

  # D-262 (#2442): each audit row says which transaction wrote it, so the database can tell a change
  # of rights with a decision beside it from one without. A trigger sets it, whatever the insert
  # says, so a row added later cannot name an earlier transaction. Rows written before have none.
  #
  # Alone in its transaction, before anything traces a change: adding the column waits for each
  # transaction that wrote an audit row, so no traced change has an audit row without it. A
  # decision writes its audit row last, so holding this table's lock and another's at once could
  # deadlock with one. No row is rewritten.
  def up do
    execute("SET LOCAL lock_timeout = '5s'")
    execute("ALTER TABLE audit_events ADD COLUMN transaction xid8")

    execute("""
    CREATE FUNCTION public.audit_events_name_their_transaction() RETURNS trigger
    LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
    BEGIN
      NEW.transaction := pg_current_xact_id();
      RETURN NEW;
    END
    $$
    """)

    execute("""
    CREATE TRIGGER audit_events_name_their_transaction
    BEFORE INSERT ON audit_events
    FOR EACH ROW EXECUTE FUNCTION public.audit_events_name_their_transaction()
    """)
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")
    execute("DROP TRIGGER audit_events_name_their_transaction ON audit_events")
    execute("DROP FUNCTION public.audit_events_name_their_transaction()")
    execute("ALTER TABLE audit_events DROP COLUMN transaction")
  end
end
