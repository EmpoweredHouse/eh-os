defmodule Ehos.Repo.Migrations.CreateEiRecipients do
  use Ecto.Migration

  # D-EI: a recipient of the `ei` role is a principal of its own, whose id its row shares (D-37),
  # with at most two keys live at once. Removing a recipient or a key marks it, and the principal
  # stays for the record. The installation's pseudonym key is known to the governance plane by its
  # fingerprint only, pinned at its first use and never changed in place.
  #
  # D-266: a recipient and its key let a system outside the installation read what every production
  # application exports, so a change of either leaves a row in state_changes, which names the public
  # key and never keeps it. The trace knows a row by its `id`, so a key has one beside its `kid`.
  #
  # `principals` is the one table in use that this locks. `audit_events` is changed by
  # 20261229192925, alone: a decision writes its audit row and then reads the principal the row
  # names, so holding the two tables' locks at once could deadlock with one.
  def up do
    execute("SET LOCAL lock_timeout = '5s'")
    drop constraint(:principals, :kind_is_known)

    create constraint(:principals, :kind_is_known,
             check: "kind IN ('person', 'agent', 'workload', 'deployment_identity', 'recipient')"
           )

    create table(:ei_recipients, primary_key: false) do
      add :id, references(:principals, type: :binary_id, on_delete: :restrict), primary_key: true
      add :name, :string, null: false
      add :pseudonym_generation, :integer, null: false, default: 1

      add :created_by_id, references(:principals, type: :binary_id, on_delete: :restrict),
        null: false

      add :removed_at, :utc_datetime
      add :removed_by_id, references(:principals, type: :binary_id, on_delete: :restrict)

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create constraint(:ei_recipients, :generation_is_positive, check: "pseudonym_generation > 0")

    create constraint(:ei_recipients, :removed_together,
             check: "(removed_at IS NULL) = (removed_by_id IS NULL)"
           )

    # One live recipient of a name; a removed one frees it.
    create unique_index(:ei_recipients, [:name],
             where: "removed_at IS NULL",
             name: :ei_recipients_live_name_index
           )

    create table(:ei_recipient_keys, primary_key: false) do
      add :id, :binary_id, primary_key: true
      # The RFC 7638 thumbprint of the public key, which the assertion's header names.
      add :kid, :string, null: false

      add :recipient_id, references(:ei_recipients, type: :binary_id, on_delete: :restrict),
        null: false

      add :public_jwk, :map, null: false
      add :not_after, :utc_datetime, null: false

      add :added_by_id, references(:principals, type: :binary_id, on_delete: :restrict),
        null: false

      add :removed_at, :utc_datetime
      add :removed_by_id, references(:principals, type: :binary_id, on_delete: :restrict)

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create constraint(:ei_recipient_keys, :removed_together,
             check: "(removed_at IS NULL) = (removed_by_id IS NULL)"
           )

    create unique_index(:ei_recipient_keys, [:kid])
    create index(:ei_recipient_keys, [:recipient_id], where: "removed_at IS NULL")

    for {table, kept} <- [
          {"ei_recipients", "name pseudonym_generation created_by_id removed_at removed_by_id"},
          {"ei_recipient_keys", "kid recipient_id not_after added_by_id removed_at removed_by_id"}
        ] do
      execute("""
      CREATE TRIGGER trace_change_of_rights
      AFTER INSERT OR UPDATE OR DELETE ON public.#{table}
      FOR EACH ROW EXECUTE FUNCTION public.trace_change_of_rights('', '', '#{kept}')
      """)
    end

    create table(:ei_pseudonym_fingerprints) do
      add :fingerprint, :string, null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create constraint(:ei_pseudonym_fingerprints, :fingerprint_is_hex,
             check: "fingerprint ~ '^[0-9a-f]{64}$'"
           )

    execute("""
    CREATE FUNCTION ei_pseudonym_fingerprints_are_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      RAISE EXCEPTION 'ei_pseudonym_fingerprints is append-only (D-EI)' USING ERRCODE = 'restrict_violation';
    END
    $$
    """)

    execute("""
    CREATE TRIGGER ei_pseudonym_fingerprints_are_append_only
    BEFORE UPDATE OR DELETE ON ei_pseudonym_fingerprints
    FOR EACH ROW EXECUTE FUNCTION ei_pseudonym_fingerprints_are_append_only()
    """)

    execute("""
    CREATE TRIGGER ei_pseudonym_fingerprints_are_not_truncated
    BEFORE TRUNCATE ON ei_pseudonym_fingerprints
    FOR EACH STATEMENT EXECUTE FUNCTION ei_pseudonym_fingerprints_are_append_only()
    """)
  end

  # The audit record is never cut: once it names a recipient or a read through `ei`, the rollback
  # stops and says so, as D-110's does for a deployment identity. 20261229192939, the first that a
  # rollback reaches, stops it before anything is lost.
  def down do
    execute("SET LOCAL lock_timeout = '5s'")

    execute """
    DO $$
    BEGIN
      IF EXISTS (
        SELECT 1 FROM audit_events e
        LEFT JOIN principals p ON p.id IN (e.actor_id, e.subject_id)
        WHERE p.kind = 'recipient' OR e.via = 'ei'
      ) THEN
        RAISE EXCEPTION 'the audit record names a recipient of ei, so D-EI cannot be rolled back';
      END IF;
    END
    $$
    """

    drop table(:ei_pseudonym_fingerprints)
    execute("DROP FUNCTION ei_pseudonym_fingerprints_are_append_only()")
    drop table(:ei_recipient_keys)
    drop table(:ei_recipients)
    execute "DELETE FROM principals WHERE kind = 'recipient'"

    drop constraint(:principals, :kind_is_known)

    create constraint(:principals, :kind_is_known,
             check: "kind IN ('person', 'agent', 'workload', 'deployment_identity')"
           )
  end
end
