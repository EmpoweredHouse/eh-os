defmodule EhosWeb.AssistantSignInsAPITest do
  # D-214: a person's sign-ins from AI assistants through EHOS's API, listed and ended as their
  # settings list and end them.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Attesto.Secret
  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Repo
  alias Ehos.SignIn.RefreshStore
  alias EhosWeb.MeController

  @moduletag evidence: "D-214"

  setup do
    %{grace: person_fixture(), staging: environment_fixture(%{type: "ephemeral"})}
  end

  defp call(conn, person, method, path) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> dispatch(@endpoint, method, path)
  end

  defp live?(issued),
    do: match?({:ok, %{consumed: false}}, RefreshStore.get(Secret.hash(issued.token)))

  defp revocations,
    do: Repo.all(from e in Event, where: e.action == "sign_in.revoke")

  test "lists the caller's own, with the client, the scopes and the environment",
       %{conn: conn, grace: grace, staging: staging} do
    older = assistant_sign_in_fixture(grace, staging, ago: 3600)
    newer = assistant_sign_in_fixture(grace, staging, scopes: ["ehos.mcp.read", "ehos.mcp.write"])
    _terminal = terminal_sign_in_fixture(grace)
    _someone_elses = assistant_sign_in_fixture(person_fixture(), staging)

    assert %{"assistant_sign_ins" => [first, second]} =
             conn |> call(grace, :get, "/api/v1/me/assistant-sign-ins") |> json_response(200)

    assert [first["id"], second["id"]] == [newer.family_id, older.family_id]

    assert Map.keys(first) ==
             ~w(client_id ends_at environment id last_used_at scopes signed_in_at)

    assert Map.take(first, ~w(client_id environment scopes)) == %{
             "client_id" => "mcp-inspector",
             "environment" => staging.name,
             "scopes" => ["ehos.mcp.read", "ehos.mcp.write"]
           }
  end

  test "ends one, recorded as the settings record it", %{
    conn: conn,
    grace: grace,
    staging: staging
  } do
    ended = assistant_sign_in_fixture(grace, staging)
    kept = assistant_sign_in_fixture(grace, staging)

    assert conn
           |> call(grace, :delete, "/api/v1/me/assistant-sign-ins/#{ended.family_id}")
           |> json_response(200) == %{"ended" => 1}

    refute live?(ended)
    assert live?(kept)

    assert [%Event{via: :api, outcome: :allowed, subject_id: subject, details: details}] =
             revocations()

    assert subject == grace.id
    assert details["how"] == "assistant_sign_ins"
  end

  test "a sign-in that is not the caller's, or has ended, is 404 and not recorded",
       %{conn: conn, grace: grace, staging: staging} do
    theirs = assistant_sign_in_fixture(person_fixture(), staging)

    for id <- [theirs.family_id, "not-a-sign-in"] do
      assert conn
             |> call(grace, :delete, "/api/v1/me/assistant-sign-ins/#{id}")
             |> json_response(404) == %{
               "error" => "not_found",
               "message" => "That sign-in has ended already."
             }
    end

    assert live?(theirs)
    assert revocations() == []
  end

  test "a scope its context refuses is answered as a disabled caller, and nothing is ended",
       %{conn: conn, grace: grace, staging: staging} do
    issued = assistant_sign_in_fixture(grace, staging)
    # A scope the context refuses as not the person's own, which APIAuth itself never builds.
    disabled = %{grace | disabled_at: DateTime.utc_now(:second)}
    conn = assign(conn, :current_scope, Scope.api(disabled))

    conn = MeController.end_assistant_sign_in(conn, %{"id" => issued.family_id})

    assert %{"error" => "disabled"} = json_response(conn, 401)
    assert get_resp_header(conn, "www-authenticate") != []
    assert live?(issued)
  end
end
