defmodule Ehos.Repo.Migrations.TraceChangesOfRights do
  use Ecto.Migration

  # D-266 (#2442): from here on, a change of one of these tables leaves a row in state_changes.
  #
  # Each table in a transaction of its own, which holds that table's lock alone and waits for it 5
  # seconds at most, since writes wait behind it. A table that does not get its lock fails the
  # migration, which runs again as the pod starts again: replacing a trigger already made is no
  # change. Each trigger says which columns do not count, which of those count once emptied, and
  # whose values are kept (see trace_change_of_rights).
  @disable_ddl_transaction true

  @every "INSERT OR UPDATE OR DELETE"

  @deployment "application_id environment_id manifest_version_id image_digest deployed_by_id deployed_through_id build_id"

  @tables [
    {"role_bindings", @every, "", "",
     "principal_id role granted_by_id application_id environment_id granted_under granted_through_id from_template_id expires_at"},
    {"versions_in_force", @every, "", "",
     "application_id environment_id manifest_version_id activated_by_id"},
    {"manifest_versions", @every, "", "",
     "application_id digest authority_digest submitted_by_id"},
    # What the governance plane sets as it writes a deployment and watches it, with no decision.
    {"deployments", "INSERT OR UPDATE", "state failure client_key updated_at", "", @deployment},
    {"environments", "UPDATE", "template_role_bindings_at quota limits seed_profile updated_at",
     "",
     "name type application_id template_id template_entries created_by_id removed_at expires_at"},
    # A new row of these holds no right, and one that others name is what they say it is. What names
    # one keeps it from being deleted, except a workload, which EHOS never deletes: put back under
    # another application, it would hand that application its principal.
    {"principals", "UPDATE", "", "", "kind"},
    {"workloads", "UPDATE OR DELETE", "", "", "application_id environment_id"},
    {"applications", "UPDATE", "", "", "name kind"},
    {"environment_templates", "UPDATE", "", "", "name default removed_at"},
    {"agents", @every, "", "", "owner_id"},
    {"deployment_identities", @every, "", "",
     "application_id repository_owner_id repository_id refs environments ref_protected workflow created_by_id removed_at removed_by_id"},
    {"github_accounts", @every, "", "", "person_id github_id proof removed_at"},
    {"people_agreements", @every, "", "",
     "application_id environment_id agreed_by_id from_template_id withdrawn_at list checks_capabilities"},
    {"service_agreements", @every, "", "",
     "service_id application_id environment_id agreed_by_id withdrawn_at application_agreed_by_id application_hosts from_template_id"},
    {"mail_agreements", @every, "", "",
     "application_id environment_id level reply_domains agreed_by_id"},
    {"sign_in_agreements", @every, "", "",
     "client_application_id application_id environment_id agreed_by_id"},
    {"assistant_clients", @every, "", "", "url on_computer listed_by_id"},
    {"environment_template_role_entries", @every, "", "",
     "template_id application_id person_id role set_by_id"},
    {"environment_template_people_agreements", @every, "", "",
     "template_id application_id agreed_by_id list checks_capabilities"},
    {"environment_template_service_entries", @every, "", "",
     "template_id application_id service_id source_id set_by_id application_agreed_by_id application_hosts"},
    {"people", @every, "name confirmed_at terminals_signed_out_at updated_at", "",
     "disabled_at new_password_required_at"},
    {"person_email_changes", "INSERT OR UPDATE", "", "", "person_id"},
    {"second_factors", @every,
     "name totp_last_step passkey_sign_count passkey_aaguid passkey_transports updated_at", "",
     "person_id kind"},
    {"second_factor_recovery_codes", "INSERT OR UPDATE", "used_at", "used_at", "person_id"},
    {"second_factor_requirement", @every, "", "", "starts_on set_by_id"}
  ]

  # A deployment that ended is never in force again by EHOS's own hand: an older one is deployed anew.
  @brought_back """
  CREATE OR REPLACE TRIGGER trace_deployment_brought_back
  AFTER UPDATE ON public.deployments
  FOR EACH ROW
  WHEN (OLD.state IN ('failed', 'superseded', 'withdrawn')
    AND NEW.state IN ('pending', 'activating', 'active'))
  EXECUTE FUNCTION public.trace_change_of_rights('failure client_key updated_at', '', 'state #{@deployment}')
  """

  # EHOS makes a workload with no decision, as it first signs in, so a new one is not traced. One
  # that takes the id of a person, an agent or a pipeline, and so their roles, is refused.
  @workload_function """
  CREATE OR REPLACE FUNCTION public.workload_is_a_principal_of_its_own() RETURNS trigger
  LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
  BEGIN
    IF EXISTS (SELECT FROM public.principals WHERE id = NEW.id AND kind <> 'workload') THEN
      RAISE EXCEPTION 'a workload is no other kind of principal (D-266)'
        USING ERRCODE = 'check_violation';
    END IF;

    RETURN NEW;
  END
  $$
  """

  @workload_trigger """
  CREATE OR REPLACE TRIGGER workload_is_a_principal_of_its_own
  BEFORE INSERT ON public.workloads
  FOR EACH ROW EXECUTE FUNCTION public.workload_is_a_principal_of_its_own()
  """

  def up do
    for {table, operations, untraced, emptied, kept} <- @tables do
      locked("""
      CREATE OR REPLACE TRIGGER trace_change_of_rights
      AFTER #{operations} ON public.#{table}
      FOR EACH ROW EXECUTE FUNCTION public.trace_change_of_rights('#{untraced}', '#{emptied}', '#{kept}')
      """)
    end

    locked(@brought_back)
    locked(@workload_function)
    locked(@workload_trigger)
  end

  def down do
    locked("DROP TRIGGER IF EXISTS workload_is_a_principal_of_its_own ON public.workloads")
    locked("DROP FUNCTION IF EXISTS public.workload_is_a_principal_of_its_own()")
    locked("DROP TRIGGER IF EXISTS trace_deployment_brought_back ON public.deployments")

    for {table, _operations, _untraced, _emptied, _kept} <- @tables,
        do: locked("DROP TRIGGER IF EXISTS trace_change_of_rights ON public.#{table}")
  end

  defp locked(statement) do
    {:ok, _result} =
      repo().transaction(fn ->
        repo().query!("SET LOCAL lock_timeout = '5s'")
        repo().query!(statement)
      end)
  end
end
