defmodule Ehos.AgentsTest do
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures

  alias Ehos.Accounts.{Principal, Scope}
  alias Ehos.Agents

  @moduletag evidence: "D-37"

  test "an agent shares its principal's id, and belongs to the person who created it" do
    owner = person_fixture()

    assert {:ok, agent} = Agents.create_agent(Scope.for_person(owner), "  month-closer ")

    assert agent.name == "month-closer"
    assert agent.owner_id == owner.id
    assert %Principal{kind: :agent} = Repo.get!(Principal, agent.id)
  end

  describe "a name" do
    alias Ehos.Agents.Agent

    defp errors(name),
      do: Agent.changeset(%Agent{}, %{name: name}).errors |> Keyword.get_values(:name)

    test "is at most 80 characters, however many code points each takes" do
      assert errors(String.duplicate("नि", 42)) == []
      assert errors(String.duplicate("🇵🇱", 80)) == []

      assert [{"should be at most %{count} character(s)", _}] =
               errors(String.duplicate("🇵🇱", 81))

      assert [{"should be at most %{count} character(s)", _}] = errors(String.duplicate("a", 81))
    end

    test "is refused when its column could not hold it" do
      assert errors("a" <> String.duplicate("\u0301", 254)) == []
      assert [{"is too long to store", []}] = errors("a" <> String.duplicate("\u0301", 255))
      assert [{"must be UTF-8 text", []}] = errors(<<"a", 0xFF, "b">>)
      assert [{"cannot hold control characters", []}] = errors("a\u0000b")
      assert [{"is too long to store", []}] = errors(String.duplicate("a", 8_000_000))
    end
  end

  test "a name as long as its column holds is stored, and one longer refused and recorded" do
    scope = Scope.for_person(person_fixture())
    longest = "a" <> String.duplicate("\u0301", 254)

    too_long = "b" <> String.duplicate("\u0301", 255)

    assert {:ok, %{name: ^longest}} = Agents.create_agent(scope, longest)

    assert {:error, %Ecto.Changeset{errors: [name: {"is too long to store", []}]}} =
             Agents.create_agent(scope, too_long)

    refused =
      Repo.all(
        from e in Ehos.Audit.Event, where: e.action == "agent.create" and e.outcome == :refused
      )

    assert [%{details: %{"name" => ^too_long}}] = refused
  end

  test "a refused name leaves no principal behind" do
    owner = person_fixture()
    principals = Repo.aggregate(Principal, :count)

    assert {:error, changeset} = Agents.create_agent(Scope.for_person(owner), "  ")
    assert %{name: [_]} = errors_on(changeset)
    assert Repo.aggregate(Principal, :count) == principals
  end

  test "a person sees only their own agents, and nobody may create one" do
    owner = person_fixture()
    {:ok, _} = Agents.create_agent(Scope.for_person(owner), "one")
    {:ok, _} = Agents.create_agent(Scope.for_person(person_fixture()), "other")

    assert [%{name: "one"}] = Agents.list_agents(Scope.for_person(owner))
    assert Agents.list_agents(nil) == []
    assert Agents.create_agent(nil, "x") == {:error, :forbidden}
  end
end
