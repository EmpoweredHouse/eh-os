defmodule Ehos.Repo.Migrations.TraceChangesOfRights do
  use Ecto.Migration

  # D-262 (#2442): from here on, a change of one of these tables leaves a row in state_changes.
  #
  # Each table in a transaction of its own, which holds that table's lock alone and waits for it 5
  # seconds at most, since writes wait behind it. A table that does not get its lock fails the
  # migration, which runs again as the pod starts again: replacing a trigger already made is no
  # change. Each trigger says which columns count, which count only when emptied, and
  # whose values are kept (see trace_change_of_rights).
  @disable_ddl_transaction true

  @every "INSERT OR UPDATE OR DELETE"

  @tables [
    {"role_bindings", @every, "*", "",
     "principal_id role granted_by_id application_id environment_id granted_under granted_through_id from_template_id expires_at"},
    {"versions_in_force", @every, "*", "",
     "application_id environment_id manifest_version_id activated_by_id"},
    {"manifest_versions", @every, "*", "",
     "application_id digest authority_digest submitted_by_id"},
    {"deployments", "INSERT OR UPDATE", "spec image image_digest", "",
     "application_id environment_id manifest_version_id image_digest deployed_by_id deployed_through_id build_id"},
    {"environments", "UPDATE", "type application_id", "", "type application_id template_id"},
    {"agents", @every, "*", "", "owner_id"},
    {"deployment_identities", @every, "*", "",
     "application_id repository_owner_id repository_id refs environments ref_protected workflow created_by_id removed_at removed_by_id"},
    {"github_accounts", @every, "*", "", "person_id github_id proof removed_at"},
    {"people_agreements", @every, "*", "",
     "application_id environment_id agreed_by_id from_template_id withdrawn_at list checks_capabilities"},
    {"service_agreements", @every, "*", "",
     "service_id application_id environment_id agreed_by_id withdrawn_at application_agreed_by_id application_hosts from_template_id"},
    {"mail_agreements", @every, "*", "",
     "application_id environment_id level reply_domains agreed_by_id"},
    {"sign_in_agreements", @every, "*", "",
     "client_application_id application_id environment_id agreed_by_id"},
    {"assistant_clients", @every, "*", "", "url on_computer listed_by_id"},
    {"environment_template_role_entries", @every, "*", "",
     "template_id application_id person_id role set_by_id"},
    {"environment_template_people_agreements", @every, "*", "",
     "template_id application_id agreed_by_id list checks_capabilities"},
    {"environment_template_service_entries", @every, "*", "",
     "template_id application_id service_id source_id set_by_id application_agreed_by_id application_hosts"},
    {"people", "UPDATE OR DELETE", "email hashed_password disabled_at new_password_required_at",
     "", "disabled_at new_password_required_at"},
    {"person_email_changes", "INSERT OR UPDATE", "*", "", "person_id"},
    {"second_factors", @every,
     "person_id kind totp_secret passkey_credential_id passkey_public_key passkey_user_handle",
     "", "person_id kind"},
    {"second_factor_recovery_codes", "INSERT OR UPDATE", "person_id code_hash", "used_at",
     "person_id"},
    {"second_factor_requirement", @every, "*", "", "starts_on set_by_id"}
  ]

  def up do
    for {table, operations, traced, emptied, kept} <- @tables do
      locked("""
      CREATE OR REPLACE TRIGGER trace_change_of_rights
      AFTER #{operations} ON public.#{table}
      FOR EACH ROW EXECUTE FUNCTION public.trace_change_of_rights('#{traced}', '#{emptied}', '#{kept}')
      """)
    end
  end

  def down do
    for {table, _operations, _traced, _emptied, _kept} <- @tables,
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
