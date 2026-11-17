defmodule EhosWeb.UpgradeInProgressTest do
  # #1593: while an upgrade rolls out, a pod of the release before refuses to decide once a newer
  # one migrated the database, and says why: in EHOS's API's words, and on a console page mounted
  # again after the refusal.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Audit.Event
  alias Ehos.Environments.Environment
  alias Ehos.Repo
  alias EhosWeb.UpgradeInProgress
  alias Phoenix.LiveView.Socket

  @sentence "An upgrade of EHOS is in progress, and the server that answered still runs the " <>
              "earlier version, so it changed nothing. Try again when the upgrade has finished."

  @moduletag evidence: "#1593"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    # Issued before the upgrade: issuing a credential is a decision too.
    {:ok, %{token: token}} = ehos_credential(administrator)
    %{token: token}
  end

  describe "once a newer release migrated the database" do
    setup :apply_unknown_migration

    test "EHOS's API refuses a decision with 503, its code and sentence, and changes nothing",
         %{conn: conn, token: token} do
      name = "e#{System.unique_integer([:positive])}"

      {503, _headers, body} =
        assert_error_sent 503, fn ->
          conn
          |> put_req_header("authorization", "Bearer #{token}")
          |> put_req_header("content-type", "application/json")
          |> post(~p"/api/v1/environments", %{name: name, type: "production"})
        end

      assert Jason.decode!(body) == %{"error" => "upgrade_in_progress", "message" => @sentence}
      assert Repo.get_by(Environment, name: name) == nil
      assert Repo.all(from e in Event, where: e.action == "environment.create") == []
    end

    test "a console page mounted again says so in the flash" do
      assert {:cont, socket} = UpgradeInProgress.on_mount(:default, %{}, %{}, socket(1))

      assert socket.assigns.flash == %{"error" => @sentence}
    end

    test "a console page's first mount asks nothing and says nothing" do
      assert {:cont, socket} = UpgradeInProgress.on_mount(:default, %{}, %{}, socket(0))
      assert socket.assigns.flash == %{}

      disconnected = %Socket{assigns: %{__changed__: %{}, flash: %{}}}
      assert UpgradeInProgress.on_mount(:default, %{}, %{}, disconnected) == {:cont, disconnected}
    end
  end

  test "a console page mounted again says nothing while no upgrade is in progress" do
    assert {:cont, socket} = UpgradeInProgress.on_mount(:default, %{}, %{}, socket(1))
    assert socket.assigns.flash == %{}
  end

  test "renders 503 for a refused decision in EHOS's API's words, and as the page's text" do
    reason = %Ehos.Audit.NewerDatabase{}

    assert EhosWeb.ErrorJSON.render("503.json", %{reason: reason}) ==
             %{error: "upgrade_in_progress", message: @sentence}

    assert EhosWeb.ErrorHTML.render("503.html", %{reason: reason}) == @sentence
  end

  # As LiveView's client mounts a page: connected, `_mounts` times before.
  defp socket(mounts) do
    %Socket{
      transport_pid: self(),
      assigns: %{__changed__: %{}, flash: %{}},
      private: %{connect_params: %{"_mounts" => mounts}, live_temp: %{}}
    }
  end

  defp apply_unknown_migration(_context) do
    now = NaiveDateTime.truncate(NaiveDateTime.utc_now(), :second)
    version = 99_990_000_000_000 + System.unique_integer([:positive])
    {1, _rows} = Repo.insert_all("schema_migrations", [%{version: version, inserted_at: now}])
    :ok
  end
end
