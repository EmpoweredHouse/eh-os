defmodule EhosWeb.PersonLive.SecondFactorsTest do
  # D-257: the page of a person's own second factors: a phone added with
  # its QR code, named again and removed, and new recovery codes shown once.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Phoenix.LiveViewTest
  import Ehos.SecondFactorFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.{MailboxCode, Scope}

  @moduletag evidence: "D-257"

  setup do
    %{person: person_fixture() |> set_password()}
  end

  # The page's sudo hook needs a person signed in: the live_session sends whoever is not to sign
  # in first, before the hook runs.
  test "sends someone who is not signed in to sign in, at the page and at its mailed link" do
    for path <- [~p"/account/second-factor", ~p"/account/second-factor/a-token"] do
      assert {:error, {:redirect, %{to: "/people/log-in"}}} = live(build_conn(), path)
    end
  end

  test "sends a sign-in older than 10 minutes to sign in again, at the page and at its link", c do
    token = session_token_with(c.person, {:password, nil})
    eleven_ago = DateTime.add(DateTime.utc_now(:second), -11, :minute)
    override_token_authenticated_at(token, eleven_ago)

    for path <- [~p"/account/second-factor", ~p"/account/second-factor/a-token"] do
      assert {:error, {:redirect, %{to: "/people/reauthenticate"}}} =
               build_conn()
               |> Phoenix.ConnTest.init_test_session(%{person_token: token})
               |> live(path)
    end
  end

  test "a link mailed to another person does not stand in for this person's mailbox", c do
    other = person_fixture() |> set_password()

    other_token = session_token_with(other, {:password, nil})
    {signed_in, _at} = Accounts.get_person_by_session_token(other_token)
    other_scope = Scope.for_person(signed_in)
    test_pid = self()

    :ok =
      Accounts.request_second_factor_link(other_scope, other_token, fn token ->
        send(test_pid, {:token, token})
        "https://console.example/account/second-factor/" <> token
      end)

    assert_received {:token, token}

    {:ok, lv, _html} = open(c.person, {:password, nil}, ~p"/account/second-factor/#{token}")

    assert has_element?(lv, "#mailbox-needed")
  end

  test "is the tab Second factor of the account, in the console for a person who may open it",
       c do
    Ehos.Authority.bind_member(c.person)
    {:ok, lv, _html} = open(c.person, {:password, nil})

    assert has_element?(lv, "#second-factors")
    assert has_element?(lv, ~s(a[href="/account/second-factor"]), "2FA")
    refute has_element?(lv, "#your-applications")
  end

  test "a person who may not open the console gets the page with a way back and out", c do
    {:ok, lv, _html} = open(c.person, {:password, nil})

    assert has_element?(lv, "#your-applications")
    assert has_element?(lv, "#log-out")
  end

  # #2913: a first factor needs the mailbox, so the page shows that step alone: a mailed link, or a
  # people manager's code. The buttons that add a factor show only after it.
  describe "a person with no second factor" do
    test "sees only the step for the mailbox: a mailed link, or a people manager's code", c do
      {:ok, lv, _html} = open(c.person, {:password, nil})

      assert has_element?(lv, "#no-factors")
      assert has_element?(lv, "#mailbox-needed #mail-link")
      assert has_element?(lv, "#mailbox-needed #mailbox-code-form")
      refute has_element?(lv, "#start-phone")
      refute has_element?(lv, "#start-passkey")

      # A crafted event opens no form before the mailbox.
      render_click(lv, "start_phone")
      render_click(lv, "start_passkey")
      refute has_element?(lv, "#new-phone")
      refute has_element?(lv, "#new-passkey")

      lv |> element("#mail-link") |> render_click()
      assert_received {:email, %Swoosh.Email{subject: "Set up 2FA" <> _}}

      # Where EHOS sends mail, a people manager gives no code: the refusal names the link.
      html = lv |> form("#mailbox-code-form", mailbox: %{code: "WRONGCODE1"}) |> render_submit()
      assert html =~ "Use the link that EHOS mails you, or ask the installation administrator."

      assert html =~
               "The installation administrator&#39;s code comes with a new password, and you sign in again on each device."
    end

    test "where EHOS sends no mail, is asked for a people manager's code alone", c do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
      {:ok, lv, _html} = open(c.person, {:password, nil})

      assert has_element?(lv, "#mailbox-needed #mailbox-code-form")
      refute has_element?(lv, "#mail-link")
    end

    test "adds a first phone after a people manager's code, and shows its codes once", c do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
      {:ok, lv, _html} = open(c.person, {:password, nil})

      lv
      |> form("#mailbox-code-form", mailbox: %{code: mailbox_code(c.person)})
      |> render_submit()

      refute has_element?(lv, "#mailbox-needed")
      assert has_element?(lv, "#mailbox-shown")
      assert has_element?(lv, "#start-passkey")
      assert has_element?(lv, "#start-phone", "Add an authenticator app")

      lv |> element("#start-phone") |> render_click()
      refute has_element?(lv, "#other-phones-stay")
      refute has_element?(lv, "#phone_form input[name='phone[mailbox_code]']")
      assert has_element?(lv, "svg#phone-qr path")
      secret = phone_secret(lv)

      lv
      |> form("#phone_form", phone: %{name: "Work phone", code: app_code(secret)})
      |> render_submit()

      assert has_element?(lv, "#recovery-codes li", ~r/^[A-Z2-9]/)
      assert lv |> element("#recovery-codes") |> render() =~ "does not show them again"
      assert [%{name: "Work phone"}] = factors(c.person)
      refute has_element?(lv, "#new-phone")
      refute has_element?(lv, "#mailbox-shown")

      # The session in use counts the code just given: the page goes on without a sign-in.
      lv |> element("#new-recovery-codes") |> render_click()
      assert has_element?(lv, "#recovery-codes")
    end

    test "refuses a wrong code, and stays at the step for the mailbox", c do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
      {:ok, lv, _html} = open(c.person, {:password, nil})
      _given = mailbox_code(c.person)

      html =
        lv |> form("#mailbox-code-form", mailbox: %{code: "WRONGCODE1"}) |> render_submit()

      assert html =~ "EHOS did not accept the code"
      assert html =~ "Ask a people manager for a new code."
      assert has_element?(lv, "#mailbox-needed")
      refute has_element?(lv, "#start-phone")
    end

    test "says when to try again past the limit of codes", c do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)

      Ehos.RateLimits.stub_hits(%{
        "accounts:mailbox_code_attempts:#{c.person.id}" => {:deny, 90_000}
      })

      {:ok, lv, _html} = open(c.person, {:password, nil})

      html = lv |> form("#mailbox-code-form", mailbox: %{code: "WRONGCODE1"}) |> render_submit()

      assert html =~ "Try again in 2 minutes."

      Ehos.RateLimits.stub_hits(%{
        "accounts:mailbox_code_attempts:#{c.person.id}" => {:deny, 30_000}
      })

      html = lv |> form("#mailbox-code-form", mailbox: %{code: "WRONGCODE1"}) |> render_submit()

      assert html =~ "Try again in 1 minute."
      assert has_element?(lv, "#mailbox-needed")
    end

    test "asks for the mailbox again when the code ends before the factor is added", c do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
      {:ok, lv, _html} = open(c.person, {:password, nil})

      lv
      |> form("#mailbox-code-form", mailbox: %{code: mailbox_code(c.person)})
      |> render_submit()

      lv |> element("#start-phone") |> render_click()
      secret = phone_secret(lv)

      # A new code ends the one the page holds.
      _newer = mailbox_code(c.person)

      html =
        lv
        |> form("#phone_form", phone: %{name: "Phone", code: app_code(secret)})
        |> render_submit()

      assert html =~ "The link or the code ended"
      assert has_element?(lv, "#mailbox-needed")
      refute has_element?(lv, "#new-phone")
      assert factors(c.person) == []
    end

    # A person given a code by a people manager, who then became an administrator of the platform,
    # needs a code from another administrator of the platform.
    test "asks for the mailbox again when the code no longer stands in for an administrator", c do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)

      {code, row} =
        MailboxCode.build(
          c.person,
          :second_factor,
          person_fixture().id,
          DateTime.utc_now(:second)
        )

      Ehos.Repo.insert!(row)
      {:ok, lv, _html} = open(c.person, {:password, nil})

      lv |> form("#mailbox-code-form", mailbox: %{code: code}) |> render_submit()
      lv |> element("#start-phone") |> render_click()
      secret = phone_secret(lv)
      Ehos.AuthorityFixtures.bind_role(c.person, "ehos.administrator")

      html =
        lv
        |> form("#phone_form", phone: %{name: "Phone", code: app_code(secret)})
        |> render_submit()

      assert html =~ "A person who is not an administrator of the platform gave you the code."

      assert html =~
               "An administrator of the platform asks another administrator of the platform."

      assert has_element?(lv, "#mailbox-needed #mailbox-code-form")
      refute has_element?(lv, "#new-phone")
      assert factors(c.person) == []
    end

    # The mailed link opens this page with its token, in the browser that asked for it, and the
    # phone is then added without a code from a people manager.
    test "the mailed link opens the page, which then adds the first phone", c do
      keep = session_token_with(c.person, {:password, nil})
      {:ok, lv, _html} = open_with(keep)
      lv |> element("#mail-link") |> render_click()
      assert_received {:email, %Swoosh.Email{text_body: body}}

      [path] =
        Regex.run(~r{#{Regex.escape(EhosWeb.Endpoint.url())}(/account/second-factor/\S+)}, body,
          capture: :all_but_first
        )

      {:ok, lv, _html} = open_with(keep, path)
      refute has_element?(lv, "#mailbox-needed")
      assert has_element?(lv, "#mailbox-shown")

      lv |> element("#start-phone") |> render_click()
      secret = phone_secret(lv)

      lv
      |> form("#phone_form", phone: %{name: "Phone", code: app_code(secret)})
      |> render_submit()

      assert [%{name: "Phone"}] = factors(c.person)
    end

    # #2943: the link works only in the session that asked for it. Another session of the person
    # is told where to open it, and does not use it up.
    test "the mailed link, opened in another session, is refused there and still works in the session that asked",
         c do
      asked_in = session_token_with(c.person, {:password, nil})
      {:ok, lv, _html} = open_with(asked_in)
      lv |> element("#mail-link") |> render_click()
      assert_received {:email, %Swoosh.Email{text_body: body}}

      [path] =
        Regex.run(~r{#{Regex.escape(EhosWeb.Endpoint.url())}(/account/second-factor/\S+)}, body,
          capture: :all_but_first
        )

      {:ok, elsewhere, _html} = open(c.person, {:password, nil}, path)

      assert has_element?(elsewhere, "#mailbox-needed #link-another-session")
      assert has_element?(elsewhere, "#mailbox-needed #mail-link")
      refute has_element?(elsewhere, "#start-phone")

      {:ok, lv, _html} = open_with(asked_in, path)
      refute has_element?(lv, "#mailbox-needed")
      assert has_element?(lv, "#start-phone")
    end

    test "a link opened in another session, where EHOS sends no mail, names no button to mail one",
         c do
      asked_in = session_token_with(c.person, {:password, nil})
      token = second_factor_link(c.person, asked_in)
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)

      {:ok, lv, _html} = open(c.person, {:password, nil}, ~p"/account/second-factor/#{token}")

      assert has_element?(lv, "#link-another-session")
      refute has_element?(lv, "#link-another-session", "Mail me a link")
    end

    test "a link that ended or was used says to ask for a new one", c do
      keep = session_token_with(c.person, {:password, nil})
      {:ok, lv, _html} = open_with(keep, ~p"/account/second-factor/a-token")

      assert has_element?(lv, "#mailbox-needed #link-ended")
      refute has_element?(lv, "#link-another-session")
    end

    # A reissue keeps the sign-in: the token this session was reissued from ends with the first
    # phone, but the page that shows the recovery codes stays open.
    test "keeps the page of the sign-in in use open when it ends the token it was reissued from",
         c do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
      sign_in = Ecto.UUID.generate()
      older = session_token_with(c.person, {:password, nil}, sign_in)
      keep = session_token_with(c.person, {:password, nil}, sign_in)
      EhosWeb.Endpoint.subscribe("people_sessions:sign_in:#{sign_in}")
      EhosWeb.Endpoint.subscribe("people_sessions:#{Base.url_encode64(older)}")
      {:ok, lv, _html} = open_with(keep)

      lv
      |> form("#mailbox-code-form", mailbox: %{code: mailbox_code(c.person)})
      |> render_submit()

      lv |> element("#start-phone") |> render_click()
      secret = phone_secret(lv)

      lv
      |> form("#phone_form", phone: %{name: "Phone", code: app_code(secret)})
      |> render_submit()

      assert has_element?(lv, "#recovery-codes li")

      assert_received %Phoenix.Socket.Broadcast{
        event: "disconnect",
        topic: "people_sessions:" <> _
      }

      refute_received %Phoenix.Socket.Broadcast{topic: "people_sessions:sign_in:" <> _}
    end

    test "a refused code from the app adds nothing and keeps the name", c do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
      {:ok, lv, _html} = open(c.person, {:password, nil})

      lv
      |> form("#mailbox-code-form", mailbox: %{code: mailbox_code(c.person)})
      |> render_submit()

      lv |> element("#start-phone") |> render_click()
      secret = phone_secret(lv)

      html =
        lv
        |> form("#phone_form", phone: %{name: "Phone", code: wrong_app_code(secret)})
        |> render_submit()

      assert html =~ "The code is not correct"
      assert lv |> element("#phone_name") |> render() =~ ~s(value="Phone")
      assert factors(c.person) == []
    end
  end

  describe "a person who has a phone" do
    setup c do
      second_factor_fixture(c.person)
      [factor] = factors(c.person)
      %{factor: factor}
    end

    # #2896: one phone is a list of one row, and the button says that it adds a phone to it.
    test "shows it as a row of the list, and adds another phone beside it", c do
      {:ok, lv, _html} = open(c.person, {:password, :totp})
      added = Calendar.strftime(c.factor.inserted_at, "%Y-%m-%d %H:%M")

      assert has_element?(lv, "#factor-list #factor-#{c.factor.id}", "Phone")
      assert has_element?(lv, "#factor-#{c.factor.id}", added)
      assert has_element?(lv, "#factor-#{c.factor.id} #remove-#{c.factor.id}")
      refute has_element?(lv, "#rename-#{c.factor.id}")
      assert has_element?(lv, "#start-phone", "Add another authenticator app")

      lv |> element("#start-phone") |> render_click()

      assert has_element?(lv, "#other-phones-stay")
      assert has_element?(lv, "#factor-#{c.factor.id}")
    end

    test "names it again", c do
      {:ok, lv, _html} = open(c.person, {:password, :totp})

      lv |> element("#edit-name-#{c.factor.id}") |> render_click()

      lv
      |> form("#rename-#{c.factor.id}", factor: %{id: c.factor.id, name: "Old phone"})
      |> render_submit()

      assert [%{name: "Old phone"}] = factors(c.person)
      refute has_element?(lv, "#rename-#{c.factor.id}")
      assert has_element?(lv, "#factor-#{c.factor.id}", "Old phone")
    end

    # A phone that another tab removed leaves no rename form open for it.
    test "closes the rename form of a phone that is gone", c do
      token = session_token_with(c.person, {:password, :totp})
      {:ok, lv, _html} = open_with(token)
      {:ok, other, _html} = open_with(token)

      lv |> element("#edit-name-#{c.factor.id}") |> render_click()
      other |> element("#remove-#{c.factor.id}") |> render_click()

      html =
        lv
        |> form("#rename-#{c.factor.id}", factor: %{id: c.factor.id, name: "Old phone"})
        |> render_submit()

      assert html =~ "This passkey or authenticator app is not one of yours"
      refute has_element?(lv, "#rename-#{c.factor.id}")
      assert has_element?(lv, "#no-factors")
    end

    test "drops the row of a phone that another tab removed when it is removed again", c do
      token = session_token_with(c.person, {:password, :totp})
      {:ok, lv, _html} = open_with(token)
      {:ok, other, _html} = open_with(token)

      other |> element("#remove-#{c.factor.id}") |> render_click()
      html = lv |> element("#remove-#{c.factor.id}") |> render_click()

      assert html =~ "This passkey or authenticator app is not one of yours"
      refute has_element?(lv, "#factor-#{c.factor.id}")
    end

    test "offers no other phone once the person has as many as EHOS allows", c do
      for _ <- 2..Accounts.own_second_factor_limits().phones, do: second_factor_fixture(c.person)
      {:ok, lv, _html} = open(c.person, {:password, :totp})

      refute has_element?(lv, "#start-phone")
      assert has_element?(lv, "#phones-at-limit")
    end

    test "removes it", c do
      {:ok, lv, _html} = open(c.person, {:password, :totp})

      lv |> element("#remove-#{c.factor.id}") |> render_click()

      assert factors(c.person) == []
      assert has_element?(lv, "#no-factors")
    end

    test "makes new recovery codes", c do
      {:ok, lv, _html} = open(c.person, {:password, :totp})

      lv |> element("#new-recovery-codes") |> render_click()

      assert lv
             |> element("#recovery-codes")
             |> render()
             |> LazyHTML.from_fragment()
             |> LazyHTML.query("li")
             |> Enum.count() == 10
    end

    # #2831: a phone under the key in use would stop working when the database's key comes back.
    test "adds no phone while EHOS runs with another key than the database's", c do
      {:ok, lv, _html} = open(c.person, {:password, :totp})

      under_another_key(c.factor)

      lv |> element("#start-phone") |> render_click()
      secret = phone_secret(lv)

      html =
        lv
        |> form("#phone_form", phone: %{name: "New phone", code: app_code(secret)})
        |> render_submit()

      assert html =~ "runs with another 2FA key"
      assert [%{name: name}] = factors(c.person)
      refute name == "New phone"
    end

    test "is sent to sign in again after a sign-in without the code", c do
      assert {:error, {:redirect, %{to: "/people/reauthenticate"}}} =
               open(c.person, {:password, nil})
    end
  end

  describe "a passkey" do
    test "names a passkey in a refused name, not a phone", c do
      second_factor_fixture(c.person)
      passkey_fixture(c.person)
      passkey = Enum.find(factors(c.person), &(&1.kind == :passkey))
      {:ok, lv, _html} = open(c.person, {:password, :totp})

      lv |> element("#edit-name-#{passkey.id}") |> render_click()

      html =
        lv
        |> form("#rename-#{passkey.id}",
          factor: %{id: passkey.id, name: String.duplicate("a", 200)}
        )
        |> render_submit()

      assert html =~ "Give the passkey a name of"
    end

    test "is added as a first factor after a people manager's code, with the warning first", c do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
      {:ok, lv, _html} = open(c.person, {:password, nil})

      lv
      |> form("#mailbox-code-form", mailbox: %{code: mailbox_code(c.person)})
      |> render_submit()

      lv |> element("#start-passkey") |> render_click()
      assert has_element?(lv, "#passkey-shared-account")
      assert has_element?(lv, "#passkey_form[phx-hook='Passkey'][data-passkey='register']")
      refute has_element?(lv, "#passkey_form input[name='passkey[mailbox_code]']")

      registration = make_passkey(lv, Ehos.SoftAuthenticator.new())
      render_hook(lv, "add_passkey", Map.put(registration, "name", "Laptop"))

      assert has_element?(lv, "#recovery-codes li")
      assert [%{name: "Laptop", kind: :passkey} = factor] = factors(c.person)
      assert has_element?(lv, "#factor-#{factor.id} td:nth-child(2)", "Passkey")
      assert has_element?(lv, "#remove-#{factor.id}", "Remove passkey")
      refute has_element?(lv, "#new-passkey")
    end

    test "is refused for an authenticator that does not verify its user, and adds nothing", c do
      second_factor_fixture(c.person)
      {:ok, lv, _html} = open(c.person, {:password, :totp})
      lv |> element("#start-passkey") |> render_click()

      registration = make_passkey(lv, Ehos.SoftAuthenticator.new(verified: false))
      html = render_hook(lv, "add_passkey", Map.put(registration, "name", "Laptop"))

      assert html =~ "EHOS did not add the passkey"
      assert [%{kind: :totp}] = factors(c.person)
      assert has_element?(lv, "#new-passkey")
    end

    test "is not added from an answer without a challenge of this page", c do
      second_factor_fixture(c.person)
      {:ok, lv, _html} = open(c.person, {:password, :totp})
      lv |> element("#start-passkey") |> render_click()

      render_hook(lv, "add_passkey", %{"name" => "Laptop", "attestation_object" => "AA"})

      assert [%{kind: :totp}] = factors(c.person)
    end

    test "says why the browser made none", c do
      second_factor_fixture(c.person)
      {:ok, lv, _html} = open(c.person, {:password, :totp})
      lv |> element("#start-passkey") |> render_click()

      assert render_hook(lv, "passkey_failed", %{"name" => "NotAllowedError"}) =~
               "EHOS got no passkey"
    end

    test "is removed from its row, and the page says it is no longer accepted", c do
      second_factor_fixture(c.person)
      passkey_fixture(c.person)
      {:ok, lv, _html} = open(c.person, {:password, :passkey})
      [_phone, passkey] = factors(c.person)

      lv |> element("#remove-#{passkey.id}") |> render_click()

      assert render(lv) =~ "You removed the passkey"
      assert [%{kind: :totp}] = factors(c.person)
    end
  end

  # What the hook sends once `authenticator` made a passkey from the options the page gave.
  defp make_passkey(lv, authenticator) do
    render_hook(lv, "passkey_options", %{})
    assert_reply(lv, %{options: options})

    {_authenticator, registration} =
      Ehos.SoftAuthenticator.register(authenticator, options, EhosWeb.Endpoint.url())

    registration
  end

  defp open(person, factors, path \\ ~p"/account/second-factor") do
    person |> session_token_with(factors) |> open_with(path)
  end

  defp open_with(token, path \\ ~p"/account/second-factor") do
    build_conn()
    |> Phoenix.ConnTest.init_test_session(%{person_token: token})
    |> live(path)
  end

  defp manager_scope do
    manager = person_fixture()
    Ehos.AuthorityFixtures.bind_role(manager, "ehos.administrator")
    Scope.for_person(manager)
  end

  defp mailbox_code(person) do
    {:ok, {code, _at}} = Accounts.give_mailbox_code(manager_scope(), person, :second_factor)
    code
  end

  defp phone_secret(lv) do
    lv
    |> element("#phone-key")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.replace(" ", "")
    |> Base.decode32!(padding: false)
  end

  defp factors(person),
    do: Accounts.list_own_second_factors(Scope.for_person(person))
end
