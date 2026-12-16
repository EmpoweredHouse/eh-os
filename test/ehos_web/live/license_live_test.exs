defmodule EhosWeb.LicenseLiveTest do
  # D-212 (#2589) in the console: the installation's identifier and state, the license in force,
  # and a license installed from a file, refused or not.
  use EhosWeb.ConnCase, async: true, group: :licensing

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ecto.Query
  import Ehos.LicensingFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Authority.RoleBinding
  alias Ehos.Licensing
  alias Ehos.Licensing.{ClientMock, ReleaseMock, ServerMock}
  alias Ehos.Repo
  alias EhosWeb.LicenseLive

  @moduletag :capture_log
  @moduletag evidence: "D-212"

  setup :verify_on_exit!

  setup %{conn: conn} do
    key = signing_key()
    stub(ReleaseMock, :keys, fn -> trusted([key]) end)
    stub(ReleaseMock, :features, fn -> ["sso"] end)
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")

    %{
      administrator: administrator,
      conn: log_in_person(conn, administrator),
      key: key,
      sub: Licensing.identifier(),
      now: DateTime.to_unix(DateTime.utc_now())
    }
  end

  test "a new installation shows its identifier and that it is unregistered", c do
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    assert has_element?(view, "#license-identifier", c.sub)
    assert has_element?(view, "#license-state", "Unregistered")
    assert has_element?(view, "#no-licenses")
  end

  test "installs an EE license from a file and shows it in force", c do
    claims = ee_claims(c.sub, c.now, features: ["sso"])
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    upload(view, sign(c.key, claims) <> "\n")
    view |> form("#install-license-form") |> render_submit()

    assert has_element?(view, "#flash-info", "You installed the Enterprise license for Kestrow.")
    assert has_element?(view, "#license-state", "Enterprise")
    assert has_element?(view, "#license-features", "sso")
    assert has_element?(view, "#license-report", "Every 7 days")
    assert has_element?(view, "#license-#{claims["jti"]}", "In force")
  end

  test "says why a license for another installation is refused, and keeps nothing", c do
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    upload(view, sign(c.key, claims("another-installation", c.now)))
    view |> form("#install-license-form") |> render_submit()

    assert has_element?(view, "#flash-error", "The license is for another installation.")
    assert has_element?(view, "#no-licenses")
  end

  test "asks for a file when none is chosen", c do
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    view |> form("#install-license-form") |> render_submit()

    assert has_element?(view, "#flash-error", "Choose a license file")
  end

  test "a person without ehos.license.manage cannot open the page", %{conn: conn} do
    person = person_fixture()
    bind_role(person, "ehos.application_administrator")

    assert {:error, {:redirect, %{to: "/"}}} =
             conn |> log_in_person(person) |> live(~p"/installation/license")
  end

  test "with no license server, says that the installation makes no call", c do
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    assert has_element?(view, "#license-server-off")
    refute has_element?(view, "#register-license")
    assert has_element?(view, "#license-report-none")
  end

  test "registers: shows the code to enter and the address", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)

    mock_device_authorization(2)

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    view |> element("#register-license") |> render_click()

    assert has_element?(view, "#license-user-code", "KQTR-WMZB")

    assert has_element?(
             view,
             ~s(#license-verification[href="https://get-license.empowered.house/register?code=KQTR-WMZB"])
           )

    # A second click keeps the one reread the first scheduled, rather than start another.
    reread = :sys.get_state(view.pid).socket.assigns.reread
    assert is_reference(reread)
    view |> element("#register-license") |> render_click()
    assert :sys.get_state(view.pid).socket.assigns.reread == reread
  end

  test "a person who loses ehos.license.manage while a code waits leaves the page", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    mock_device_authorization(1)

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    view |> element("#register-license") |> render_click()

    Repo.delete_all(from b in RoleBinding, where: b.principal_id == ^c.administrator.id)
    send(view.pid, :reread)

    assert_redirect(view, ~p"/")
  end

  test "Check now shows the last report exactly as sent, and a failure leaves the license", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    admin = Scope.for_person(c.administrator)
    assert {:ok, _license} = Licensing.install(admin, sign(c.key, claims(c.sub, c.now)))
    test = self()

    mock_report(fn _server, report, _opts ->
      send(test, {:report, report})
      {:error, :unreachable}
    end)

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    view |> element("#check-license") |> render_click()

    assert_received {:report, report}
    assert has_element?(view, "#flash-error", "EHOS could not connect to the license server.")
    assert has_element?(view, "#license-report-body", report)
    assert has_element?(view, "#license-report-last", "EHOS could not connect")
    assert has_element?(view, "#license-state", "Community")
  end

  test "turns the full report off", c do
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    view |> element("#toggle-report") |> render_click()

    assert has_element?(view, "#license-report-extent", "only the minimum")
    assert has_element?(view, "#flash-info", "only the minimum")
  end

  # What a person reads for each refusal and each result of a call: one sentence or more, each
  # ending with a full stop, and never the code alone.
  test "every refusal and every result of a call says what happened in a sentence" do
    refusals =
      ~w(forbidden malformed typ alg key_in_header claims kid_unknown superseded kid_edition
         kid_revoked signature iss sub edition features report exp iat expired jti_revoked off
         unregistered no_report upgrade invalid_report)a ++
        for error <-
              [:timeout, :too_large, :unreachable, :malformed, {:status, 500}] ++
                for(
                  code <-
                    ~w(invalid_audience stale_report invalid_signature unknown_installation
                       replayed_report other_code),
                  do: {:refused, code}
                ),
            do: {:license_server, error}

    results =
      ~w(ok timeout too_large unreachable malformed status_500 invalid_audience stale_report
         invalid_signature unknown_installation replayed_report other_code)

    sentences =
      Enum.map(refusals, &LicenseLive.refusal/1) ++ Enum.map(results, &LicenseLive.result/1)

    assert Enum.reject(sentences, &(&1 =~ ~r/\A[A-Z].*\.\z/s)) == []
    assert LicenseLive.result("status_500") == "The license server answered with HTTP status 500."
    assert LicenseLive.result("other_code") == "The license server refused the call (other_code)."
  end

  defp mock_device_authorization(times) do
    expect(ClientMock, :device_authorization, times, fn _server, _form, _opts ->
      {:ok,
       %{
         device_code: "device-code",
         user_code: "KQTR-WMZB",
         verification_uri: "https://get-license.empowered.house/register",
         verification_uri_complete: "https://get-license.empowered.house/register?code=KQTR-WMZB",
         expires_in: 900,
         interval: 5
       }}
    end)
  end

  defp mock_report(report), do: expect(ClientMock, :report, report)

  defp upload(view, token) do
    file =
      file_input(view, "#install-license-form", :license, [
        %{name: "license.jwt", content: token, type: "application/jwt"}
      ])

    render_upload(file, "license.jwt")
  end
end
