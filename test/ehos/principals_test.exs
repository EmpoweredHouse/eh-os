defmodule Ehos.PrincipalsTest do
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Agents
  alias Ehos.Audit
  alias Ehos.Principals

  @moduletag evidence: "D-82"

  describe "labels/1" do
    test "shows a person by their email and an agent by its name and its owner, and leaves out an unknown id" do
      owner = person_fixture()
      {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "bot")
      unknown = Ecto.UUID.generate()

      assert Principals.labels([owner.id, agent.id, unknown, owner.id]) == %{
               owner.id => %{kind: :person, label: owner.email},
               agent.id => %{kind: :agent, label: "bot (agent of #{owner.email})"}
             }
    end
  end

  describe "list_own_events/2" do
    test "lists what a person and the agents they own did, labelled, and nobody else's" do
      owner = person_fixture()
      scope = Scope.for_person(owner)
      {:ok, agent} = Agents.create_agent(scope, "bot")
      _ = Audit.allowed!(%Scope{person: agent, via: :api}, "agent.create", [])
      _ = Audit.allowed!(Scope.for_person(person_fixture()), "agent.create", [])

      actors = Enum.map(Principals.list_own_events(scope), &{&1.event.actor_id, &1.actor})

      assert Enum.sort(actors) ==
               Enum.sort([{owner.id, owner.email}, {agent.id, "bot (agent of #{owner.email})"}])
    end

    # #1689: a refusal is placed in an application, or an environment, only when one of the name
    # asked for exists.
    test "names where a refused row is only where the person may open it" do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      [closed, opened, one_environment] = for _ <- 1..3, do: application(administrator)
      [staging, production] = for _ <- 1..2, do: environment_fixture()
      person = person_fixture()
      scope = Scope.for_person(person)
      bind_role(person, "ehos.registrar", {:application, opened})
      bind_role(person, "ehos.registrar", {:application, one_environment, staging.id})
      {:ok, agent} = Agents.create_agent(scope, "bot")

      refused = fn scope, at ->
        Audit.refused(scope, "page.open", :missing_capability, scope: at)
      end

      _ = refused.(scope, at(closed, staging))
      _ = refused.(scope, at(opened, staging))
      _ = refused.(scope, at(one_environment, staging))
      _ = refused.(scope, at(one_environment, production))
      _ = refused.(%Scope{person: agent, via: :api}, at(closed, production))
      _ = Audit.allowed!(scope, "deployment.deploy", scope: at(closed, staging))

      placed =
        for %{event: %{action: action} = event} <- Principals.list_own_events(scope),
            action != "agent.create",
            do: {event.actor_id, event.outcome, event.application_id, event.environment_id}

      assert Enum.sort(placed) ==
               Enum.sort([
                 {person.id, :refused, nil, nil},
                 {person.id, :refused, opened, staging.id},
                 {person.id, :refused, one_environment, staging.id},
                 {person.id, :refused, one_environment, nil},
                 {agent.id, :refused, nil, nil},
                 {person.id, :allowed, closed, staging.id}
               ])
    end

    test "names where a refused row is for someone who may open every application" do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      application = application(administrator)
      environment = environment_fixture()
      scope = Scope.for_person(administrator)

      _ =
        Audit.refused(scope, "page.open", :missing_capability,
          scope: at(application, environment)
        )

      placed =
        for %{event: %{action: "page.open"} = event} <- Principals.list_own_events(scope),
            do: {event.application_id, event.environment_id}

      assert placed == [{application, environment.id}]
    end

    test "is empty for a scope with no person" do
      assert Principals.list_own_events(nil) == []
      assert Principals.list_own_events(Scope.release()) == []
    end
  end

  defp application(administrator) do
    name = "office#{System.unique_integer([:positive])}"
    submit_manifest!(administrator, rename_manifest(manifest_fixture(), name)).application_id
  end

  defp at(application_id, environment), do: {:application, application_id, environment.id}
end
