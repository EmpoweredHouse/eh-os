defmodule Ehos.TemplateRoleBindingsTest do
  # D-161, rules 3, 4 and 7: when a version is first in force in an ephemeral environment made from
  # a template, the template's role entries for the environment's application become role bindings
  # there, as the template stands then; an entry whose role is not declared, whose setter lost the
  # authority, or whose person is disabled or has not joined is skipped, and the skip recorded.
  use Ehos.DataCase, async: true, group: :ledger_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Deployments
  alias Ehos.Deployments.ClusterMock
  alias Ehos.EnvironmentLifecycle
  alias Ehos.Environments
  alias Ehos.Environments.{Environment, Templates}
  alias Ehos.Resources
  alias Ehos.RoleBindings
  alias Ehos.TemplateEntries

  @moduletag evidence: "D-161"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    {:ok, version, _outcome} = Applications.submit_manifest(admin, File.read!(@v2))

    {:ok, template} =
      Templates.create(admin, %{"name" => "previews-#{System.unique_integer([:positive])}"})

    {:ok, _} = Resources.bind_template(admin, template, resource_fixture(serves: :non_production))

    binder = person_fixture()
    bind_role(binder, "ehos.application_administrator", {:application, version.application_id})

    Environments.ClusterMock
    |> stub(:environment_status, fn _name -> {:error, :not_found} end)
    |> stub(:apply_environment, fn _environment -> :ok end)

    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)

    %{
      admin: admin,
      application_id: version.application_id,
      template: template,
      binder: Scope.for_person(binder)
    }
  end

  defp ephemeral(c, attrs \\ %{}) do
    {:ok, environment} =
      EnvironmentLifecycle.create_ephemeral(
        c.admin,
        Map.merge(
          %{
            "name" => "try-#{System.unique_integer([:positive])}",
            "application" => "ledger",
            "template" => c.template.name
          },
          attrs
        )
      )

    environment
  end

  defp entry(c, person, role, setter \\ nil) do
    {:ok, _entry} =
      TemplateEntries.set_role_entry(
        setter || c.binder,
        "ledger",
        c.template.name,
        person.id,
        role
      )

    :ok
  end

  defp deploy(c, environment),
    do: {:ok, _deployment} = Deployments.deploy(c.admin, environment, @image, File.read!(@v2))

  defp bindings(environment) do
    Repo.all(
      from b in RoleBinding,
        where: b.environment_id == ^environment.id,
        order_by: [b.role, b.principal_id]
    )
  end

  defp given(environment) do
    Repo.all(
      from e in Event,
        where:
          e.action == "role_binding.bind_from_template" and e.environment_id == ^environment.id
    )
  end

  describe "the first version in force in an ephemeral environment" do
    test "binds the template's role entries for its application, with the template as origin",
         c do
      clerk = person_fixture()
      auditor = person_fixture()
      :ok = entry(c, clerk, "ledger.clerk")
      :ok = entry(c, auditor, "ledger.auditor")

      # Another application's entry on the same template.
      other = "tryout#{System.unique_integer([:positive])}"
      _version = submit_manifest!(c.admin.person, rename_manifest(manifest_fixture(), other))

      {:ok, _} =
        TemplateEntries.set_role_entry(
          c.admin,
          other,
          c.template.name,
          clerk.id,
          "#{other}.accountant"
        )

      environment = ephemeral(c)
      assert bindings(environment) == []

      deploy(c, environment)

      assert for(
               b <- bindings(environment),
               do: {b.principal_id, b.role, b.application_id, b.granted_by_id, b.from_template_id}
             ) ==
               Enum.sort_by(
                 [
                   {auditor.id, "ledger.auditor", c.application_id, c.binder.person.id,
                    c.template.id},
                   {clerk.id, "ledger.clerk", c.application_id, c.binder.person.id, c.template.id}
                 ],
                 &{elem(&1, 1), elem(&1, 0)}
               )

      assert [event] = given(environment)
      assert {event.outcome, event.actor_id} == {:allowed, c.admin.person.id}

      assert event.details["template"] == c.template.name
      assert event.details["skipped"] == []

      assert Enum.sort_by(event.details["bound"], & &1["role"]) == [
               %{
                 "person" => auditor.id,
                 "role" => "ledger.auditor",
                 "set_by" => c.binder.person.id
               },
               %{"person" => clerk.id, "role" => "ledger.clerk", "set_by" => c.binder.person.id}
             ]

      assert %Environment{template_role_bindings_at: %DateTime{}} =
               Repo.get!(Environment, environment.id)
    end

    test "skips and records an undeclared role, a setter without the authority, a disabled person and one who has not joined",
         c do
      bound = person_fixture()
      :ok = entry(c, bound, "ledger.clerk")

      undeclared = person_fixture()
      :ok = entry(c, undeclared, "ledger.ghost")

      # A setter who managed the application's role bindings when they set the entry, no longer.
      former = person_fixture()
      bind_role(former, "ehos.application_administrator", {:application, c.application_id})
      lost = person_fixture()
      :ok = entry(c, lost, "ledger.clerk", Scope.for_person(former))

      formers =
        Repo.get_by!(RoleBinding,
          principal_id: former.id,
          role: "ehos.application_administrator"
        )

      {:ok, _} = RoleBindings.unbind(c.admin, formers.id)

      disabled = person_fixture()
      :ok = entry(c, disabled, "ledger.auditor")
      {:ok, _} = Accounts.disable_person(c.admin, disabled)

      invited = unconfirmed_person_fixture()
      :ok = entry(c, invited, "ledger.auditor")

      environment = ephemeral(c)
      deploy(c, environment)

      assert for(b <- bindings(environment), do: {b.principal_id, b.role}) ==
               [{bound.id, "ledger.clerk"}]

      assert [event] = given(environment)

      assert Enum.sort_by(event.details["skipped"], &{&1["role"], &1["reason"]}) == [
               %{
                 "person" => disabled.id,
                 "role" => "ledger.auditor",
                 "set_by" => c.binder.person.id,
                 "reason" => "disabled"
               },
               %{
                 "person" => invited.id,
                 "role" => "ledger.auditor",
                 "set_by" => c.binder.person.id,
                 "reason" => "not_joined"
               },
               %{
                 "person" => lost.id,
                 "role" => "ledger.clerk",
                 "set_by" => former.id,
                 "reason" => "setter_lost_authority"
               },
               %{
                 "person" => undeclared.id,
                 "role" => "ledger.ghost",
                 "set_by" => c.binder.person.id,
                 "reason" => "not_in_force"
               }
             ]
    end

    test "happens once: a later deployment and a later change to the template move nothing", c do
      first = person_fixture()
      :ok = entry(c, first, "ledger.clerk")
      environment = ephemeral(c)
      deploy(c, environment)
      [binding] = bindings(environment)

      later = person_fixture()
      :ok = entry(c, later, "ledger.clerk")
      [listed | _] = elem(TemplateEntries.role_entries(c.binder, "ledger", c.template.name), 1)

      {:ok, _} =
        TemplateEntries.remove_role_entry(c.binder, "ledger", c.template.name, listed.entry.id)

      deploy(c, environment)

      assert bindings(environment) == [binding]
      assert [_one] = given(environment)
    end

    test "keeps a role binding the person holds there already, and records the entry skipped",
         c do
      bound = person_fixture()
      :ok = entry(c, bound, "ledger.clerk")
      environment = ephemeral(c)
      {:ok, version, _outcome} = Applications.submit_manifest(c.admin, File.read!(@v2))
      {:ok, _} = put_in_force(c.admin, version, environment)

      {:ok, by_hand} =
        RoleBindings.bind(
          c.admin,
          bound.id,
          "ledger.clerk",
          {:application, c.application_id, environment.id}
        )

      assert TemplateEntries.give_role_bindings(c.admin, environment.id) == {:ok, []}
      assert bindings(environment) == [by_hand]

      assert [event] = given(environment)

      assert {event.details["bound"], event.details["skipped"]} ==
               {[],
                [
                  %{
                    "person" => bound.id,
                    "role" => "ledger.clerk",
                    "set_by" => c.binder.person.id,
                    "reason" => "already_bound"
                  }
                ]}
    end
  end

  describe "no role binding from the template" do
    test "in an environment made without the template's entries", c do
      :ok = entry(c, person_fixture(), "ledger.clerk")
      environment = ephemeral(c, %{"template_entries" => false})

      deploy(c, environment)

      assert bindings(environment) == []
      assert given(environment) == []

      assert %Environment{template_role_bindings_at: nil} =
               Repo.get!(Environment, environment.id)
    end

    test "before a version is in force, and nothing is marked", c do
      :ok = entry(c, person_fixture(), "ledger.clerk")
      environment = ephemeral(c)

      assert TemplateEntries.give_role_bindings(c.admin, environment.id) == {:ok, []}

      assert bindings(environment) == []

      assert %Environment{template_role_bindings_at: nil} =
               Repo.get!(Environment, environment.id)
    end

    test "in a production environment, which has no template", c do
      :ok = entry(c, person_fixture(), "ledger.clerk")
      production = environment_fixture(%{type: "production"})
      {:ok, version, _outcome} = Applications.submit_manifest(c.admin, File.read!(@v2))
      {:ok, _} = put_in_force(c.admin, version, production)

      assert TemplateEntries.give_role_bindings(c.admin, production.id) == {:ok, []}
      assert bindings(production) == []
    end

    test "when the template held no entry at the first version, nor from an entry set after it",
         c do
      environment = ephemeral(c)
      deploy(c, environment)

      assert bindings(environment) == []
      assert given(environment) == []

      assert %Environment{template_role_bindings_at: %DateTime{}} =
               Repo.get!(Environment, environment.id)

      :ok = entry(c, person_fixture(), "ledger.clerk")
      deploy(c, environment)

      assert bindings(environment) == []
      assert given(environment) == []
    end
  end
end
