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
  alias Ehos.ExampleFeature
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
    stub(ReleaseMock, :features, fn -> [ExampleFeature.feature("sso")] end)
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

  # #2747, #2749: a button that opens the license server, the code to compare, the identifier
  # beside it, ehosctl named, and a waiting state that says so.
  test "registers: shows the waiting state with the code, a button to the server and ehosctl",
       c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)

    mock_device_authorization(2)

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    assert has_element?(view, "#license-ehosctl", "ehosctl license register")
    view |> element("#register-license") |> render_click()

    assert has_element?(view, "#flash-info", "KQTR-WMZB")
    assert has_element?(view, "#license-waiting", "Waiting for the license server")
    assert has_element?(view, "#license-user-code", "KQTR-WMZB")
    assert has_element?(view, "#license-registration-identifier", c.sub)
    assert has_element?(view, "#license-registration-ends", "UTC")
    # While a code waits, ehosctl is named with what it does to that code.
    refute has_element?(view, "#license-ehosctl")
    assert has_element?(view, "#license-ehosctl-waiting", "stops asking about the code above")
    refute_push_event(view, "license:show-registration", %{})

    assert has_element?(
             view,
             ~s(a#license-verification[target="_blank"][href="https://get-license.empowered.house/register?code=KQTR-WMZB"]),
             "Open the license server"
           )

    # While the code waits, a new one is offered only with a warning that names the old one.
    refute has_element?(view, "#register-license")

    assert has_element?(
             view,
             ~s(#restart-registration[data-confirm*="EHOS stops asking about the code KQTR-WMZB"]),
             "Start again with a new code"
           )

    # A second click keeps the one reread the first scheduled, rather than start another.
    reread = :sys.get_state(view.pid).socket.assigns.reread
    assert is_reference(reread)
    view |> element("#restart-registration") |> render_click()
    assert :sys.get_state(view.pid).socket.assigns.reread == reread
  end

  # #2762: a person who starts again replaces only the code that the page showed.
  test "Start again keeps a code that another person started after the page showed its own", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    mock_device_authorization(2)
    {:ok, _registration} = Licensing.register(Scope.for_person(c.administrator))
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    assert has_element?(view, "#license-user-code", "KQTR-WMZB")

    # Meanwhile, another administrator starts a new code, as `ehosctl license register` does.
    %{} =
      Store.start_registration(
        %{Store.registration() | user_code: "BCDF-GHJK"}
        |> Map.from_struct()
      )

    view |> element("#restart-registration") |> render_click()

    assert has_element?(view, "#flash-error", "Another person started a new code")
    assert has_element?(view, "#license-user-code", "BCDF-GHJK")
  end

  test "Check now while a registration waits asks the license server, and says it still waits",
       c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    mock_device_authorization(1)
    {:ok, _registration} = Licensing.register(Scope.for_person(c.administrator))
    :ok = Store.registration_changed("device-code", next_poll_at: c.now - 1)
    mock_token({:error, {:refused, "authorization_pending"}})

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    view |> element("#check-registration") |> render_click()

    assert has_element?(view, "#flash-info", "has not sent the license for the code KQTR-WMZB")
    assert has_element?(view, "#license-waiting")
  end

  # The interval the license server sets holds for Check now too: before it passes, no call.
  test "Check now before the interval has passed asks nothing, and says the code still waits",
       c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    mock_device_authorization(1)
    {:ok, _registration} = Licensing.register(Scope.for_person(c.administrator))

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    view |> element("#check-registration") |> render_click()

    assert has_element?(view, "#flash-info", "has not sent the license for the code KQTR-WMZB")
    refute has_element?(view, "#flash-info", "sent the report")
  end

  test "Check now while a registration waits shows the license that the server sent", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    mock_device_authorization(1)
    {:ok, _registration} = Licensing.register(Scope.for_person(c.administrator))
    :ok = Store.registration_changed("device-code", next_poll_at: c.now - 1)
    mock_token({:ok, sign(c.key, claims(c.sub, c.now))})

    mock_report(fn _server, _report, _opts ->
      {:ok, %{licenses: [], revoked_licenses: [], revoked_keys: [], enterprise_request: nil}}
    end)

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    view |> element("#check-registration") |> render_click()

    assert has_element?(view, "#flash-info", "The installation is registered.")
    assert has_element?(view, "#license-registered", "The installation is registered.")
    refute has_element?(view, "#license-waiting")
  end

  test "with a license in force, says the installation is registered and offers Register under Advanced",
       c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    admin = Scope.for_person(c.administrator)
    {:ok, _license} = Licensing.install(admin, sign(c.key, claims(c.sub, c.now)))
    mock_device_authorization(2)

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    assert has_element?(view, "#license-registered", "holds a license in force")
    refute has_element?(view, "#register-license")
    assert has_element?(view, "#license-advanced #check-license")
    assert has_element?(view, "#license-advanced #license-report-extent")
    assert has_element?(view, "#enterprise-next-step", "Next step")

    assert has_element?(
             view,
             ~s(#register-again[data-confirm*="the license server forgets this installation"])
           )

    assert has_element?(
             view,
             ~s(#register-again[data-confirm*="the reason of a closed Enterprise request on this page"])
           )

    view |> element("#license-advanced #register-again") |> render_click()

    assert has_element?(view, "#flash-info", "KQTR-WMZB")
    assert has_element?(view, "#license-waiting")
    assert has_element?(view, "#license-user-code", "KQTR-WMZB")
    # The page scrolls to the code only after Register again, not on any render.
    assert_push_event(view, "license:show-registration", %{})

    # While its code waits, Register again says that EHOS stops asking about that code.
    assert has_element?(
             view,
             ~s(#register-again[data-confirm*="stops asking about the code KQTR-WMZB"])
           )

    # A second Register again replaces the code already shown, and scrolls to it again.
    view |> element("#license-advanced #register-again") |> render_click()
    assert_push_event(view, "license:show-registration", %{})

    # Check now beside the code also sends the report, and says both.
    mock_report(fn _server, _report, _opts ->
      {:ok, %{licenses: [], revoked_licenses: [], revoked_keys: [], enterprise_request: nil}}
    end)

    view |> element("#check-registration") |> render_click()

    assert has_element?(view, "#flash-info", "EHOS sent the report")
    assert has_element?(view, "#flash-info", "has not sent the license for the code KQTR-WMZB")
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

  test "Check now shows the content of the last report, copies it as sent, and a failure leaves the license",
       c do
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
    # The signed report is copied, not shown; its content is shown as JSON in a frame.
    assert has_element?(
             view,
             ~s(#copy-license-report[data-value="#{report}"]),
             "Copy the signed report"
           )

    refute has_element?(view, "#license-report-body")
    refute view |> element("#license-report-state") |> render() |> page_text() =~ report
    assert has_element?(view, "#license-report-claims .json-key", ~s("license"))

    assert has_element?(
             view,
             "#license-report-claims .json-string",
             ~s("https://get-license.empowered.house")
           )

    assert has_element?(view, "#license-report-last", "EHOS could not connect")
    assert has_element?(view, "#check-license-explained", "Send the report now")
    assert has_element?(view, "#register-again-explained", "server forgets this installation")
    assert has_element?(view, "#register-again-explained", "asks for it on this page")

    assert has_element?(
             view,
             "#register-again-explained",
             "the reason of a closed Enterprise request"
           )

    assert has_element?(view, "#license-state", "Community")
  end

  test "a last report whose content EHOS cannot read is still there to copy", c do
    :ok = Store.report_changed(body: "not-a-report", sent_at: c.now, result: "ok")
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    assert has_element?(view, "#license-report-unreadable")
    refute has_element?(view, "#license-report-claims")
    assert has_element?(view, ~s(#copy-license-report[data-value="not-a-report"]))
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
         unregistered no_report upgrade invalid_report online_report_none online_lifetime
         online_not_from_report)a ++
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

  # D-251: the License page asks for Enterprise, and shows the request's state as a timeline.
  describe "Enterprise" do
    @describetag evidence: "D-251"

    setup c do
      stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)

      {:ok, _license} =
        Licensing.install(Scope.for_person(c.administrator), sign(c.key, claims(c.sub, c.now)))

      :ok
    end

    test "the button opens the license server's page with a token, and says what to do next",
         c do
      {:ok, view, _html} = live(c.conn, ~p"/installation/license")
      refute has_element?(view, "#enterprise-timeline")
      assert has_element?(view, "#request-enterprise[phx-hook]", "Ask for Enterprise")

      render_hook(view, "open_enterprise_page", %{})

      assert_reply(view, %{url: "https://get-license.empowered.house/enterprise#" <> token})

      assert %{"typ" => "ehos-enterprise-page+jwt"} =
               token |> JOSE.JWS.peek_protected() |> Jason.decode!()

      assert has_element?(view, "#flash-info", "the request shows here")
      # The request is the page's: its state comes with a report, not from the button.
      refute has_element?(view, "#enterprise-timeline")
      # #2750: the panel offers to check now, and the next report is due within 15 minutes.
      assert has_element?(view, "#enterprise-check-now", "Check now")
      assert Store.report().next_at <= c.now + 15 * 60 + 5
    end

    # #2750: back from the license server's page, the console checks once, and the request sent
    # there, here already licensed, shows at once.
    test "back from the license server's page, a report brings the request and its license", c do
      ee = ee_claims(c.sub, c.now)

      licensed = %{request_state(c.now, :licensed) | license: ee["jti"]}

      mock_report(fn _server, _report, _opts ->
        {:ok,
         %{
           licenses: [sign(c.key, ee)],
           revoked_licenses: [],
           revoked_keys: [],
           enterprise_request: licensed
         }}
      end)

      {:ok, view, _html} = live(c.conn, ~p"/installation/license")
      render_hook(view, "open_enterprise_page", %{})
      render_hook(view, "enterprise_page_returned", %{})

      assert has_element?(view, "#license-state", "Enterprise")
      assert has_element?(view, "#enterprise-until", "Enterprise is in force until")
    end

    test "an hour after the page opened, the panel no longer waits for a request", c do
      {:ok, view, _html} = live(c.conn, ~p"/installation/license")
      render_hook(view, "open_enterprise_page", %{})
      %{asked: first} = :sys.get_state(view.pid).socket.assigns
      render_hook(view, "open_enterprise_page", %{})
      %{asked: second} = :sys.get_state(view.pid).socket.assigns

      # The hour of the first Ask ends nothing: a second Ask started its own.
      send(view.pid, {:asked, first})
      assert has_element?(view, "#enterprise-check")

      send(view.pid, {:asked, second})
      refute has_element?(view, "#enterprise-check")
    end

    test "a return to the tab before the page opened here sends no report", c do
      {:ok, view, _html} = live(c.conn, ~p"/installation/license")
      render_hook(view, "enterprise_page_returned", %{})

      assert Store.report().sent_at == nil
      assert has_element?(view, "#request-enterprise")
    end

    test "a check that failed says so", c do
      :ok = Store.enterprise_state_changed(request_state(c.now, :waiting), c.now)
      :ok = Store.report_changed(body: "report", sent_at: c.now, result: "unreachable")

      {:ok, view, _html} = live(c.conn, ~p"/installation/license")

      assert has_element?(view, "#enterprise-checked", "EHOS could not check at")
    end

    test "with an open request, offers Check now with the time of the last check, and no request",
         c do
      :ok = Store.enterprise_state_changed(request_state(c.now, :accepted), c.now)
      :ok = Store.report_changed(body: "report", sent_at: c.now, result: "ok")

      {:ok, view, _html} = live(c.conn, ~p"/installation/license")

      assert has_element?(view, "#enterprise-check-now", "Check now")
      assert has_element?(view, "#enterprise-checked", "EHOS checked at #{day(c.now)} UTC.")
      assert has_element?(view, "#enterprise-checked", "every 15 minutes")
      refute has_element?(view, "#request-enterprise")
      refute has_element?(view, "#enterprise-ask")
    end

    test "a refusal answers no address, so the tab closes, and says why", c do
      {:ok, view, _html} = live(c.conn, ~p"/installation/license")
      stub(ServerMock, :address, fn -> nil end)

      render_hook(view, "open_enterprise_page", %{})

      assert_reply(view, reply)
      assert reply == %{}
      assert has_element?(view, "#flash-error", "no address of the license server")
    end

    test "a blocked tab signs nothing, records nothing, and says what to do", c do
      {:ok, view, _html} = live(c.conn, ~p"/installation/license")
      recorded = Repo.aggregate(Ehos.Audit.Event, :count)

      render_hook(view, "enterprise_tab_blocked", %{})

      assert has_element?(view, "#flash-error", "Allow pop-ups for this console")
      assert Repo.aggregate(Ehos.Audit.Event, :count) == recorded
    end

    test "shows the request waiting for a decision, and no button while it is open", c do
      :ok = Store.enterprise_state_changed(request_state(c.now, :waiting), c.now)

      {:ok, view, _html} = live(c.conn, ~p"/installation/license")

      assert has_element?(view, "#enterprise-state", "Waiting for a decision")

      assert has_element?(
               view,
               "#enterprise-step-asked",
               "This installation asked for Enterprise on"
             )

      # D-254: the deadlines are EmpoweredHouse's internal targets, which the page does not show.
      refute has_element?(view, "#enterprise-timeline", day(c.now + 2 * @day))
      refute has_element?(view, "#enterprise-step-agreed", "agreed the terms.")
      refute has_element?(view, "#enterprise-ask")
      assert has_element?(view, "#enterprise-open")
      refute has_element?(view, "#enterprise-next-step")
    end

    test "shows each state of the request with whether the terms are agreed, and no deadline",
         c do
      license_by = c.now + 3 * @day
      accepted = %{request_state(c.now, :accepted) | license_by: license_by}

      :ok = Store.enterprise_state_changed(accepted, c.now)

      {:ok, view, _html} = live(c.conn, ~p"/installation/license")
      assert has_element?(view, "#enterprise-state", "Accepted")

      assert has_element?(
               view,
               "#enterprise-step-decided",
               "writes to the email of the registration"
             )

      assert has_element?(view, "#enterprise-step-agreed", "agree the terms, such as")

      :ok = Store.enterprise_state_changed(%{accepted | terms_agreed: true}, c.now)

      {:ok, view, _html} = live(c.conn, ~p"/installation/license")
      assert has_element?(view, "#enterprise-step-agreed", "agreed the terms.")
      refute has_element?(view, "#enterprise-timeline", day(license_by))

      ee = ee_claims(c.sub, c.now)
      {:ok, _license} = Licensing.install(Scope.for_person(c.administrator), sign(c.key, ee))

      :ok =
        Store.enterprise_state_changed(
          %{
            request_state(c.now, :licensed)
            | license_by: license_by,
              license: ee["jti"]
          },
          c.now
        )

      # #2751: once licensed, the panel says what is in force, not the request's way.
      {:ok, view, _html} = live(c.conn, ~p"/installation/license")
      assert has_element?(view, "#enterprise-in-force")
      refute has_element?(view, "#enterprise-timeline")
      refute has_element?(view, "#enterprise-state")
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
      assert has_element?(view, "#enterprise-ask")
    end
  end

  # #2744: the license server erased the installation, and its answer revoked both licenses.
  @tag evidence: "D-251"
  test "after its licenses are revoked, shows no registration and no request, and offers to register",
       c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    admin = Scope.for_person(c.administrator)
    ce = claims(c.sub, c.now)
    ee = ee_claims(c.sub, c.now)
    {:ok, _license} = Licensing.install(admin, sign(c.key, ce))
    {:ok, _license} = Licensing.install(admin, sign(c.key, ee))
    registered(c.now)

    :ok =
      Store.enterprise_state_changed(
        %{request_state(c.now, :licensed) | license: ee["jti"]},
        c.now
      )

    :ok = Store.revoke(:jti, ce["jti"])
    :ok = Store.revoke(:jti, ee["jti"], ee["exp"])

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    assert has_element?(view, "#license-state", "Unregistered")
    assert has_element?(view, "#register-license")
    refute has_element?(view, "#license-registration")
    refute has_element?(view, "#enterprise-state")
    refute has_element?(view, "#enterprise-timeline")
    assert has_element?(view, "#enterprise-unregistered")
  end

  @tag evidence: "D-251"
  test "registered again, shows one badge and offers Enterprise over a request whose license is gone",
       c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)

    {:ok, _license} =
      Licensing.install(Scope.for_person(c.administrator), sign(c.key, claims(c.sub, c.now)))

    :ok =
      Store.enterprise_state_changed(
        %{request_state(c.now, :licensed) | license: "revoked-ee"},
        c.now
      )

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    assert has_element?(view, "#enterprise-next-step")
    refute has_element?(view, "#enterprise-state")
    refute has_element?(view, "#enterprise-timeline")
    assert has_element?(view, "#enterprise-ask")
  end

  # #2744: the steps after "Asked" carry no time in the protocol, so the timeline shows only the
  # day of the request, in its text.
  @tag evidence: "D-251"
  test "the timeline says the day of the request, and no time beside a step", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)

    {:ok, _license} =
      Licensing.install(Scope.for_person(c.administrator), sign(c.key, claims(c.sub, c.now)))

    asked = ~U[2026-12-21 20:37:00Z]

    :ok =
      Store.enterprise_state_changed(
        request_state(DateTime.to_unix(asked), :waiting),
        c.now
      )

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    assert has_element?(
             view,
             "#enterprise-step-asked",
             "asked for Enterprise on 21 December 2026, UTC."
           )

    refute has_element?(view, "#enterprise-timeline", "20:37")
  end

  @tag evidence: "D-251"
  test "asks an unregistered installation to register before it asks for Enterprise", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    assert has_element?(view, "#enterprise-unregistered")
    refute has_element?(view, "#enterprise-ask")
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
    refute has_element?(view, "#enterprise-ask")
    refute has_element?(view, "#enterprise-open")

    # The answer could never come: the decision and the license arrive with a report.
    assert Licensing.enterprise_page(admin) == {:error, :no_report}
  end

  # D-251, amended on 19 December 2026: while an EE license is in force, a request asks for the
  # next period.
  @tag evidence: "D-251"
  # #2751: the panel of a licensed installation says until when Enterprise is in force and the
  # features it turns on; a renewal opens 60 days before the end.
  test "59 days before Enterprise ends, the panel offers to renew it", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    install(c, ee_claims(c.sub, c.now, exp: c.now + 59 * @day))

    :ok =
      Store.enterprise_state_changed(%{request_state(c.now, :licensed) | license: "ee-1"}, c.now)

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    assert has_element?(view, "#enterprise-until", "Enterprise is in force until")
    assert has_element?(view, "#enterprise-until", "sso")
    assert has_element?(view, "#enterprise-in-force-badge", "In force")
    assert has_element?(view, "#enterprise-next-period", "the next period")
    assert has_element?(view, "#renew-enterprise", "Renew Enterprise")
    assert has_element?(view, "#license-renewal", "You can renew Enterprise now.")
    refute has_element?(view, "#enterprise-timeline")
    refute has_element?(view, "#enterprise-ask")
    refute has_element?(view, "#enterprise-next-step")
  end

  test "without a license server, the summary says to install the next license from a file", c do
    stub(ServerMock, :address, fn -> nil end)
    install(c, ee_claims(c.sub, c.now, exp: c.now + 59 * @day))

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    assert has_element?(
             view,
             "#license-renewal",
             "Install the next Enterprise license from a file before Enterprise ends."
           )

    refute has_element?(view, "#license-enterprise")
  end

  test "a renewal asked while Enterprise is in force shows its way until it is licensed", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    install(c, ee_claims(c.sub, c.now, exp: c.now + 59 * @day))
    :ok = Store.enterprise_state_changed(request_state(c.now, :waiting), c.now)

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    assert has_element?(view, "#enterprise-in-force-badge")
    assert has_element?(view, "#enterprise-timeline")
    assert has_element?(view, "#enterprise-open")
    refute has_element?(view, "#renew-enterprise")
  end

  test "a renewal closed while Enterprise is in force shows why, and offers to renew again", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    install(c, ee_claims(c.sub, c.now, exp: c.now + 59 * @day))
    :ok = Store.enterprise_state_changed(request_state(c.now, :closed), c.now)

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    assert has_element?(view, "#enterprise-state", "Closed")
    assert has_element?(view, "#enterprise-timeline")
    assert has_element?(view, "#renew-enterprise")
  end

  test "61 days before Enterprise ends, the panel says from when it may be renewed", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    install(c, ee_claims(c.sub, c.now, exp: c.now + 61 * @day))

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    renewal_from = (c.now + 1 * @day) |> DateTime.from_unix!() |> Calendar.strftime("%-d %B %Y")

    assert has_element?(
             view,
             "#enterprise-renewal-later",
             "You can renew Enterprise from #{renewal_from}"
           )

    assert has_element?(view, "#license-renewal", "Opens on #{renewal_from}.")
    refute has_element?(view, "#renew-enterprise")
  end

  test "after Enterprise lapsed with no license server, the summary says to install a file", c do
    stub(ServerMock, :address, fn -> nil end)
    stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(c.now - 3 * @day) end)
    install(c, ee_claims(c.sub, c.now - 30 * @day, exp: c.now - 2 * @day))
    install(c, claims(c.sub, c.now - 30 * @day))
    stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(c.now) end)

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")

    assert has_element?(
             view,
             "#license-renewal",
             "Enterprise has ended. Install a new Enterprise license from a file."
           )
  end

  test "after Enterprise lapsed, the panel says when it ended and offers to ask again", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(c.now - 3 * @day) end)
    install(c, ee_claims(c.sub, c.now - 30 * @day, exp: c.now - 2 * @day))
    install(c, claims(c.sub, c.now - 30 * @day))
    stub(Ehos.ClockMock, :utc_now, fn -> DateTime.from_unix!(c.now) end)

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    assert has_element?(view, "#enterprise-lapsed", "The Enterprise license ended on")
    assert has_element?(view, "#request-enterprise")
    assert has_element?(view, "#license-renewal", "Enterprise has ended.")
  end

  @tag evidence: "D-251"
  test "an Enterprise license that allows no report offers no request for the next period", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
    admin = Scope.for_person(c.administrator)

    {:ok, _license} =
      Licensing.install(admin, sign(c.key, Map.put(ee_claims(c.sub, c.now), "report", "none")))

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    assert has_element?(view, "#enterprise-no-report")
    refute has_element?(view, "#enterprise-ask")

    assert Licensing.enterprise_page(admin) == {:error, :no_report}
  end

  test "a Community license in force asks for Enterprise, not for a next period", c do
    stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)

    {:ok, _license} =
      Licensing.install(Scope.for_person(c.administrator), sign(c.key, claims(c.sub, c.now)))

    {:ok, view, _html} = live(c.conn, ~p"/installation/license")
    assert has_element?(view, "#enterprise-ask")
    refute has_element?(view, "#enterprise-next-period")
  end

  defp request_state(now, state) do
    %{
      id: "request-1",
      state: state,
      asked_at: now,
      terms_agreed: state == :licensed,
      decide_by: now + 2 * @day,
      license_by: nil,
      license: nil,
      reason: nil
    }
  end

  defp registered(now) do
    _registration =
      Store.start_registration(%{
        device_code: "device-code",
        user_code: "KQTR-WMZB",
        verification_uri: "https://get-license.empowered.house/register",
        interval: 5,
        next_poll_at: now + 5,
        expires_at: now + 900,
        started_at: now
      })

    :ok = Store.registration_changed("device-code", state: :registered)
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

  defp page_text(html), do: html |> LazyHTML.from_fragment() |> LazyHTML.text()

  defp mock_token(result), do: expect(ClientMock, :token, fn _server, _form, _opts -> result end)

  defp upload(view, token) do
    file =
      file_input(view, "#install-license-form", :license, [
        %{name: "license.jwt", content: token, type: "application/jwt"}
      ])

    render_upload(file, "license.jwt")
  end

  defp install(c, claims) do
    assert {:ok, _reading} =
             Licensing.install(Scope.for_person(c.administrator), sign(c.key, claims))
  end
end
