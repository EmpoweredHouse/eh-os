defmodule Ehos.SignIn.AssistantSignInsTest do
  # D-214: a person sees their sign-ins from AI assistants and ends one.
  use Ehos.DataCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Attesto.Secret
  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Environments.Environment
  alias Ehos.SignIn.{AssistantSignIns, RefreshStore}
  alias Ehos.SignInSessions
  alias Ehos.SignInSessions.RefreshToken

  @moduletag evidence: "D-214"

  setup do
    grace = person_fixture()
    staging = environment_fixture(%{type: "ephemeral"})
    %{grace: grace, scope: Scope.for_person(grace), staging: staging}
  end

  defp live?(issued),
    do: match?({:ok, %{consumed: false}}, RefreshStore.get(Secret.hash(issued.token)))

  defp revocations do
    Repo.all(from e in Event, where: e.action == "sign_in.revoke", order_by: e.occurred_at)
  end

  test "a person sees their assistant sign-ins, newest first, with the client, the scopes and the environment",
       %{grace: grace, scope: scope, staging: staging} do
    older = assistant_sign_in_fixture(grace, staging, ago: 3600)

    newer =
      assistant_sign_in_fixture(grace, staging,
        scopes: ["ehos.mcp.read", "ehos.mcp.write"],
        client_id: "https://assistant.example/client.json"
      )

    assert [first, second] = AssistantSignIns.list(scope, grace.id)

    assert Map.take(first, [:id, :client_id, :scopes, :environment]) == %{
             id: newer.family_id,
             client_id: "https://assistant.example/client.json",
             scopes: ["ehos.mcp.read", "ehos.mcp.write"],
             environment: staging.name
           }

    assert Map.take(second, [:id, :client_id, :scopes, :environment]) == %{
             id: older.family_id,
             client_id: "mcp-inspector",
             scopes: ["ehos.mcp.read"],
             environment: staging.name
           }

    # `mcp-inspector`'s sign-in lasts at most a day from when it was made.
    assert DateTime.to_unix(second.ends_at) == DateTime.to_unix(second.signed_in_at) + 86_400
  end

  test "terminals, workloads and other people's sign-ins are not listed, and nobody sees another's",
       %{grace: grace, scope: scope, staging: staging} do
    terminal_sign_in_fixture(grace)
    terminal_sign_in_fixture(grace, client_id: "ledger/production")
    other = person_fixture()
    assistant_sign_in_fixture(other, staging)

    assert AssistantSignIns.list(scope, grace.id) == []
    assert AssistantSignIns.list(scope, other.id) == []
    assert AssistantSignIns.list(nil, other.id) == []
  end

  test "a sign-in past its client's limit has ended, though its token has not expired",
       %{grace: grace, scope: scope, staging: staging} do
    # `mcp-inspector`'s sign-in lasts a day from when it was made.
    past = assistant_sign_in_fixture(grace, staging, ago: 2 * 86_400, ttl: 86_400)

    assert AssistantSignIns.list(scope, grace.id) == []
    assert AssistantSignIns.revoke(scope, grace.id, past.family_id) == {:error, :not_found}
    assert revocations() == []
  end

  test "a sign-in that names no time of its sign-in at EHOS has ended, as its refresh says",
       %{grace: grace, scope: scope, staging: staging} do
    issued = assistant_sign_in_fixture(grace, staging)
    row = Repo.get_by!(RefreshToken, family_id: issued.family_id)
    row |> Ecto.Changeset.change(data: Map.delete(row.data, "auth_time")) |> Repo.update!()

    assert AssistantSignIns.list(scope, grace.id) == []
    refute AssistantSignIns.live?(grace.id, issued.family_id)
    assert AssistantSignIns.revoke(scope, grace.id, issued.family_id) == {:error, :not_found}
  end

  test "a sign-in whose environment was removed names none", %{
    grace: grace,
    scope: scope,
    staging: staging
  } do
    assistant_sign_in_fixture(grace, staging)

    Repo.update_all(from(e in Environment, where: e.id == ^staging.id),
      set: [removed_at: DateTime.utc_now(:second)]
    )

    assert [%{environment: nil}] = AssistantSignIns.list(scope, grace.id)
  end

  test "a sign-in made before environments had addresses of their own names the one its address names",
       %{grace: grace, scope: scope, staging: staging} do
    issued = assistant_sign_in_fixture(grace, staging)

    row = Repo.get_by!(RefreshToken, family_id: issued.family_id)

    row
    |> Ecto.Changeset.change(
      data: Map.update!(row.data, "claims", &Map.delete(&1, "environment"))
    )
    |> Repo.update!()

    assert [%{environment: name}] = AssistantSignIns.list(scope, grace.id)
    assert name == staging.name
  end

  test "a person ends one of their assistant sign-ins, recorded", %{
    grace: grace,
    scope: scope,
    staging: staging
  } do
    kept = assistant_sign_in_fixture(grace, staging)
    ended = assistant_sign_in_fixture(grace, staging)

    assert AssistantSignIns.revoke(scope, grace.id, ended.family_id) == :ok

    refute live?(ended)
    refute AssistantSignIns.live?(grace.id, ended.family_id)
    assert AssistantSignIns.live?(grace.id, kept.family_id)
    assert live?(kept)
    assert [%{id: id}] = AssistantSignIns.list(scope, grace.id)
    assert id == kept.family_id

    assert [%Event{outcome: :allowed, actor_id: actor, subject_id: subject, details: details}] =
             revocations()

    assert actor == grace.id and subject == grace.id

    assert Map.take(details, ["client_id", "how", "families", "count"]) == %{
             "client_id" => "mcp-inspector",
             "how" => "assistant_sign_ins",
             "families" => [ended.family_id],
             "count" => 1
           }
  end

  test "a sign-in that is not theirs, or has ended, is not found and not recorded",
       %{grace: grace, scope: scope, staging: staging} do
    theirs = assistant_sign_in_fixture(person_fixture(), staging)
    terminal = terminal_sign_in_fixture(grace)
    ended = assistant_sign_in_fixture(grace, staging)
    :ok = SignInSessions.revoke_family(ended.family_id)

    for id <- [theirs.family_id, terminal.family_id, ended.family_id, "not-a-sign-in"] do
      assert AssistantSignIns.revoke(scope, grace.id, id) == {:error, :not_found}
    end

    assert live?(theirs)
    assert live?(terminal)
    assert revocations() == []
  end

  test "nobody ends another person's sign-in", %{grace: grace, staging: staging} do
    manager = person_fixture()
    bind_role(manager, "ehos.administrator")
    theirs = assistant_sign_in_fixture(grace, staging)

    assert AssistantSignIns.revoke(Scope.for_person(manager), grace.id, theirs.family_id) ==
             {:error, :forbidden}

    assert live?(theirs)
  end
end
