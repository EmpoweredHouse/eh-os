defmodule Ehos.Repo.Migrations.RefuseTruncateOfRights do
  use Ecto.Migration

  # D-266: each table that holds rights refuses TRUNCATE, as audit_events does: the runtime role
  # does not hold the right, and a trigger refuses it to the owner.
  #
  # Each table in a transaction of its own, which holds that table's lock alone and waits for it 5
  # seconds at most, as the migration that made the triggers does. One that does not get its lock
  # fails the migration, which runs again as the pod starts again.
  @disable_ddl_transaction true

  @role "ehos_app"

  @tables ~w(
    role_bindings versions_in_force manifest_versions deployments environments principals
    workloads applications environment_templates agents deployment_identities github_accounts
    people_agreements service_agreements mail_agreements sign_in_agreements assistant_clients
    environment_template_role_entries environment_template_people_agreements
    environment_template_service_entries people person_email_changes second_factors
    second_factor_recovery_codes second_factor_requirement second_factor_cover
    second_factor_renewals
  )

  @function """
  CREATE OR REPLACE FUNCTION public.rights_are_not_truncated() RETURNS trigger
  LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
  BEGIN
    RAISE EXCEPTION '% holds rights and is not truncated (D-266)', TG_TABLE_NAME
      USING ERRCODE = 'restrict_violation';
  END
  $$
  """

  def up do
    locked([@function])

    for table <- @tables do
      locked([
        "REVOKE TRUNCATE ON public.#{table} FROM #{@role}",
        """
        CREATE OR REPLACE TRIGGER rights_are_not_truncated
        BEFORE TRUNCATE ON public.#{table}
        FOR EACH STATEMENT EXECUTE FUNCTION public.rights_are_not_truncated()
        """
      ])
    end
  end

  # The license tables too: the next migration gives them the same trigger, and one that stopped
  # half way leaves it on some of them, with no migration recorded to take it away.
  def down do
    for table <- @tables ++ ~w(licenses license_revocations licensing_feature_ends) do
      locked([
        "DROP TRIGGER IF EXISTS rights_are_not_truncated ON public.#{table}",
        "GRANT TRUNCATE ON public.#{table} TO #{@role}"
      ])
    end

    locked(["DROP FUNCTION IF EXISTS public.rights_are_not_truncated()"])
  end

  defp locked(statements) do
    {:ok, _result} =
      repo().transaction(fn ->
        repo().query!("SET LOCAL lock_timeout = '5s'")
        Enum.each(statements, &repo().query!/1)
      end)
  end
end
