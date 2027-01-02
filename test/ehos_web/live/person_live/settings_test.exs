defmodule EhosWeb.PersonLive.SettingsTest do
  use EhosWeb.ConnCase, async: true

  import Ecto.Query, only: [where: 2]

  alias Attesto.Secret
  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.SignIn.{AssistantSignIns, RefreshStore}
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  describe "Settings page" do
    test "renders settings page", %{conn: conn} do
      {:ok, _lv, html} =
        conn
        |> log_in_person(person_fixture())
        |> live(~p"/account/profile")

      assert html =~ "Change email"
      assert html =~ "Save password"
    end

    @tag evidence: "D-89"
    test "lists the person's signed-in terminals on Sign-ins, and signs one out", %{conn: conn} do
      person = person_fixture()

      issued = terminal_sign_in_fixture(person)

      {:ok, lv, _html} =
        conn |> log_in_person(person) |> live(~p"/account/sign-ins")

      assert has_element?(lv, "#terminals-#{issued.family_id}")
      assert has_element?(lv, "#terminals-explained", "7 days")
      lv |> element("#sign-out-#{issued.family_id}") |> render_click()

      refute has_element?(lv, "#terminals-#{issued.family_id}")
      assert has_element?(lv, "#no-terminals")
      assert RefreshStore.get(Secret.hash(issued.token)) == :error
    end

    @tag evidence: "D-214"
    test "lists the person's assistant sign-ins on Sign-ins, and ends one", %{conn: conn} do
      person = person_fixture()
      staging = environment_fixture(%{type: "ephemeral"})
      # Signed in a day ago, so that its first column differs from when it was last used.
      issued = assistant_sign_in_fixture(person, staging, ago: 86_000, ttl: 3600)

      {:ok, lv, _html} =
        conn |> log_in_person(person) |> live(~p"/account/sign-ins")

      assert has_element?(lv, "#assistant-name-#{issued.family_id}", "MCP Inspector")
      assert has_element?(lv, "#assistant_sign_ins-#{issued.family_id}", staging.name)

      [listed] = AssistantSignIns.list(Scope.for_person(person), person.id)
      signed_in = Calendar.strftime(listed.signed_in_at, "%Y-%m-%d %H:%M")
      assert has_element?(lv, "#assistant_sign_ins-#{issued.family_id}", signed_in)
      lv |> element("#end-assistant-sign-in-#{issued.family_id}") |> render_click()

      refute has_element?(lv, "#assistant_sign_ins-#{issued.family_id}")
      assert has_element?(lv, "#no-assistant-sign-ins")
      assert RefreshStore.get(Secret.hash(issued.token)) == :error
    end

    @tag evidence: "D-214"
    test "names a listed AI assistant by its host, and says when its environment was removed",
         %{conn: conn} do
      person = person_fixture()
      staging = environment_fixture(%{type: "ephemeral"})
      client_id = "https://assistant.example/client.json"
      issued = assistant_sign_in_fixture(person, staging, client_id: client_id)

      Ehos.Repo.update_all(
        where(Ehos.Environments.Environment, id: ^staging.id),
        set: [removed_at: DateTime.utc_now(:second)]
      )

      {:ok, lv, _html} =
        conn |> log_in_person(person) |> live(~p"/account/sign-ins")

      row = "#assistant_sign_ins-#{issued.family_id}"

      assert has_element?(
               lv,
               "#assistant-name-#{issued.family_id}",
               ~r/^\s*assistant\.example\s*$/
             )

      assert has_element?(lv, row, client_id)
      assert has_element?(lv, row, "removed")
    end

    @tag evidence: "D-214"
    test "tells someone who may not open the console how to end their assistants' sign-ins",
         %{conn: conn} do
      person = person_fixture()

      conn = log_in_person(conn, person)
      Ehos.Repo.delete_all(where(Ehos.Authority.RoleBinding, principal_id: ^person.id))
      {:ok, lv, _html} = live(conn, ~p"/account/sign-ins")

      assert has_element?(lv, "#assistant-sign-ins-ended-by-password")
      refute has_element?(lv, "#assistant-sign-ins")
    end

    test "redirects if person is not logged in", %{conn: conn} do
      assert {:error, redirect} = live(conn, ~p"/account/profile")

      assert {:redirect, %{to: path, flash: flash}} = redirect
      assert path == ~p"/people/log-in"
      assert flash == %{"error" => "Sign in to open this page."}
    end

    test "redirects if person is not in sudo mode", %{conn: conn} do
      conn =
        log_in_person(conn, person_fixture(),
          token_authenticated_at: DateTime.add(DateTime.utc_now(:second), -11, :minute)
        )

      {:ok, conn} =
        conn
        |> live(~p"/account/profile")
        |> follow_redirect(conn, ~p"/people/reauthenticate")

      assert conn.resp_body =~ "You must re-authenticate to access this page."
      assert conn.resp_body =~ ~s(id="reauthenticate")
    end
  end

  describe "update name form" do
    @describetag evidence: "D-80"

    setup %{conn: conn} do
      person = person_fixture()
      %{conn: log_in_person(conn, person), person: person}
    end

    test "saves the person's own name, and refuses one with a line break", %{
      conn: conn,
      person: person
    } do
      {:ok, lv, _html} = live(conn, ~p"/account/profile")

      lv |> form("#name_form", person: %{name: "Ada Lovelace"}) |> render_submit()
      assert Accounts.get_person!(person.id).name == "Ada Lovelace"

      html = lv |> form("#name_form", person: %{name: "Ada\nLovelace"}) |> render_submit()
      assert html =~ "must hold no control"
      assert Accounts.get_person!(person.id).name == "Ada Lovelace"
    end
  end

  describe "update email form" do
    setup %{conn: conn} do
      person = person_fixture()
      %{conn: log_in_person(conn, person), person: person}
    end

    test "updates the person email", %{conn: conn, person: person} do
      new_email = unique_person_email()

      {:ok, lv, _html} = live(conn, ~p"/account/profile")

      result =
        lv
        |> form("#email_form", %{
          "person" => %{"email" => new_email}
        })
        |> render_submit()

      assert result =~ "EHOS sent a link to your present address and a link to the new address."
      assert Accounts.get_person_by_email(person.email)
    end

    test "says that a person disabled while the page was open changes nothing", c do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      {:ok, lv, _html} = live(c.conn, ~p"/account/profile")

      {:ok, {_disabled, _tokens}} =
        Accounts.disable_person(Scope.for_person(administrator), c.person)

      html =
        lv
        |> form("#email_form", %{"person" => %{"email" => unique_person_email()}})
        |> render_submit()

      assert html =~ "Your account is disabled. Ask someone who manages people to enable it."
      assert Accounts.email_change(Scope.for_person(c.person)) == nil
    end

    test "says when the person asked too often, and sends nothing", %{conn: conn, person: person} do
      Ehos.RateLimits.stub_hits(%{
        "accounts:email_change_requests:#{person.id}" => {:deny, 1000}
      })

      {:ok, lv, _html} = live(conn, ~p"/account/profile")

      result =
        lv
        |> form("#email_form", %{"person" => %{"email" => unique_person_email()}})
        |> render_submit()

      assert result =~
               "EHOS did not send the links. You asked to change your address 3 times in the last hour."

      refute has_element?(lv, "#email-change-waiting")
    end

    test "renders errors with invalid data (phx-change)", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/account/profile")

      result =
        lv
        |> element("#email_form")
        |> render_change(%{
          "action" => "update_email",
          "person" => %{"email" => "with spaces"}
        })

      assert result =~ "Change email"
      assert result =~ "must have the @ sign and no spaces"
    end

    test "renders errors with invalid data (phx-submit)", %{conn: conn, person: person} do
      {:ok, lv, _html} = live(conn, ~p"/account/profile")

      result =
        lv
        |> form("#email_form", %{
          "person" => %{"email" => person.email}
        })
        |> render_submit()

      assert result =~ "Change email"
      assert result =~ "did not change"
    end
  end

  describe "update password form" do
    setup %{conn: conn} do
      person = person_fixture()
      %{conn: log_in_person(conn, person), person: person}
    end

    test "updates the person password", %{conn: conn, person: person} do
      new_password = valid_person_password()

      {:ok, lv, _html} = live(conn, ~p"/account/profile")

      form =
        form(lv, "#password_form", %{
          "person" => %{
            "email" => person.email,
            "password" => new_password,
            "password_confirmation" => new_password
          }
        })

      render_submit(form)

      new_password_conn = follow_trigger_action(form, conn)

      assert redirected_to(new_password_conn) == ~p"/account/profile"

      assert get_session(new_password_conn, :person_token) != get_session(conn, :person_token)

      assert Phoenix.Flash.get(new_password_conn.assigns.flash, :info) =~
               "You changed your password."

      assert Accounts.get_person_by_email_and_password(person.email, new_password)
    end

    test "renders errors with invalid data (phx-change)", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/account/profile")

      result =
        lv
        |> element("#password_form")
        |> render_change(%{
          "person" => %{
            "password" => "too short",
            "password_confirmation" => "does not match"
          }
        })

      assert result =~ "Save password"
      assert result =~ "should be at least 12 character(s)"
      assert result =~ "does not match password"
    end

    test "renders errors with invalid data (phx-submit)", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/account/profile")

      result =
        lv
        |> form("#password_form", %{
          "person" => %{
            "password" => "too short",
            "password_confirmation" => "does not match"
          }
        })
        |> render_submit()

      assert result =~ "Save password"
      assert result =~ "should be at least 12 character(s)"
      assert result =~ "does not match password"
    end
  end

  # #2965: a session that a forwarded sign-in link opened does not set a new password without the
  # current one, and the person is told by mail.
  describe "update password form, for a person who has a password" do
    setup %{conn: conn} do
      person = person_fixture() |> set_password()
      %{conn: log_in_person(conn, person), person: person}
    end

    test "asks for the current password and offers a reset", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/account/profile")

      assert has_element?(lv, "#password_form input[name='person[current_password]']")
      assert has_element?(lv, ~s(#password-reset[href="/people/reset-password"]))
    end

    test "with the current password, changes it and mails the person", c do
      form = password_form(c.conn, valid_person_password())
      changed = follow_trigger_action(form, c.conn)

      assert Phoenix.Flash.get(changed.assigns.flash, :info) == "You changed your password."
      assert Accounts.get_person_by_email_and_password(c.person.email, "a new password!")

      assert_received {:email, %Swoosh.Email{subject: "A new password" <> _}}
    end

    test "with a wrong current password, says so and changes nothing", c do
      form = password_form(c.conn, "not the password")
      refused = follow_trigger_action(form, c.conn)

      assert redirected_to(refused) == ~p"/account/profile"

      assert Phoenix.Flash.get(refused.assigns.flash, :error) ==
               "EHOS did not change your password. The current password is not correct."

      assert Accounts.get_person_by_email_and_password(c.person.email, valid_person_password())
      refute_received {:email, %Swoosh.Email{subject: "A new password" <> _}}
    end

    test "past the limit of wrong passwords, says when to try again", c do
      for _attempt <- 1..10,
          do: {:error, _refused} = Accounts.log_in_by_password(c.person.email, "no", nil)

      form = password_form(c.conn, valid_person_password())
      refused = follow_trigger_action(form, c.conn)

      assert Phoenix.Flash.get(refused.assigns.flash, :error) ==
               "EHOS did not change your password. It refused too many passwords for your " <>
                 "email address or from your network. Try again in 15 minutes."

      assert Accounts.get_person_by_email_and_password(c.person.email, valid_person_password())
    end

    test "without the current password, shows the field's error", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/account/profile")

      lv
      |> form("#password_form", %{
        "person" => %{
          "password" => "a new password!",
          "password_confirmation" => "a new password!"
        }
      })
      |> render_submit()

      assert has_element?(lv, "#password_form", "can't be blank")
    end

    test "without mail, offers no reset and promises no mail", %{conn: conn} do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
      {:ok, lv, _html} = live(conn, ~p"/account/profile")

      refute has_element?(lv, "#password-reset")
      refute has_element?(lv, "#profile", "mails you a notice")
    end

    defp password_form(conn, current) do
      {:ok, lv, _html} = live(conn, ~p"/account/profile")

      form =
        form(lv, "#password_form", %{
          "person" => %{
            "current_password" => current,
            "password" => "a new password!",
            "password_confirmation" => "a new password!"
          }
        })

      render_submit(form)
      form
    end
  end

  describe "update password form, for a person who has no password" do
    test "asks for no current password", %{conn: conn} do
      {:ok, lv, _html} = conn |> log_in_person(person_fixture()) |> live(~p"/account/profile")

      refute has_element?(lv, "#password_form input[name='person[current_password]']")
      assert has_element?(lv, "#profile", "mails you a notice")
    end
  end

  describe "confirm email" do
    @describetag evidence: "D-257"

    setup %{conn: conn} do
      person = person_fixture()
      email = unique_person_email()

      {:ok, _person} =
        Accounts.request_email_change(
          Scope.for_person(person),
          %{"email" => email},
          &url(~p"/account/profile/confirm-email/#{&1}")
        )

      %{
        conn: log_in_person(conn, person),
        old_link: mailed_link(person.email),
        new_link: mailed_link(email),
        email: email,
        person: person
      }
    end

    test "asks to log in again when the confirmation comes past the recent log-in", c do
      {:ok, lv, _html} = live(c.conn, ~p"/account/profile/confirm-email/#{c.old_link}")

      later = DateTime.add(DateTime.utc_now(), 15, :minute)
      Hammox.stub(Ehos.ClockMock, :utc_now, fn -> later end)

      assert {:error, {:redirect, %{to: "/people/reauthenticate"}}} =
               lv |> element("#confirm-email-change-button") |> render_click()

      assert %{old_confirmed?: false} = Accounts.email_change(Scope.for_person(c.person))
    end

    test "the event to confirm, sent from a page no link opened, changes nothing", c do
      {:ok, lv, _html} = live(c.conn, ~p"/account/profile")

      render_click(lv, "confirm_email", %{})

      assert has_element?(lv, "#email-change-waiting")
      assert Accounts.get_person_by_email(c.person.email).id == c.person.id
    end

    test "opening a link shows the change, and changes nothing until it is submitted", c do
      {:ok, lv, _html} = live(c.conn, ~p"/account/profile/confirm-email/#{c.new_link}")

      assert lv |> element("#confirm-email-change") |> render() =~ c.email
      assert Accounts.get_person_by_email(c.person.email)

      {:ok, _lv, html} =
        lv
        |> element("#confirm-email-change-button")
        |> render_click()
        |> follow_redirect(c.conn, ~p"/account/profile")

      assert html =~
               "You confirmed the change from the new address. Open the link that EHOS sent to " <>
                 "your present address, or enter a code from a people manager."

      assert Accounts.get_person_by_email(c.person.email).id == c.person.id
      assert Accounts.get_person_by_email(c.email) == nil
    end

    test "the old address's link names the new address it is asked for", c do
      {:ok, lv, _html} = live(c.conn, ~p"/account/profile/confirm-email/#{c.old_link}")

      html = lv |> element("#confirm-email-change") |> render()
      assert html =~ c.email
      assert html =~ "If you did not ask for this change"
    end

    test "changes the address once the links of both addresses are submitted", c do
      {:ok, lv, _html} = live(c.conn, ~p"/account/profile/confirm-email/#{c.old_link}")
      {:error, _redirect} = lv |> element("#confirm-email-change-button") |> render_click()

      {:ok, lv, _html} = live(c.conn, ~p"/account/profile/confirm-email/#{c.new_link}")

      {:ok, _lv, html} =
        lv
        |> element("#confirm-email-change-button")
        |> render_click()
        |> follow_redirect(c.conn, ~p"/account/profile")

      assert html =~ "You changed your email address."
      refute Accounts.get_person_by_email(c.person.email)
      assert Accounts.get_person_by_email(c.email)

      {:error, redirect} = live(c.conn, ~p"/account/profile/confirm-email/#{c.new_link}")
      assert {:live_redirect, %{to: "/account/profile", flash: %{"error" => message}}} = redirect

      assert message ==
               "EHOS did not change your email address. The link is not valid or has expired. Ask for a new link."
    end

    test "with the new link and a code from a people manager, changes the address", c do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")

      {:ok, {code, _expires_at}} =
        Accounts.give_mailbox_code(Scope.for_person(administrator), c.person, :email_change)

      {:ok, lv, _html} = live(c.conn, ~p"/account/profile")
      assert has_element?(lv, "#email-change-waiting")

      assert lv |> form("#email_code_form", %{"code" => code}) |> render_submit() =~
               "You confirmed the change with the code. Open the link that EHOS sent to the new address."

      {:ok, lv, _html} = live(c.conn, ~p"/account/profile/confirm-email/#{c.new_link}")

      {:ok, _lv, html} =
        lv
        |> element("#confirm-email-change-button")
        |> render_click()
        |> follow_redirect(c.conn, ~p"/account/profile")

      assert html =~ "You changed your email address."

      assert Accounts.get_person_by_email(c.email).id == c.person.id
    end

    test "a code typed on a page that shows a replaced change changes nothing", c do
      {:ok, lv, _html} = live(c.conn, ~p"/account/profile")

      # Someone who knows the password asks for another change while the page is open.
      other_email = unique_person_email()

      {:ok, _person} =
        Accounts.request_email_change(
          Scope.for_person(c.person),
          %{"email" => other_email},
          &url(~p"/account/profile/confirm-email/#{&1}")
        )

      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")

      {:ok, {code, _expires_at}} =
        Accounts.give_mailbox_code(Scope.for_person(administrator), c.person, :email_change)

      assert lv |> form("#email_code_form", %{"code" => code}) |> render_submit() =~
               "EHOS did not use the code. The change on this page no longer waits for it."

      assert has_element?(lv, "#email-change-waiting", other_email)
      assert Accounts.get_person_by_email(c.person.email).id == c.person.id
    end

    test "says when a code is not accepted, and changes nothing", c do
      {:ok, lv, _html} = live(c.conn, ~p"/account/profile")

      assert lv |> form("#email_code_form", %{"code" => "AAAAA-AAAAA"}) |> render_submit() =~
               "EHOS did not accept the code. It is not valid, was used or has expired. Ask a people manager for a new code."

      assert Accounts.get_person_by_email(c.person.email).id == c.person.id
    end

    test "does not update email with invalid token", %{conn: conn, person: person} do
      {:error, redirect} = live(conn, ~p"/account/profile/confirm-email/oops")
      assert {:live_redirect, %{to: path, flash: flash}} = redirect
      assert path == ~p"/account/profile"
      assert %{"error" => message} = flash

      assert message ==
               "EHOS did not change your email address. The link is not valid or has expired. Ask for a new link."

      assert Accounts.get_person_by_email(person.email)
    end

    test "redirects if person is not logged in", %{new_link: token} do
      conn = build_conn()
      {:error, redirect} = live(conn, ~p"/account/profile/confirm-email/#{token}")
      assert {:redirect, %{to: path, flash: flash}} = redirect
      assert path == ~p"/people/log-in"
      assert %{"error" => message} = flash
      assert message == "Sign in to open this page."
    end
  end

  defp mailed_link(email) do
    assert_received {:email, %Swoosh.Email{to: [{"", ^email}], text_body: body}}
    [_, token] = Regex.run(~r{/confirm-email/(\S+)}, body)
    token
  end
end
