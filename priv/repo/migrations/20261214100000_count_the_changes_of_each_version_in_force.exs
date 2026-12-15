defmodule Ehos.Repo.Migrations.CountTheChangesOfEachVersionInForce do
  use Ecto.Migration

  # D-228: the database counts each change of an application's version in force in an
  # environment, whoever writes it, so that a write by a governance plane that does not know the
  # count still breaks the grants it touches. Each grant names the count it was written at, and a
  # revoked grant keeps its row, with its last time. The columns come first, every count is 0, and
  # the trigger last, in the migration's one transaction: the first write after it keeps every
  # time.
  def up do
    alter table(:versions_in_force) do
      add :writes, :bigint, null: false, default: 0
    end

    alter table(:subscription_grants) do
      add :writes, :bigint, null: false, default: 0
      add :revoked, :boolean, null: false, default: false
    end

    execute("""
    CREATE FUNCTION versions_in_force_count_writes() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      NEW.writes := OLD.writes + 1;
      RETURN NEW;
    END
    $$
    """)

    # A write that puts the same version again counts nothing.
    execute("""
    CREATE TRIGGER versions_in_force_count_writes
    BEFORE UPDATE ON versions_in_force
    FOR EACH ROW
    WHEN (OLD.manifest_version_id IS DISTINCT FROM NEW.manifest_version_id)
    EXECUTE FUNCTION versions_in_force_count_writes()
    """)
  end

  def down do
    execute("DROP TRIGGER versions_in_force_count_writes ON versions_in_force")
    execute("DROP FUNCTION versions_in_force_count_writes()")
    execute("DELETE FROM subscription_grants WHERE revoked")

    alter table(:subscription_grants) do
      remove :revoked
      remove :writes
    end

    alter table(:versions_in_force) do
      remove :writes
    end
  end
end
