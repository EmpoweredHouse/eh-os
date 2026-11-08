defmodule Ehos.TemplatePeopleAgreementLockTest do
  # D-161, rule 6: a withdrawal of a people agreement, racing the giving of the template's agreement
  # to the same environment, is either seen by it or waits for it, never neither. Both take the
  # environment's row: the giving to update, a withdrawal to share. Two transactions have to see
  # each other: see Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  import Ehos.Unboxed,
    only: [
      await_waiting_on_lock: 3,
      committed_person: 2,
      remove_application: 1,
      remove_on_exit: 1,
      remove_template: 1
    ]

  alias Ehos.Accounts.Scope
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.{Environment, Templates}
  alias Ehos.People.{Agreement, Agreements}
  alias Ehos.TemplateEntries

  @moduletag evidence: "D-161"

  @digest "sha256:" <> String.duplicate("a", 64)

  setup {Ehos.Unboxed, :global_bindings_lock}

  setup do
    # Unique beyond this run: other worktrees' tests can share the database, and the cleanup
    # deletes by these names.
    suffix = binary_part(Ecto.UUID.generate(), 0, 8)
    name = "reads#{suffix}"
    template_name = "reads-#{suffix}"

    people =
      remove_on_exit(fn _people ->
        remove_application(name)
        remove_template(template_name)
      end)

    Ehos.Unboxed.run(fn ->
      administrator = committed_person(people, person_fixture())
      bind_role(administrator, "ehos.administrator")
      admin = Scope.for_person(administrator)

      asking =
        "test/support/fixtures/manifests/ledger.v2.json"
        |> File.read!()
        |> Jason.decode!()
        |> rename_manifest_v2(name)
        |> Map.merge(%{"schema" => "ehos.manifest/v3", "ehos_yaml" => "ehos.yaml/v3"})
        |> put_in(["needs", "people"], "read")

      version = submit_manifest!(administrator, asking)
      {:ok, template} = Templates.create(admin, %{"name" => template_name})

      setter = committed_person(people, person_fixture())
      bind_role(setter, "ehos.administrator")

      {:ok, _standing} =
        TemplateEntries.agree_people(Scope.for_person(setter), name, template_name)

      environment =
        Repo.insert!(%Environment{
          name: "reads-#{suffix}",
          type: :ephemeral,
          application_id: version.application_id,
          template_id: template.id,
          created_by_id: administrator.id,
          expires_at: DateTime.add(DateTime.utc_now(:second), 1, :day)
        })

      {:ok, _} = put_in_force(admin, version, environment)

      # A person's deployment in force there that asks: what a people manager agrees to.
      deployment =
        Repo.insert!(%Deployment{
          application_id: version.application_id,
          environment_id: environment.id,
          manifest_version_id: version.id,
          image: "ghcr.io/empoweredhouse/#{name}@" <> @digest,
          image_digest: @digest,
          manifest_digest: version.digest,
          authority_digest: @digest,
          names: [],
          object: "#{name}-#{environment.name}",
          state: :active,
          spec: %{"people" => "read"},
          deployed_by_id: administrator.id
        })

      %{
        admin: admin,
        setter: setter,
        template: template,
        environment: environment,
        deployment: deployment
      }
    end)
  end

  defp agreements(c) do
    Ehos.Unboxed.run(fn ->
      Repo.all(
        from g in Agreement,
          where: g.environment_id == ^c.environment.id,
          select: {g.agreed_by_id, g.from_template_id, not is_nil(g.withdrawn_at)}
      )
    end)
  end

  test "an agreement withdrawn before the giving commits is seen, and the template's is not given",
       c do
    application_id = c.environment.application_id

    holder =
      Ehos.Unboxed.hold(fn ->
        {:ok, _} = Agreements.agree(c.admin, application_id, c.environment.id)
        {:ok, _} = Agreements.withdraw(c.admin, application_id, c.environment.id)
      end)

    {giving, backend} =
      Ehos.Unboxed.async(fn -> TemplateEntries.give_people_agreement(c.admin, c.deployment) end)

    await_waiting_on_lock(giving, backend, "transactionid")
    Ehos.Unboxed.commit(holder)

    assert Task.await(giving) == {:ok, nil}
    assert agreements(c) == [{c.admin.person.id, nil, true}]
  end

  test "a withdrawal waits for the template's agreement being given, and withdraws it", c do
    application_id = c.environment.application_id

    holder =
      Ehos.Unboxed.hold(fn ->
        {:ok, %Agreement{}} = TemplateEntries.give_people_agreement(c.admin, c.deployment)
      end)

    {withdrawal, backend} =
      Ehos.Unboxed.async(fn -> Agreements.withdraw(c.admin, application_id, c.environment.id) end)

    await_waiting_on_lock(withdrawal, backend, "transactionid")
    Ehos.Unboxed.commit(holder)

    assert {:ok, %Agreement{withdrawn_at: %DateTime{}}} = Task.await(withdrawal)
    assert agreements(c) == [{c.setter.id, c.template.id, true}]
  end
end
