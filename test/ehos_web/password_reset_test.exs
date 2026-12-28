defmodule EhosWeb.PasswordResetTest do
  # D-163: a forgotten password is set again from a link mailed to the person, asked for by the
  # person on the log-in page or by a people manager in the console and through the API.
  use EhosWeb.ConnCase, async: true

  import EhosWeb.PlainPage
  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.RateLimits

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, PersonToken, Scope}
  alias Ehos.Audit.Event
  alias Ehos.Repo

  @moduletag evidence: "D-163"

  @new_password "a new password long enough"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{admin: administrator, person: person_fixture() |> set_password()}
  end

  describe "Forgot your password?" do
    test "is offered on the log-in page", c do
      view = open_page(c.conn, ~p"/people/log-in")

      assert on_page?(view, ~s(#forgot-password[href="/people/reset-password"]))
    end

    test "mails a person who has joined a link that sets a new password", c do
      view = open_page(c.conn, ~p"/people/reset-password")

      assert view
             |> submit("#reset_request_form", %{"person[email]" => c.person.email})
             |> recycle()
             |> open_page(~p"/people/reset-password")
             |> page_text("#flash-info") =~
               "If EHOS knows this email address, it sends the link to it now."

      # The request is made in a task of its own, after the answer.
      assert_receive {:email, %Swoosh.Email{subject: "Set a new password for " <> _} = email},
                     2_000

      assert email.to == [{"", c.person.email}]
      assert [%{context: "reset"}] = tokens(c.person, "reset")
      assert [%{outcome: :allowed}] = events("session.reset_request", c.person)
    end

    test "answers the same for an address nobody holds, and mails nothing", c do
      # The bound for such addresses is the installation's, which async tests share.
      stub_hits(%{"accounts:unknown_link_requests" => {:allow, 1}})
      view = open_page(c.conn, ~p"/people/reset-password")

      assert view
             |> submit("#reset_request_form", %{"person[email]" => "nobody@example.com"})
             |> recycle()
             |> open_page(~p"/people/reset-password")
             |> page_text("#flash-info") =~
               "If EHOS knows this email address, it sends the link to it now."

      :ok = Ehos.DataCase.link_requests_done()

      assert [%{outcome: :refused, reason: "unknown_email", subject_id: nil}] =
               unknown_requests()

      refute_received {:email, _email}
    end

    # D-163, #1323: anyone may ask, so what is recorded of it is bounded.
    test "records an address nobody holds only within the installation's bound", c do
      stub_hits(%{"accounts:unknown_link_requests" => {:deny, 1_000}})

      assert Accounts.request_password_reset(nil, "nobody@example.com", &"https://x/#{&1}") ==
               {:error, :unknown_email}

      assert unknown_requests() == []
      _ = c
    end

    test "records a refusal naming a person only within that person's bound", c do
      stub_hits(%{
        "accounts:reset_requests:#{c.person.id}" => {:deny, 1_000},
        "accounts:refused_link_requests:#{c.person.id}" => {:deny, 1_000}
      })

      assert Accounts.request_password_reset(nil, c.person.email, &"https://x/#{&1}") ==
               {:error, :too_many_links}

      assert events("session.reset_request", c.person) == []
    end

    test "records a disabled person's request as refused, naming them", c do
      admin = Scope.for_person(c.admin)
      {:ok, {disabled, _tokens}} = Accounts.disable_person(admin, c.person)

      assert Accounts.request_password_reset(nil, disabled.email, &"https://x/#{&1}") ==
               {:error, :disabled}

      assert [%{outcome: :refused, reason: "disabled"}] =
               events("session.reset_request", c.person)

      refute_received {:email, _email}
    end

    test "answers a request past the limit as any other", c do
      stub_hits(%{"accounts:reset_requests:#{c.person.id}" => {:deny, 1_000}})
      view = open_page(c.conn, ~p"/people/reset-password")

      assert view
             |> submit("#reset_request_form", %{"person[email]" => c.person.email})
             |> recycle()
             |> open_page(~p"/people/reset-password")
             |> page_text("#flash-info") =~
               "If EHOS knows this email address, it sends the link to it now."

      # The page's task reads this test's stubs, so it ends before the test does.
      :ok = Ehos.DataCase.link_requests_done()
      refute_received {:email, _email}
    end

    test "asks for nothing when the form is posted without mail", c do
      mock_enabled_telling(self())

      conn = post(c.conn, ~p"/people/reset-password", %{"person" => %{"email" => c.person.email}})
      assert redirected_to(conn) == ~p"/people/reset-password"
      :ok = Ehos.DataCase.link_requests_done()

      # The controller asked once whether mail is sent; a request would have asked again.
      assert_received :mail_asked
      refute_received :mail_asked
    end

    test "refuses a request without mail, and makes nothing", c do
      mock_enabled(false)

      assert Accounts.request_password_reset(nil, c.person.email, &"https://x/#{&1}") ==
               {:error, :mail_required}

      assert tokens(c.person, "reset") == []
      assert events("session.reset_request", c.person) == []
    end

    test "mails someone who has not joined an invitation link instead", c do
      person = unconfirmed_person_fixture()
      view = open_page(c.conn, ~p"/people/reset-password")
      submit(view, "#reset_request_form", %{"person[email]" => person.email})

      assert_receive {:email, %Swoosh.Email{subject: "Your invitation to " <> _}}, 2_000
      assert tokens(person, "reset") == []
      assert [%{application_id: nil}] = tokens(person, "invitation")
    end

    test "sends at most 3 links in an hour to one person, apart from a sign-in link's", c do
      key = "accounts:reset_requests:#{c.person.id}"
      stub_hits(%{key => {:deny, 1_000}})

      assert Accounts.request_password_reset(nil, c.person.email, &"https://x/#{&1}") ==
               {:error, :too_many_links}

      assert_received {:hit, ^key, 3_600_000, 3, 1}
      refute_received {:email, _email}

      assert {:ok, %Person{}} =
               Accounts.request_login_link(nil, c.person.email, &"https://x/#{&1}")
    end

    test "says so without mail", c do
      mock_enabled(false)
      view = open_page(c.conn, ~p"/people/reset-password")

      assert on_page?(view, "#reset-no-mail")
      refute on_page?(view, "#reset_request_form")
    end
  end

  describe "a reset link" do
    test "opens a page that sets a new password and signs the person in", c do
      token = reset_link(c.person)
      %{html: html} = view = open_page(c.conn, ~p"/people/log-in/#{token}")

      assert html =~ "Set a new password for #{c.person.email}."
      refute on_page?(view, "#without_password")

      conn =
        submit(view, "#invitation_form", %{
          "person[password]" => @new_password,
          "person[password_confirmation]" => @new_password
        })

      assert redirected_to(conn) == ~p"/"

      assert Phoenix.Flash.get(conn.assigns.flash, :info) ==
               "You set a new password and signed in."

      assert Accounts.get_person_by_email_and_password(c.person.email, @new_password)
      refute Accounts.get_person_by_email_and_password(c.person.email, valid_person_password())
      assert Accounts.get_password_reset(token) == nil
    end

    test "leaves the old password working until the new one is set", c do
      token = reset_link(c.person)

      assert Accounts.get_person_by_email_and_password(c.person.email, valid_person_password())

      conn =
        post(c.conn, ~p"/people/log-in?_action=reset", %{
          "person" => Map.put(passwords("short"), "token", token)
        })

      assert conn |> page(422) |> on_page?("#person_password-errors")
      assert Accounts.get_password_reset(token) == Repo.get!(Person, c.person.id)
      assert Accounts.get_person_by_email_and_password(c.person.email, valid_person_password())
    end

    test "ends no other link when it is made", c do
      sign_in = sign_in_link(c.person)
      _token = reset_link(c.person)

      assert Accounts.get_person_by_magic_link_token(sign_in) == Repo.get!(Person, c.person.id)
    end

    test "lives 1 hour", c do
      token = reset_link(c.person)
      hashed = :crypto.hash(:sha256, Base.url_decode64!(token, padding: false))

      aged(hashed, 59)
      assert Accounts.get_password_reset(token) == Repo.get!(Person, c.person.id)

      aged(hashed, 61)
      assert Accounts.get_password_reset(token) == nil
    end

    test "is used once", c do
      token = reset_link(c.person)
      params = %{"person" => Map.put(passwords(@new_password), "token", token)}

      assert redirected_to(post(c.conn, ~p"/people/log-in?_action=reset", params)) == ~p"/"

      assert redirected_to(post(build_conn(), ~p"/people/log-in?_action=reset", params)) ==
               ~p"/people/log-in?link=refused"
    end

    test "is refused once the person has another address", c do
      token = reset_link(c.person)

      Repo.update_all(from(p in Person, where: p.id == ^c.person.id),
        set: [email: "else-#{System.unique_integer([:positive])}@example.com"]
      )

      assert Accounts.get_password_reset(token) == nil
    end

    test "is refused once the person is disabled", c do
      token = reset_link(c.person)
      {:ok, _disabled} = Accounts.disable_person(Scope.for_person(c.admin), c.person)

      assert Accounts.get_password_reset(token) == nil
    end

    test "ends the person's other sessions and links when the password is set", c do
      signed_in = log_in_person(c.conn, c.person)
      session = get_session(signed_in, :person_token)
      sign_in = sign_in_link(c.person)
      token = reset_link(c.person)

      post(build_conn(), ~p"/people/log-in?_action=reset", %{
        "person" => Map.put(passwords(@new_password), "token", token)
      })

      assert Accounts.get_person_by_session_token(session) == nil
      assert Accounts.get_person_by_magic_link_token(sign_in) == nil
    end
  end

  describe "a change of address" do
    test "ends the reset, sign-in and invitation links mailed to the old address", c do
      _reset = reset_link(c.person)
      _sign_in = sign_in_link(c.person)
      new_email = unique_person_email()
      scope = Scope.for_person(c.person)

      {:ok, _person} =
        Accounts.request_email_change(scope, %{"email" => new_email}, &"https://x/#{&1}")

      for email <- [c.person.email, new_email] do
        assert_received {:email, %Swoosh.Email{to: [{"", ^email}], text_body: body}}
        [_, link] = Regex.run(~r{https://x/(\S+)}, body)
        send(self(), {:link, link})
      end

      assert_received {:link, old}
      assert_received {:link, new}
      {:ok, {:waiting, _change}} = Accounts.confirm_email_change(scope, old)

      assert {:ok, {:changed, %Person{email: ^new_email}}} =
               Accounts.confirm_email_change(scope, new)

      assert tokens(c.person, "reset") == []
      assert tokens(c.person, "login") == []
    end
  end

  describe "a people manager's reset" do
    test "in the console mails the person, and shows the manager no link", c do
      {:ok, view, _html} =
        c.conn |> log_in_person(c.admin) |> live(~p"/people?edit=#{c.person.id}")

      html = view |> element("#reset-password-#{c.person.id}") |> render_click()

      assert html =~ "EHOS sent #{c.person.email} a link that sets a new password."
      refute html =~ "/people/log-in/"

      assert_received {:email, %Swoosh.Email{} = email}
      assert email.to == [{"", c.person.email}]
      assert email.text_body =~ "asked EHOS to send you a link that sets a new password"

      assert [%{outcome: :allowed, actor_id: actor}] = events("person.password_reset", c.person)
      assert actor == c.admin.id
    end

    test "in the console says that someone who has not joined got an invitation", c do
      person = unconfirmed_person_fixture()

      {:ok, view, _html} =
        c.conn |> log_in_person(c.admin) |> live(~p"/people?edit=#{person.id}")

      assert view |> element("#reset-password-#{person.id}") |> render_click() =~
               "EHOS sent #{person.email} a new invitation link. They have not joined yet."
    end

    test "in the console says that the invitation was not sent again past the limit", c do
      person = unconfirmed_person_fixture()
      stub_hits(%{"accounts:manager_resets:#{person.id}" => {:deny, 1_000}})

      {:ok, view, _html} =
        c.conn |> log_in_person(c.admin) |> live(~p"/people?edit=#{person.id}")

      assert view |> element("#reset-password-#{person.id}") |> render_click() =~
               "EHOS did not send the invitation again. People managers sent it 3 times"
    end

    test "in the console says that the invitation was not mailed when the relay refuses", c do
      person = unconfirmed_person_fixture()
      mock_deliver({:error, :refused})

      {:ok, view, _html} =
        c.conn |> log_in_person(c.admin) |> live(~p"/people?edit=#{person.id}")

      assert view |> element("#reset-password-#{person.id}") |> render_click() =~
               "The email server did not take it. Send the invitation again."
    end

    test "in the console says that the invitation was not sent to a person disabled meanwhile",
         c do
      person = unconfirmed_person_fixture()

      {:ok, view, _html} =
        c.conn |> log_in_person(c.admin) |> live(~p"/people?edit=#{person.id}")

      {:ok, _disabled} = Accounts.disable_person(Scope.for_person(c.admin), person)

      assert view |> element("#reset-password-#{person.id}") |> render_click() =~
               "EHOS did not send the invitation again. The person is disabled."
    end

    test "in the console shows the joined button once the person has joined", c do
      person = unconfirmed_person_fixture()

      {:ok, view, _html} =
        c.conn |> log_in_person(c.admin) |> live(~p"/people?edit=#{person.id}")

      {:ok, _joined} = person |> Person.confirm_changeset() |> Repo.update()

      assert view |> element("#reset-password-#{person.id}") |> render_click() =~
               "EHOS sent #{person.email} a link that sets a new password."

      assert view |> element("#reset-password-#{person.id}") |> render() =~ "Reset password"
    end

    test "in the console is named for someone who has joined", c do
      {:ok, view, _html} =
        c.conn |> log_in_person(c.admin) |> live(~p"/people?edit=#{c.person.id}")

      assert view |> element("#reset-password-#{c.person.id}") |> render() =~ "Reset password"
    end

    # #2519: a person invited from the console who missed the mail gets the invitation again from
    # their page; the link they have still works.
    test "in the console sends someone who has not joined their invitation again", c do
      {:ok, person, first} = Accounts.invite_person_by_mail(unique_person_email(), nil)
      days = Accounts.invitation_validity_in_days()

      {:ok, view, _html} =
        c.conn |> log_in_person(c.admin) |> live(~p"/people?edit=#{person.id}")

      button = view |> element("#reset-password-#{person.id}") |> render()
      assert button =~ "Send invitation again"
      assert button =~ "It works for #{days} days. The link they have works until it expires."
      assert view |> element("#sign-in") |> render() =~ "This person has not joined yet."

      view |> element("#reset-password-#{person.id}") |> render_click()

      assert_received {:email,
                       %Swoosh.Email{subject: "Your invitation to " <> _, text_body: body}}

      [_url, second] = Regex.run(~r{/people/log-in/([A-Za-z0-9_-]+)}, body)

      assert {%Person{id: id}, nil} = Accounts.get_invitation(second)
      assert id == person.id
      assert {%Person{id: ^id}, nil} = Accounts.get_invitation(first)
    end

    test "in the console is not offered without mail", c do
      mock_enabled(false)

      {:ok, view, _html} =
        c.conn |> log_in_person(c.admin) |> live(~p"/people?edit=#{c.person.id}")

      refute has_element?(view, "#reset-password-#{c.person.id}")
    end

    test "through the API answers 202 with the person, and never the link", c do
      conn = c.conn |> as(c.admin) |> post("/api/v1/people/#{c.person.id}/password-reset")

      assert json_response(conn, 202) == %{
               "person" => %{
                 "id" => c.person.id,
                 "email" => c.person.email,
                 "name" => nil,
                 "state" => "joined",
                 "second_factor" => false
               },
               "delivery" => "mailed"
             }

      assert_received {:email, %Swoosh.Email{}}
    end

    test "through the API is refused, and recorded, to someone who does not manage people", c do
      nobody = person_fixture()

      assert c.conn
             |> as(nobody)
             |> post("/api/v1/people/#{c.person.id}/password-reset")
             |> json_response(403)
             |> Map.fetch!("error") == "forbidden"

      assert [%{outcome: :refused, reason: "forbidden"}] =
               events("person.password_reset", c.person)

      refute_received {:email, _email}
    end

    test "through the API answers 404 for an id that is nobody's", c do
      assert c.conn
             |> as(c.admin)
             |> post("/api/v1/people/#{Ecto.UUID.generate()}/password-reset")
             |> json_response(404) == %{
               "error" => "not_found",
               "message" => "That person no longer exists."
             }
    end

    test "is refused without mail", c do
      mock_enabled(false)

      assert c.conn
             |> as(c.admin)
             |> post("/api/v1/people/#{c.person.id}/password-reset")
             |> json_response(409) == %{
               "error" => "mail_required",
               "message" =>
                 "EHOS did not reset the password. This installation does not send email, " <>
                   "and the link goes only to the person."
             }
    end

    test "is refused for a disabled person", c do
      admin = Scope.for_person(c.admin)
      {:ok, {disabled, _tokens}} = Accounts.disable_person(admin, c.person)

      assert Accounts.reset_person_password(admin, disabled, &"https://x/#{&1}") ==
               {:error, :disabled}
    end

    test "is refused past its own limit", c do
      key = "accounts:manager_resets:#{c.person.id}"
      stub_hits(%{key => {:deny, 1_000}})

      assert Accounts.reset_person_password(
               Scope.for_person(c.admin),
               c.person,
               &"https://x/#{&1}"
             ) == {:error, :too_many_links}

      assert_received {:hit, ^key, 3_600_000, 3, 1}
      refute_received {:email, _email}
    end

    test "is sent while the person's own requests for a link are used up", c do
      stub_hits(%{"accounts:reset_requests:#{c.person.id}" => {:deny, 1_000}})

      assert Accounts.reset_person_password(
               Scope.for_person(c.admin),
               c.person,
               &"https://x/#{&1}"
             ) == {:ok, Repo.get!(Person, c.person.id)}

      assert_received {:email, %Swoosh.Email{}}
    end

    test "answers 502 when the mail server refuses the mail", c do
      mock_deliver({:error, :refused})

      assert c.conn
             |> as(c.admin)
             |> post("/api/v1/people/#{c.person.id}/password-reset")
             |> json_response(502)
             |> Map.fetch!("error") == "not_mailed"
    end

    test "mails someone who has not joined an invitation link, binding nothing", c do
      person = unconfirmed_person_fixture()
      admin = Scope.for_person(c.admin)

      assert {:ok, %Person{}} = Accounts.reset_person_password(admin, person, &"https://x/#{&1}")
      assert_received {:email, %Swoosh.Email{subject: "Your invitation to " <> _}}
      assert [%{application_id: nil}] = tokens(person, "invitation")
      refute Ehos.Authority.console?(person)
    end
  end

  defp reset_link(person) do
    {encoded, row} = PersonToken.build_email_token(person, "reset")
    Repo.insert!(row)
    encoded
  end

  defp sign_in_link(person) do
    {encoded, row} = PersonToken.build_email_token(person, "login")
    Repo.insert!(row)
    encoded
  end

  defp unknown_requests,
    do:
      Repo.all(
        from e in Event, where: e.action == "session.reset_request" and is_nil(e.subject_id)
      )

  defp tokens(person, context),
    do:
      Repo.all(from t in PersonToken, where: t.person_id == ^person.id and t.context == ^context)

  defp events(action, person),
    do: Repo.all(from e in Event, where: e.action == ^action and e.subject_id == ^person.id)

  defp aged(hashed, minutes) do
    at = DateTime.utc_now() |> DateTime.add(-minutes, :minute) |> DateTime.truncate(:second)
    Repo.update_all(from(t in PersonToken, where: t.token == ^hashed), set: [inserted_at: at])
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  defp passwords(password),
    do: %{"password" => password, "password_confirmation" => password}

  defp mock_enabled(enabled?),
    do: Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> enabled? end)

  # Disabled, and says to the test that it was asked.
  defp mock_enabled_telling(test) do
    Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn ->
      send(test, :mail_asked)
      false
    end)
  end

  defp mock_deliver(result),
    do: Hammox.stub(Ehos.Mailer.DeliveryMock, :deliver, fn _email -> result end)
end
