defmodule Ehos.TemplateRoleBindingsGrantTest do
  # D-161, rule 5, which amends D-112: a role binding made from an environment template's role
  # entry is no rule to grant by. A grant, or a revocation, through the application that rests on
  # one is refused `beyond_rule`; binding the same role by hand clears its origin, records the
  # template, and the role is a rule again.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Environments.{Environment, Templates}
  alias Ehos.Grants
  alias Ehos.RoleBindings
  alias Ehos.Workloads

  @moduletag evidence: "D-161"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    name = "granting#{System.unique_integer([:positive])}"

    # The accountant may grant the client.
    ruled =
      manifest_fixture()
      |> update_in(["roles"], fn roles ->
        roles ++
          [
            %{
              "name" => "office.client",
              "label" => "Klient",
              "capabilities" => ["office.open_month"]
            }
          ]
      end)
      |> rename_manifest(name)
      |> put_in(["roles", Access.at(0), "may_grant"], ["#{name}.client"])
      |> as_v5()

    version = submit_manifest!(administrator, ruled)
    {:ok, template} = Templates.create(admin, %{"name" => "previews-#{name}"})

    environment =
      Repo.insert!(%Environment{
        name: "try-#{name}",
        type: :ephemeral,
        application_id: version.application_id,
        template_id: template.id,
        created_by_id: administrator.id,
        expires_at: DateTime.add(DateTime.utc_now(:second), 1, :day)
      })

    {:ok, _} = put_in_force(admin, version, environment)

    accountant = person_fixture()

    {:ok, [from_template]} =
      Repo.transact(fn ->
        {:ok,
         RoleBindings.bind_from_template(environment, [
           {accountant.id, "#{name}.accountant", administrator.id}
         ])}
      end)

    %{
      admin: admin,
      name: name,
      template: template,
      environment: environment,
      accountant: accountant,
      from_template: from_template,
      presented:
        Scope.presented(accountant, Workloads.ensure!(version.application_id, environment.id))
    }
  end

  defp grant(c, person),
    do:
      Grants.grant(
        c.presented,
        %{"role" => "#{c.name}.client", "email" => person.email},
        &"https://ehos.test/#{&1}"
      )

  defp by_hand(c),
    do:
      RoleBindings.bind(
        c.admin,
        c.accountant.id,
        "#{c.name}.accountant",
        {:application, c.environment.application_id, c.environment.id}
      )

  defp refused(action, application_id),
    do:
      Repo.all(
        from e in Event,
          where:
            e.action == ^action and e.outcome == :refused and e.application_id == ^application_id,
          select: e.reason
      )

  test "a grant that rests on a role binding from the template is refused beyond_rule", c do
    client = person_fixture()

    assert grant(c, client) == {:error, :beyond_rule}
    assert refused("role_binding.grant", c.environment.application_id) == ["beyond_rule"]
    refute Repo.exists?(from b in RoleBinding, where: b.principal_id == ^client.id)
  end

  test "a revocation that rests on a role binding from the template is refused beyond_rule", c do
    client = person_fixture()

    bind_role(
      client,
      "#{c.name}.client",
      {:application, c.environment.application_id, c.environment.id}
    )

    assert Grants.revoke(c.presented, client.id, "#{c.name}.client") == {:error, :beyond_rule}
    assert refused("role_binding.revoke", c.environment.application_id) == ["beyond_rule"]
  end

  test "binding the same role by hand clears the origin, records the template, and the role is a rule again",
       c do
    assert by_hand(c) ==
             {:ok,
              %{
                c.from_template
                | from_template_id: nil,
                  from_template: nil,
                  granted_by_id: c.admin.person.id
              }}

    assert %RoleBinding{from_template_id: nil, granted_by_id: granted_by} =
             Repo.get!(RoleBinding, c.from_template.id)

    assert granted_by == c.admin.person.id

    [event] =
      Repo.all(
        from e in Event,
          where:
            e.action == "role_binding.bind" and e.outcome == :allowed and
              e.environment_id == ^c.environment.id
      )

    assert event.details == %{
             "role" => "#{c.name}.accountant",
             "cleared_template" => c.template.name,
             "cleared_template_id" => c.template.id,
             "cleared_set_by" => c.from_template.granted_by_id
           }

    client = person_fixture()
    assert {:ok, %{bound: :now}} = grant(c, client)
  end

  test "a grant through the application to a person who holds the role from the template keeps its origin",
       c do
    {:ok, _cleared} = by_hand(c)
    client = person_fixture()

    {:ok, [held]} =
      Repo.transact(fn ->
        {:ok,
         RoleBindings.bind_from_template(c.environment, [
           {client.id, "#{c.name}.client", c.admin.person.id}
         ])}
      end)

    assert {:ok, %{bound: :before, binding: binding}} = grant(c, client)
    assert binding == held
    assert %RoleBinding{from_template_id: template_id} = Repo.get!(RoleBinding, held.id)
    assert template_id == c.template.id
  end

  test "binding by hand a role held by hand already is refused already_bound", c do
    {:ok, _cleared} = by_hand(c)

    assert by_hand(c) == {:error, :already_bound}
  end
end
