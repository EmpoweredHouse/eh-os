defmodule Ehos.Repo.Migrations.GrantTheRuntimeRole do
  use Ecto.Migration

  # D-39: the governance plane's server connects as this role, and the migrations as the owner.
  # The name is the chart's (`ehos.runtimeRole`); an installer with an external database creates it.
  @role "ehos_app"

  def up do
    # CloudNativePG creates the role as a managed role; it may not have yet when the first
    # migration runs, and the owner cannot create roles there, so the migration fails and the
    # init container is retried. In development and tests the user is PostgreSQL's superuser,
    # and the role is created, unable to log in, so the grants exist and a test can take it.
    execute("""
    DO $$
    BEGIN
      IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '#{@role}') THEN
        IF (SELECT rolsuper OR rolcreaterole FROM pg_roles WHERE rolname = current_user) THEN
          CREATE ROLE #{@role} NOLOGIN;
        ELSE
          RAISE EXCEPTION 'the role #{@role} does not exist yet: create it, or wait for CloudNativePG to (D-39)';
        END IF;
      END IF;
    END
    $$
    """)

    # What it may do on every table there is now, and on every table a later migration creates.
    execute("GRANT USAGE ON SCHEMA public TO #{@role}")
    execute("GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO #{@role}")
    execute("GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO #{@role}")

    execute(
      "ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO #{@role}"
    )

    execute(
      "ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO #{@role}"
    )

    # Which migrations ran is the owner's to write.
    execute("REVOKE INSERT, UPDATE, DELETE ON schema_migrations FROM #{@role}")
  end

  def down do
    execute(
      "ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE USAGE, SELECT ON SEQUENCES FROM #{@role}"
    )

    execute(
      "ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE SELECT, INSERT, UPDATE, DELETE ON TABLES FROM #{@role}"
    )

    execute("REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM #{@role}")
    execute("REVOKE ALL ON ALL TABLES IN SCHEMA public FROM #{@role}")
    execute("REVOKE USAGE ON SCHEMA public FROM #{@role}")
    # The role itself is left: it is the cluster's, and CloudNativePG may manage it.
  end
end
