defmodule Ehos.Audit.ActorTest do
  use ExUnit.Case, async: true

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Actor

  @person %{id: "person"}
  @workload %{id: "workload"}
  @identity %{id: "identity"}

  @moduletag evidence: "D-110"

  test "a person acts as themselves, a workload beside them is named in the details (D-112)" do
    assert answers(%Scope{person: @person}) == {"person", :console, %{}}

    assert answers(%Scope{person: @person, workload: @workload, via: :api}) ==
             {"person", :api, %{"workload" => "workload"}}
  end

  test "a workload acts as itself, with no person (D-81)" do
    assert answers(%Scope{workload: @workload, via: :api}) == {"workload", :api, %{}}
  end

  test "a deployment identity acts as itself, naming whom it acts for when it has found them" do
    assert answers(%Scope{deployment_identity: @identity, on_behalf_of: @person, via: :api}) ==
             {"identity", :api, %{"on_behalf_of" => "person"}}

    assert answers(%Scope{deployment_identity: @identity, via: :api}) == {"identity", :api, %{}}
  end

  test "the release command and nil are nobody" do
    assert answers(Scope.release()) == {nil, :release, %{}}
    assert answers(nil) == {nil, :console, %{}}
  end

  defp answers(actor), do: {Actor.actor_id(actor), Actor.via(actor), Actor.details(actor)}
end
