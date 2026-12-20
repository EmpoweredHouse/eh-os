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
  alias Ehos.Licensing.{ClientMock, ReleaseMock, ServerMock, Store}
  alias Ehos.Repo
  alias EhosWeb.LicenseLive

  @moduletag :capture_log
  @moduletag evidence: "D-212"

  @day 86_400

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
    refute has_element?(view, "#check-license")
    refute has_element?(view, "#register-again")
    assert has_element?(view, "#license-advanced #license-report-extent")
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

  test "with a license in force, says the installation is registered and offers Register under Advanced",
       c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    admin = Scope.for_person(c.administrator)
    {:ok, _license} = Licensing.install(admin, sign(c.key, claims(c.sub, c.now)))
    mock_device_authorization(1)

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    assert has_element?(view, "#license-registered", "holds a license in force")
    refute has_element?(view, "#register-license")
    assert has_element?(view, "#license-advanced #check-license")
    assert has_element?(view, "#license-advanced #license-report-extent")
    assert has_element?(view, "#enterprise-next-step", "Next step")

    view |> element("#license-advanced #register-again") |> render_click()

    assert has_element?(view, "#license-user-code", "KQTR-WMZB")
  end

  test "with a license in force, says the registration is done, and how Register again ended",
       c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    admin = Scope.for_person(c.administrator)
    mock_device_authorization(3)

    # A code that ended before the license came asks nothing more once a license is in force.
    {:ok, _registration} = Licensing.register(admin)
    :ok = Store.registration_changed("device-code", state: :expired)
    {:ok, _license} = Licensing.install(admin, sign(c.key, claims(c.sub, c.now)))

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    assert has_element?(view, "#license-registered", "The installation holds a license in force.")
    refute has_element?(view, "#license-registration")

    {:ok, _registration} = Licensing.register(admin)
    :ok = Store.registration_changed("device-code", state: :registered)

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    assert has_element?(view, "#license-registered", "The installation is registered.")
    refute has_element?(view, "#license-registration")

    view |> element("#register-again") |> render_click()
    :ok = Store.registration_changed("device-code", state: :expired)
    send(view.pid, :reread)

    assert has_element?(view, "#license-registration-ended", "The code ended")
  end

  test "shows how a registration ended when a license came in while the page was open", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    mock_device_authorization(1)
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    # A license installed elsewhere, as by ehosctl, while the page still offers Register.
    admin = Scope.for_person(c.administrator)
    {:ok, _license} = Licensing.install(admin, sign(c.key, claims(c.sub, c.now)))

    view |> element("#register-license") |> render_click()
    :ok = Store.registration_changed("device-code", state: :denied)
    send(view.pid, :reread)

    assert has_element?(view, "#license-registration-ended", "A person refused the registration")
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

  test "says how much the report sends, and leaves the change to ehosctl", c do
    admin = Scope.for_person(c.administrator)
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    assert has_element?(view, "#license-advanced #license-report-extent", "the full report")
    assert has_element?(view, "#license-report-change", "ehosctl license report off")
    refute has_element?(view, "#toggle-report")

    {:ok, _report} = Licensing.set_report(admin, false)
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    assert has_element?(view, "#license-report-extent", "only the minimum")
  end

  # D-249: the full report and its minimum both name the build that runs, and the page says so.
  test "says that the report names the image that runs, full or minimal", c do
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    assert has_element?(view, "#license-report-extent", "the digest and the commit of the image")

    {:ok, _report} = Licensing.set_report(Scope.for_person(c.administrator), false)
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    assert has_element?(view, "#license-report-extent", "the digest and the commit of the image")
  end

  # What a person reads for each refusal and each result of a call: one sentence or more, each
  # ending with a full stop, and never the code alone.
  test "every refusal and every result of a call says what happened in a sentence" do
    refusals =
      ~w(forbidden malformed typ alg key_in_header claims kid_unknown superseded kid_edition
         kid_revoked signature iss sub edition features report exp iat expired jti_revoked off
         unregistered no_report upgrade invalid_report invalid_legal_name invalid_country
         invalid_contact request_open)a ++
        for error <-
              [:timeout, :too_large, :unreachable, :malformed, {:status, 500}] ++
                for(
                  code <-
                    ~w(invalid_audience stale_report invalid_signature unknown_installation
                       replayed_report stale_request replayed_request invalid_request
                       no_community_license other_code),
                  do: {:refused, code}
                ),
            do: {:license_server, error}

    results =
      ~w(ok timeout too_large unreachable malformed status_500 invalid_audience stale_report
         invalid_signature unknown_installation replayed_report stale_request replayed_request
         invalid_request no_community_license other_code)

    sentences =
      Enum.map(refusals, &LicenseLive.refusal/1) ++ Enum.map(results, &LicenseLive.result/1)

    assert Enum.reject(sentences, &(&1 =~ ~r/\A[A-Z].*\.\z/s)) == []
    assert LicenseLive.result("status_500") == "The license server answered with HTTP status 500."
    assert LicenseLive.result("other_code") == "The license server refused the call (other_code)."
  end

  # D-251: the License page asks for Enterprise, and shows the request's state as a timeline.
  describe "Enterprise" do
    @describetag evidence: "D-251"

    setup c do
      stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)

      {:ok, _license} =
        Licensing.install(Scope.for_person(c.administrator), sign(c.key, claims(c.sub, c.now)))

      :ok
    end

    test "asks for Enterprise, then shows the request waiting for a decision, and no form", c do
      expect(ClientMock, :enterprise_request, fn _server, request, _opts ->
        claims = request |> JOSE.JWS.peek_payload() |> Jason.decode!()

        assert Map.take(claims, ~w(legal_name country contact)) == %{
                 "legal_name" => "Kestrow Ltd",
                 "country" => "PL"
               }

        {:ok, request_state(c.now, :waiting)}
      end)

      {:ok, view, _html} = live(c.conn, ~p"/installation/license")
      refute has_element?(view, "#enterprise-timeline")

      view
      |> form("#enterprise-form",
        enterprise: %{legal_name: "Kestrow Ltd", country: "pl", contact: ""}
      )
      |> render_submit()

      assert has_element?(view, "#flash-info", "EmpoweredHouse promises a decision by")
      assert has_element?(view, "#enterprise-state", "Waiting for a decision")
      assert has_element?(view, "#enterprise-step-asked", "Kestrow Ltd, PL")
      assert has_element?(view, "#enterprise-step-asked", "the email of the registration")
      assert has_element?(view, "#enterprise-step-decided", "by #{day(c.now + 2 * @day)}")
      refute has_element?(view, "#enterprise-form")
      assert has_element?(view, "#enterprise-open")
      refute has_element?(view, "#enterprise-next-step")
    end

    test "says a field out of its bounds under the field, and sends nothing", c do
      {:ok, view, _html} = live(c.conn, ~p"/installation/license")

      view
      |> form("#enterprise-form",
        enterprise: %{legal_name: "Kestrow Ltd", country: "PL", contact: "not an address"}
      )
      |> render_submit()

      assert has_element?(view, "#enterprise-form", LicenseLive.refusal(:invalid_contact))
      assert has_element?(view, "#enterprise-form input[value='Kestrow Ltd']")
    end

    test "an event with no form's fields is refused under the legal name", c do
      {:ok, view, _html} = live(c.conn, ~p"/installation/license")

      render_hook(view, "enterprise_change", %{})
      render_hook(view, "request_enterprise", %{})

      assert has_element?(view, "#enterprise-form", LicenseLive.refusal(:invalid_legal_name))
    end

    test "says the open request when the license server refuses another", c do
      expect(ClientMock, :enterprise_request, fn _server, _request, _opts ->
        {:error, {:request_open, request_state(c.now, :accepted)}}
      end)

      {:ok, view, _html} = live(c.conn, ~p"/installation/license")

      view
      |> form("#enterprise-form", enterprise: %{legal_name: "Kestrow Ltd", country: "PL"})
      |> render_submit()

      assert has_element?(view, "#flash-error", "has an open Enterprise request")
      assert has_element?(view, "#enterprise-state", "Accepted")
      assert has_element?(view, "#enterprise-open")
      # The open request is another ask's: the one refused does not name it.
      assert has_element?(
               view,
               "#enterprise-step-asked",
               "This installation asked for Enterprise."
             )

      refute has_element?(view, "#enterprise-step-asked", "Kestrow Ltd")
    end

    test "names the company only for the request its ask made", c do
      ask = %{legal_name: "Kestrow Ltd", country: "PL", contact: nil}
      :ok = Store.enterprise_request_sent(ask, nil, c.now, "ok", "request-0")

      # A report brings another request, whose ask EHOS never recorded.
      :ok = Store.enterprise_state_changed(request_state(c.now, :waiting), c.now)

      {:ok, view, _html} = live(c.conn, ~p"/installation/license")

      assert has_element?(
               view,
               "#enterprise-step-asked",
               "This installation asked for Enterprise."
             )

      refute has_element?(view, "#enterprise-step-asked", "Kestrow Ltd")
    end

    test "says a failed call under the timeline, and keeps the form", c do
      expect(ClientMock, :enterprise_request, fn _server, _request, _opts ->
        {:error, {:refused, "invalid_request"}}
      end)

      {:ok, view, _html} = live(c.conn, ~p"/installation/license")

      view
      |> form("#enterprise-form", enterprise: %{legal_name: "Kestrow Ltd", country: "PL"})
      |> render_submit()

      assert has_element?(view, "#flash-error", "a field is not in its bounds")
      assert has_element?(view, "#enterprise-sent-result", "a field is not in its bounds")
      assert has_element?(view, "#enterprise-form")
    end

    test "shows each state of the request with its promises", c do
      license_by = c.now + 3 * @day

      :ok =
        Store.enterprise_state_changed(
          %{
            request_state(c.now, :accepted)
            | license_by: license_by
          },
          c.now
        )

      {:ok, view, _html} = live(c.conn, ~p"/installation/license")
      assert has_element?(view, "#enterprise-state", "Accepted")
      assert has_element?(view, "#enterprise-step-agreed", "agreed the terms")
      assert has_element?(view, "#enterprise-step-licensed", "by #{day(license_by)}")

      :ok =
        Store.enterprise_state_changed(
          %{
            request_state(c.now, :licensed)
            | license_by: license_by,
              license: "ee-license-1"
          },
          c.now
        )

      {:ok, view, _html} = live(c.conn, ~p"/installation/license")
      assert has_element?(view, "#enterprise-state", "Licensed")
      assert has_element?(view, "#enterprise-step-licensed", "ee-license-1")
      assert has_element?(view, "#enterprise-form")
    end

    test "shows a closed request's reason with its control characters as codes, and the form",
         c do
      :ok =
        Store.enterprise_state_changed(
          %{
            request_state(c.now, :closed)
            | reason: "We could not confirm the name.\u202E\e[2J"
          },
          c.now
        )

      {:ok, view, _html} = live(c.conn, ~p"/installation/license")
      assert has_element?(view, "#enterprise-state", "Closed")

      assert has_element?(
               view,
               "#enterprise-step-closed",
               "We could not confirm the name.<U+202E><U+001B>[2J"
             )

      refute has_element?(view, "#enterprise-step-decided")
      assert has_element?(view, "#enterprise-form")
    end
  end

  @tag evidence: "D-251"
  test "asks an unregistered installation to register before it asks for Enterprise", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    assert has_element?(view, "#enterprise-unregistered")
    refute has_element?(view, "#enterprise-form")
  end

  @tag evidence: "D-251"
  test "a license that allows no report offers no Enterprise request, and refuses one", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    admin = Scope.for_person(c.administrator)

    {:ok, _license} =
      Licensing.install(admin, sign(c.key, claims(c.sub, c.now, %{"report" => "none"})))

    # Also over an open request, whose state no report would move.
    :ok = Store.enterprise_state_changed(request_state(c.now, :waiting), c.now)

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    assert has_element?(view, "#enterprise-no-report")
    refute has_element?(view, "#enterprise-form")
    refute has_element?(view, "#enterprise-open")

    # The answer could never come: the decision and the license arrive with a report.
    ask = %{"legal_name" => "Kestrow Ltd", "country" => "PL"}
    assert Licensing.request_enterprise(admin, ask) == {:error, :no_report}
  end

  # D-251, amended on 19 December 2026: while an EE license is in force, a request asks for the
  # next period.
  @tag evidence: "D-251"
  test "an Enterprise license in force offers a request for the next period, and sends it", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    admin = Scope.for_person(c.administrator)

    {:ok, _license} = Licensing.install(admin, sign(c.key, ee_claims(c.sub, c.now)))

    :ok =
      Store.enterprise_state_changed(%{request_state(c.now, :licensed) | license: "ee-1"}, c.now)

    expect(ClientMock, :enterprise_request, fn _server, _request, _opts ->
      {:ok, %{request_state(c.now, :waiting) | id: "request-2"}}
    end)

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    assert has_element?(view, "#enterprise-next-period", "the next period")
    refute has_element?(view, "#enterprise-next-step")

    view
    |> form("#enterprise-form", enterprise: %{legal_name: "Kestrow Ltd", country: "PL"})
    |> render_submit()

    assert has_element?(view, "#enterprise-state", "Waiting for a decision")
    assert has_element?(view, "#enterprise-open")
  end

  @tag evidence: "D-251"
  test "an Enterprise license that allows no report offers no request for the next period", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    admin = Scope.for_person(c.administrator)

    {:ok, _license} =
      Licensing.install(admin, sign(c.key, Map.put(ee_claims(c.sub, c.now), "report", "none")))

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    assert has_element?(view, "#enterprise-no-report")
    refute has_element?(view, "#enterprise-form")

    # Refused before any call: no ClientMock expectation.
    ask = %{"legal_name" => "Kestrow Ltd", "country" => "PL"}
    assert Licensing.request_enterprise(admin, ask) == {:error, :no_report}
  end

  test "a Community license in force asks for Enterprise, not for a next period", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)

    {:ok, _license} =
      Licensing.install(Scope.for_person(c.administrator), sign(c.key, claims(c.sub, c.now)))

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    assert has_element?(view, "#enterprise-form")
    refute has_element?(view, "#enterprise-next-period")
  end

  @tag evidence: "D-251"
  test "says what to do when the license server holds no Community license for the installation",
       c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    admin = Scope.for_person(c.administrator)
    {:ok, _license} = Licensing.install(admin, sign(c.key, claims(c.sub, c.now)))

    expect(ClientMock, :enterprise_request, fn _server, _request, _opts ->
      {:error, {:refused, "no_community_license"}}
    end)

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    view
    |> form("#enterprise-form", enterprise: %{legal_name: "Kestrow Ltd", country: "PL"})
    |> render_submit()

    assert has_element?(view, "#enterprise-sent-result", "select Check now")
    refute has_element?(view, "#enterprise-sent-result", "no_community_license")
  end

  defp request_state(now, state) do
    %{
      id: "request-1",
      state: state,
      asked_at: now,
      decide_by: now + 2 * @day,
      license_by: nil,
      license: nil,
      reason: nil
    }
  end

  defp day(unix), do: unix |> DateTime.from_unix!() |> Calendar.strftime("%Y-%m-%d %H:%M")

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
