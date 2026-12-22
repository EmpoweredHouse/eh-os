defmodule EhosWeb.TerminalsAPITest do
  # P-4 (#375): signing out one's own terminals, and every terminal of another person, through
  # EHOS's API, decided and recorded as the settings and the people page decide and record it.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Attesto.Secret
  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Repo
  alias Ehos.SignIn.{RefreshStore, Terminals}
  alias EhosWeb.MeController

  @moduletag evidence: "P-4"

  setup do
    grace = person_fixture()
    manager = person_fixture()
    bind_role(manager, "ehos.administrator")
    %{grace: grace, manager: manager}
  end

  defp call(conn, person, method, path) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> dispatch(@endpoint, method, path)
  end

  defp live?(issued),
    do: match?({:ok, %{consumed: false}}, RefreshStore.get(Secret.hash(issued.token)))

  defp revocations(outcome),
    do:
      Repo.all(
        from e in Event,
          where: e.action == "sign_in.revoke" and e.outcome == ^outcome,
          order_by: e.occurred_at
      )

  # The record of a decision, as either surface leaves it; `via` is the surface itself.
  defp kept(event),
    do:
      Map.take(event, [
        :actor_id,
        :action,
        :capability,
        :outcome,
        :reason,
        :application_id,
        :environment_id,
        :subject_id,
        :details
      ])

  describe "one's own terminals" do
    test "are listed as the settings list them", %{conn: conn, grace: grace} do
      older = terminal_sign_in_fixture(grace, ago: 3600)
      newer = terminal_sign_in_fixture(grace)
      _workload = terminal_sign_in_fixture(grace, client_id: "ledger/production")
      _someone_elses = terminal_sign_in_fixture(person_fixture())

      assert %{"terminals" => [first, second]} =
               conn |> call(grace, :get, "/api/v1/me/terminals") |> json_response(200)

      assert [first["id"], second["id"]] == [newer.family_id, older.family_id]
      assert Map.keys(first) == ~w(ends_at id last_used_at signed_in_at)

      assert Enum.map(Terminals.list(Scope.for_person(grace), grace.id), & &1.id) ==
               [newer.family_id, older.family_id]
    end

    test "one is signed out and recorded, as the settings do", %{conn: conn, grace: grace} do
      ended = terminal_sign_in_fixture(grace)
      kept_one = terminal_sign_in_fixture(grace)

      assert conn
             |> call(grace, :delete, "/api/v1/me/terminals/#{ended.family_id}")
             |> json_response(200) == %{"signed_out" => 1}

      refute live?(ended)
      assert live?(kept_one)

      assert [%Event{via: :api, actor_id: actor, subject_id: subject, capability: nil} = event] =
               revocations(:allowed)

      assert actor == grace.id and subject == grace.id
      assert event.details["how"] == "terminals"
      assert event.details["families"] == [ended.family_id]
    end

    test "one ended, or not theirs, is 404 with the settings' sentence, and not recorded",
         %{grace: grace} do
      ended = terminal_sign_in_fixture(grace)
      :ok = RefreshStore.revoke_family(ended.family_id)
      theirs = terminal_sign_in_fixture(person_fixture())

      for id <- [ended.family_id, theirs.family_id, "none"] do
        assert build_conn()
               |> call(grace, :delete, "/api/v1/me/terminals/#{id}")
               |> json_response(404) == %{
                 "error" => "not_found",
                 "message" => "That terminal is signed out already."
               }
      end

      assert live?(theirs)
      assert Terminals.revoke(Scope.for_person(grace), grace.id, "none") == {:error, :not_found}
      assert revocations(:allowed) == [] and revocations(:refused) == []
    end

    test "a scope its context refuses is answered as a disabled caller, and nothing is signed out",
         %{conn: conn, grace: grace} do
      issued = terminal_sign_in_fixture(grace)
      # A scope the context refuses as not the person's own, which APIAuth itself never builds.
      disabled = %{grace | disabled_at: DateTime.utc_now(:second)}
      conn = assign(conn, :current_scope, Scope.api(disabled))

      conn = MeController.sign_out_terminal(conn, %{"id" => issued.family_id})

      assert %{"error" => "disabled"} = json_response(conn, 401)
      assert get_resp_header(conn, "www-authenticate") != []
      assert live?(issued)
    end
  end

  describe "another person's terminals" do
    test "are all signed out by a people manager and recorded, as the people page does",
         %{conn: conn, grace: grace, manager: manager} do
      first = terminal_sign_in_fixture(grace)
      second = terminal_sign_in_fixture(grace)

      assert conn
             |> call(manager, :delete, "/api/v1/people/#{grace.id}/terminals")
             |> json_response(200) == %{"signed_out" => 2}

      refute live?(first) or live?(second)

      assert [%Event{via: :api, capability: "ehos.people.manage"} = event] =
               revocations(:allowed)

      assert event.subject_id == grace.id and event.actor_id == manager.id
      assert %{"how" => "terminals", "count" => 2} = event.details

      # Done again, there is nothing left to sign out, and the decision is recorded again.
      assert build_conn()
             |> call(manager, :delete, "/api/v1/people/#{grace.id}/terminals")
             |> json_response(200) == %{"signed_out" => 0}
    end

    test "is refused and recorded as the people page refuses and records it",
         %{conn: conn, grace: grace} do
      issued = terminal_sign_in_fixture(grace)
      stranger = person_fixture()

      assert Terminals.revoke_all(Scope.for_person(stranger), grace.id) == {:error, :forbidden}
      [console] = revocations(:refused)

      assert %{"error" => "forbidden", "message" => message} =
               conn
               |> call(stranger, :delete, "/api/v1/people/#{grace.id}/terminals")
               |> json_response(403)

      assert message =~
               "or sign out their terminals. Ask a person who manages role bindings for a role that grants ehos.people.manage."

      assert live?(issued)

      [api] = revocations(:refused) -- [console]
      assert console.via == :console and api.via == :api
      assert kept(api) == kept(console)
    end

    test "a person that is none is 404 for a people manager, and refused to anyone else, all recorded",
         %{manager: manager} do
      stranger = person_fixture()

      for id <- [Ecto.UUID.generate(), "not-a-uuid"] do
        assert build_conn()
               |> call(manager, :delete, "/api/v1/people/#{id}/terminals")
               |> json_response(404) == %{
                 "error" => "not_found",
                 "message" => "That person no longer exists."
               }

        # Refused before the id is read, so a stranger learns nothing of it, not even its form.
        assert build_conn()
               |> call(stranger, :delete, "/api/v1/people/#{id}/terminals")
               |> json_response(403) == %{
                 "error" => "forbidden",
                 "message" =>
                   "You cannot invite, rename, disable or enable people, reset their passwords, give them codes, or sign out their terminals. Ask a person who manages role bindings for a role that grants ehos.people.manage."
               }
      end

      refused = revocations(:refused)
      assert [%Event{}, %Event{}] = Enum.filter(refused, &(&1.reason == "not_found"))
      assert [%Event{}, %Event{}] = Enum.filter(refused, &(&1.reason == "forbidden"))
      # An id that names nobody is kept aside, not in the column that refers to a principal.
      assert Enum.all?(refused, &is_nil(&1.subject_id))
    end

    test "needs ehos.people.manage for one's own terminals too: one's own are signed out at /me",
         %{conn: conn, grace: grace} do
      issued = terminal_sign_in_fixture(grace)

      assert conn
             |> call(grace, :delete, "/api/v1/people/#{grace.id}/terminals")
             |> json_response(403) == %{
               "error" => "forbidden",
               "message" =>
                 "You cannot invite, rename, disable or enable people, reset their passwords, give them codes, or sign out their terminals. Ask a person who manages role bindings for a role that grants ehos.people.manage."
             }

      assert live?(issued)

      assert [%Event{capability: "ehos.people.manage", subject_id: subject, via: :api}] =
               revocations(:refused)

      assert subject == grace.id
    end
  end
end
