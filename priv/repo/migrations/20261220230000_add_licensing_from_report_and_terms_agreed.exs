defmodule Ehos.Repo.Migrations.AddLicensingFromReportAndTermsAgreed do
  use Ecto.Migration

  # D-254: an EE license that a key marked online signed holds only if it came in the answer to a
  # report from the license server its `iss` names, so each stored license keeps where it came
  # from, and a node that loads it again checks it too. A license stored before came from a file,
  # a registration or an answer: none of them is known, so each counts as from no report. That
  # refuses only an EE license, or one with `report` `none`, of a key now marked online: until the
  # five new keys come, D-236's two standby keys, which signed no license.
  #
  # And the state of an Enterprise request keeps `terms_agreed`. A state kept before reads it as
  # the protocol does for an answer without it: agreed when the state has `license_by`.
  def change do
    alter table(:licenses) do
      add :from_report, :boolean, null: false, default: false
    end

    alter table(:licensing_enterprise_request) do
      add :terms_agreed, :boolean
    end

    execute(
      "UPDATE licensing_enterprise_request SET terms_agreed = (license_by IS NOT NULL) WHERE state IS NOT NULL",
      ""
    )
  end
end
