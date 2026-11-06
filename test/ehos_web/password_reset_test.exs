defmodule EhosWeb.PasswordResetTest do
  # D-163: a forgotten password is set again from a link mailed to the person, asked for by the
  # person on the log-in page or by a people manager in the console and through the API.
  use EhosWeb.ConnCase, async: true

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
      {:ok, view, _html} = live(c.conn, ~p"/people/log-in")

      assert view |> element("#forgot-password") |> render() =~
               ~s(href="/people/reset-password")
    end

    test "mails a person who has joined a link that sets a new password", c do
      {:ok, view, _html} = live(c.conn, ~p"/people/reset-password")

      assert view
             |> form("#reset_request_form", person: %{"email" => c.person.email})
             |> render_submit() =~
               "If EHOS knows this email address, it sends the link to it now."

      # The request is made after the answer; rendering again waits for it.
      _ = render(view)
      assert_received {:email, %Swoosh.Email{subject: "Set a new password for " <> _} = email}
      assert email.to == [{"", c.person.email}]

      assert [%{context: "reset"}] = tokens(c.person, "reset")
      assert [%{outcome: :allowed}] = events("session.reset_request", c.person)
    end

    test "answers the same for an address nobody holds, and mails nothing", c do
      {:ok, view, _html} = live(c.conn, ~p"/people/reset-password")

      assert view
             |> form("#reset_request_form", person: %{"email" => "nobody@example.com"})
             |> render_submit() =~
               "If EHOS knows this email address, it sends the link to it now."

      _ = render(view)
      refute_received {:email, _email}
    end

    test "mails someone who has not joined an invitation link instead", c do
      person = unconfirmed_person_fixture()
      {:ok, view, _html} = live(c.conn, ~p"/people/reset-password")
      view |> form("#reset_request_form", person: %{"email" => person.email}) |> render_submit()
      _ = render(view)

      assert_received {:email, %Swoosh.Email{subject: "Your invitation to " <> _}}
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
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
      {:ok, view, _html} = live(c.conn, ~p"/people/reset-password")

      assert has_element?(view, "#reset-no-mail")
      refute has_element?(view, "#reset_request_form")
    end
  end

  describe "a reset link" do
    test "opens a page that sets a new password and signs the person in", c do
      token = reset_link(c.person)
      {:ok, view, html} = live(c.conn, ~p"/people/log-in/#{token}")

      assert html =~ "Set a new password for #{c.person.email}."
      refute has_element?(view, "#without_password_form")

      form =
        form(view, "#invitation_form", person: Map.put(passwords(@new_password), "token", token))

      assert render_submit(form) =~ "phx-trigger-action"
      conn = follow_trigger_action(form, c.conn)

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

      assert redirected_to(conn) == ~p"/people/log-in/#{token}"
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

    test "is refused once the person is disabled or has another address", c do
      token = reset_link(c.person)

      Repo.update_all(from(p in Person, where: p.id == ^c.person.id),
        set: [email: "else@example.com"]
      )

      assert Accounts.get_password_reset(token) == nil

      other = person_fixture()
      other_token = reset_link(other)

      Repo.update_all(from(p in Person, where: p.id == ^other.id),
        set: [disabled_at: DateTime.utc_now(:second)]
      )

      assert Accounts.get_password_reset(other_token) == nil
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

    test "through the API answers 202, and is refused to someone who does not manage people", c do
      conn = c.conn |> as(c.admin) |> post("/api/v1/people/#{c.person.id}/password-reset")

      assert json_response(conn, 202) == %{
               "person" => %{
                 "id" => c.person.id,
                 "email" => c.person.email,
                 "name" => nil,
                 "state" => "joined"
               },
               "delivery" => "mailed"
             }

      assert_received {:email, %Swoosh.Email{}}

      nobody = person_fixture()

      assert %{"error" => "forbidden"} =
               c.conn
               |> as(nobody)
               |> post("/api/v1/people/#{c.person.id}/password-reset")
               |> json_response(403)

      assert c.conn
             |> as(c.admin)
             |> post("/api/v1/people/#{Ecto.UUID.generate()}/password-reset")
             |> json_response(404) == %{
               "error" => "not_found",
               "message" => "That person no longer exists."
             }
    end

    test "is refused without mail, for a disabled person, and past its own limit", c do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)

      assert %{"error" => "mail_required"} =
               c.conn
               |> as(c.admin)
               |> post("/api/v1/people/#{c.person.id}/password-reset")
               |> json_response(409)

      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> true end)
      admin = Scope.for_person(c.admin)
      {:ok, {disabled, _tokens}} = Accounts.disable_person(admin, person_fixture())

      assert Accounts.reset_person_password(admin, disabled, &"https://x/#{&1}") ==
               {:error, :disabled}

      key = "accounts:manager_resets:#{c.person.id}"
      stub_hits(%{key => {:deny, 1_000}})

      assert Accounts.reset_person_password(admin, c.person, &"https://x/#{&1}") ==
               {:error, :too_many_links}

      assert_received {:hit, ^key, 3_600_000, 3, 1}
      refute_received {:email, _email}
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
end
