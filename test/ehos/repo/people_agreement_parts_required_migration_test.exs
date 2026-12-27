defmodule Ehos.Repo.PeopleAgreementPartsRequiredMigrationTest do
  # D-259's second migration, after which each people agreement names both of its parts, rolled
  # back inside the test's transaction. It changes the record of migrations and a compiler option,
  # so no other test may run beside it.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Environments.{TemplatePeopleAgreement, Templates}
  alias Ehos.People.Agreement

  @moduletag evidence: "D-259"

  @version 20_261_224_110_805
  @migration "priv/repo/migrations/20261224110805_require_parts_of_people_agreements.exs"

  setup do
    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, previous) end)

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    name = "parts#{System.unique_integer([:positive])}"
    version = submit_manifest!(administrator, rename_manifest(manifest_fixture(), name))

    {:ok, template} =
      Templates.create(Scope.for_person(administrator), %{
        "name" => "previews-#{System.unique_integer([:positive])}"
      })

    %{
      person: administrator,
      application_id: version.application_id,
      environment: environment_fixture(),
      template: template
    }
  end

  test "an agreement made without the parts is for the whole company with no check, and one made after names both",
       c do
    assert roll_back() == :ok
    insert_without_parts(c)
    assert roll_forward() == :ok

    assert %{list: :company, checks_capabilities: false} = Repo.one!(Agreement)
    assert %{list: :company, checks_capabilities: false} = Repo.one!(TemplatePeopleAgreement)

    Repo.delete_all(Agreement)
    Repo.delete_all(TemplatePeopleAgreement)
    assert_raise Postgrex.Error, ~r/not_null_violation/, fn -> insert_without_parts(c) end
  end

  # An EHOS from before the parts would read it as the whole company.
  test "is not rolled back while an agreement that stands is only for the application's people",
       c do
    agreement = agreement(c, :application)

    assert_raise Postgrex.Error,
                 ~r/only the people with a role in the application/,
                 &roll_back/0

    Repo.update!(Ecto.Changeset.change(agreement, withdrawn_at: DateTime.utc_now()))
    assert roll_back() == :ok
  end

  test "is not rolled back while an environment template's agreement is only for them", c do
    Repo.insert!(%TemplatePeopleAgreement{
      template_id: c.template.id,
      application_id: c.application_id,
      agreed_by_id: c.person.id,
      list: :application,
      checks_capabilities: false
    })

    assert_raise Postgrex.Error, ~r/only the people with a role in the application/, &roll_back/0
  end

  test "is rolled back while every agreement is for the whole company", c do
    agreement(c, :company)
    assert roll_back() == :ok
  end

  defp agreement(c, list),
    do:
      Repo.insert!(%Agreement{
        application_id: c.application_id,
        environment_id: c.environment.id,
        agreed_by_id: c.person.id,
        list: list,
        checks_capabilities: false
      })

  # As the release before this migration writes them.
  defp insert_without_parts(c) do
    [application, environment, template, person] =
      Enum.map(
        [c.application_id, c.environment.id, c.template.id, c.person.id],
        &Ecto.UUID.dump!/1
      )

    Repo.query!(
      """
      INSERT INTO people_agreements (id, application_id, environment_id, agreed_by_id, inserted_at)
      VALUES (gen_random_uuid(), $1, $2, $3, now())
      """,
      [application, environment, person]
    )

    Repo.query!(
      """
      INSERT INTO environment_template_people_agreements
        (id, template_id, application_id, agreed_by_id, inserted_at)
      VALUES (gen_random_uuid(), $1, $2, $3, now())
      """,
      [template, application, person]
    )
  end

  defp roll_back,
    do: Ecto.Migrator.down(Repo, @version, migration(), log: false, migration_lock: false)

  defp roll_forward,
    do: Ecto.Migrator.up(Repo, @version, migration(), log: false, migration_lock: false)

  defp migration do
    [{migration, _bytecode}] = Code.require_file(@migration) || Code.compile_file(@migration)
    migration
  end
end
