defmodule Ehos.Accounts.PeopleHoldingTest do
  # D-151: who may be asked to act at a scope, as a promotion's mail asks: people, not disabled.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Agents
  alias Ehos.Applications.Application

  @approve "ehos.release.approve"

  setup do
    application = Repo.insert!(%Application{name: "app#{System.unique_integer([:positive])}"})
    environment = environment_fixture(%{type: "production"})

    %{app: application.id, env: environment.id}
  end

  test "are the people bound a role that grants it there, each with their scopes nearest first",
       c do
    at_platform = person_fixture()
    bind_role(at_platform, "ehos.process_owner")
    at_application = person_fixture()
    bind_role(at_application, "ehos.process_owner", {:application, c.app})
    nearer = person_fixture()
    bind_role(nearer, "ehos.administrator")
    bind_role(nearer, "ehos.process_owner", {:application, c.app, c.env})
    bind_role(nearer, "ehos.process_owner", {:application, c.app})

    assert ours(c, [at_platform, at_application, nearer]) == %{
             at_platform.id => [:platform],
             at_application.id => [{:application, c.app}],
             nearer.id => [{:application, c.app, c.env}, {:application, c.app}, :platform]
           }
  end

  test "leave out agents, disabled people and people bound only elsewhere", c do
    owner = person_fixture()
    bind_role(owner, "ehos.process_owner", {:application, c.app})
    {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "approver")
    bind_role(agent, "ehos.process_owner", {:application, c.app})
    disabled = person_fixture()
    bind_role(disabled, "ehos.process_owner", {:application, c.app})
    elsewhere = person_fixture()
    other = Repo.insert!(%Application{name: "app#{System.unique_integer([:positive])}"})
    bind_role(elsewhere, "ehos.process_owner", {:application, other.id})

    {1, _} =
      Repo.update_all(from(p in Person, where: p.id == ^disabled.id),
        set: [disabled_at: DateTime.utc_now(:second)]
      )

    assert ours(c, [owner, agent, disabled, elsewhere]) == %{
             owner.id => [{:application, c.app}]
           }
  end

  # Only the principals of this test: another module's committed rows may hold it on the platform.
  defp ours(c, principals) do
    ids = Enum.map(principals, & &1.id)

    for {%Person{id: id}, scopes} <-
          Accounts.people_holding(@approve, {:application, c.app, c.env}),
        id in ids,
        into: %{},
        do: {id, scopes}
  end
end
