defmodule EhosWeb.PersonLive.OwnAccountAuditTest do
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.{EmailChange, Scope}
  alias Ehos.Audit.Event
  alias Ehos.Repo

  @moduletag evidence: "FM-21"

  defp events(action),
    do: Repo.all(from e in Event, where: e.action == ^action, order_by: e.occurred_at)

  setup %{conn: conn} do
    person = person_fixture()
    %{conn: log_in_person(conn, person), person: person}
  end

  describe "asking to change one's email address" do
    test "is recorded when a link is sent, keeping nothing of the address asked for", %{
      conn: conn,
      person: person
    } do
      new_email = unique_person_email()
      {:ok, lv, _html} = live(conn, ~p"/account/profile")

      lv |> form("#email_form", %{"person" => %{"email" => new_email}}) |> render_submit()

      assert [%Event{outcome: :allowed, actor_id: actor, subject_id: subject} = row] =
               events("person.email_change_request")

      assert actor == person.id and subject == person.id
      refute inspect(row) =~ new_email
    end

    test "is recorded when refused, naming the fields refused", %{conn: conn, person: person} do
      {:ok, lv, _html} = live(conn, ~p"/account/profile")

      lv |> form("#email_form", %{"person" => %{"email" => person.email}}) |> render_submit()

      assert [%Event{outcome: :refused, reason: "invalid", details: %{"invalid" => ["email"]}}] =
               events("person.email_change_request")

      assert Repo.all(EmailChange) == []
    end
  end

  describe "confirming an email change" do
    setup %{person: person} do
      email = unique_person_email()

      {:ok, _person} =
        Accounts.request_email_change(
          Scope.for_person(person),
          %{"email" => email},
          &url(~p"/account/profile/confirm-email/#{&1}")
        )

      %{old_link: mailed_link(person.email), new_link: mailed_link(email), email: email}
    end

    test "is recorded for each mailbox, and the change once both confirmed it", c do
      for link <- [c.new_link, c.old_link] do
        {:ok, lv, _html} = live(c.conn, ~p"/account/profile/confirm-email/#{link}")
        {:error, _redirect} = lv |> element("#confirm-email-change-button") |> render_click()
      end

      assert [%{"by" => "new_mailbox"}, %{"by" => "old_mailbox"}] =
               Enum.map(events("person.email_change_confirm"), & &1.details)

      assert [%Event{outcome: :allowed, actor_id: actor, subject_id: subject} = row] =
               events("person.email_change")

      assert actor == c.person.id and subject == c.person.id
      refute inspect(row) =~ c.email
    end

    test "is recorded when the link is refused when it is submitted", c do
      {:ok, lv, _html} = live(c.conn, ~p"/account/profile/confirm-email/#{c.old_link}")

      # Another request replaces the change while the page is open.
      {:ok, _person} =
        Accounts.request_email_change(
          Scope.for_person(c.person),
          %{"email" => unique_person_email()},
          &url(~p"/account/profile/confirm-email/#{&1}")
        )

      {:error, _redirect} = lv |> element("#confirm-email-change-button") |> render_click()

      assert [%Event{} = row] = events("person.email_change_confirm")

      assert {row.outcome, row.reason, row.actor_id, row.subject_id} ==
               {:refused, "invalid_link", c.person.id, c.person.id}

      assert Accounts.get_person_by_email(c.person.email)
    end

    @tag evidence: "D-46"
    test "is refused as invalid when someone has taken the address since", c do
      {:ok, lv, _html} = live(c.conn, ~p"/account/profile/confirm-email/#{c.old_link}")
      {:error, _redirect} = lv |> element("#confirm-email-change-button") |> render_click()
      _taken = person_fixture(%{email: c.email})

      {:ok, lv, _html} = live(c.conn, ~p"/account/profile/confirm-email/#{c.new_link}")

      {:ok, _lv, html} =
        lv
        |> element("#confirm-email-change-button")
        |> render_click()
        |> follow_redirect(c.conn, ~p"/account/profile")

      assert html =~
               "EHOS did not change your email address. Another person uses that address now."

      assert [%Event{outcome: :allowed}, %Event{outcome: :refused, reason: "invalid"} = row] =
               events("person.email_change_confirm")

      assert row.details["invalid"] == ["email"]
      assert events("person.email_change") == []
      assert Accounts.get_person_by_email(c.person.email).id == c.person.id
    end
  end

  defp mailed_link(email) do
    assert_received {:email, %Swoosh.Email{to: [{"", ^email}], text_body: body}}
    [_, token] = Regex.run(~r{/confirm-email/(\S+)}, body)
    token
  end

  describe "changing one's password" do
    test "is recorded, and so is the sign-in that follows it", %{conn: conn, person: person} do
      password = valid_person_password()

      conn =
        post(conn, ~p"/people/update-password", %{
          "person" => %{
            "email" => person.email,
            "password" => password,
            "password_confirmation" => password
          }
        })

      assert redirected_to(conn) == ~p"/account/profile"

      assert [%Event{outcome: :allowed, actor_id: actor, subject_id: subject}] =
               events("person.password_change")

      assert actor == person.id and subject == person.id
      assert [%Event{outcome: :allowed}] = events("session.sign_in")
    end

    test "signs the person in again whatever address the form sends", %{person: person} do
      password = valid_person_password()

      # Each change ends every session the person had, so each is made from a new one.
      for person_params <- [%{}, %{"email" => "someone-else@example.com"}, %{"token" => "x"}] do
        conn =
          build_conn()
          |> log_in_person(person)
          |> post(~p"/people/update-password", %{
            "person" =>
              Map.merge(person_params, %{
                "password" => password,
                "password_confirmation" => password
              })
          })

        assert redirected_to(conn) == ~p"/account/profile"
      end

      assert [%Event{outcome: :allowed}, %Event{outcome: :allowed}, %Event{outcome: :allowed}] =
               events("session.sign_in")
    end

    test "authenticates the person afresh, as the sign-in it records says", %{person: person} do
      password = valid_person_password()
      nineteen_minutes_ago = DateTime.add(DateTime.utc_now(:second), -19, :minute)

      conn =
        build_conn()
        |> log_in_person(person, token_authenticated_at: nineteen_minutes_ago)
        |> post(~p"/people/update-password", %{
          "person" => %{"password" => password, "password_confirmation" => password}
        })

      {signed_in, _inserted_at} =
        conn |> get_session(:person_token) |> Accounts.get_person_by_session_token()

      assert Accounts.sudo_mode?(signed_in, -1)
    end

    test "is refused for someone disabled since the page was loaded", %{person: person} do
      scope = Scope.for_person(person)
      administrator = person_fixture()
      Ehos.AuthorityFixtures.bind_role(administrator, "ehos.administrator")
      {:ok, _} = Accounts.disable_person(Scope.for_person(administrator), person)

      assert Accounts.update_person_password(scope, %{password: valid_person_password()}) ==
               {:error, :disabled}

      assert [%Event{outcome: :refused, reason: "disabled"}] = events("person.password_change")
      refute Accounts.get_person_by_email_and_password(person.email, valid_person_password())
    end

    test "is made to the person as they are now, not as the session read them", %{person: person} do
      email = unique_person_email()
      {:ok, _} = person |> Ecto.Changeset.change(email: email) |> Repo.update()

      assert {:ok, {changed, _tokens}} =
               Accounts.update_person_password(Scope.for_person(person), %{
                 password: valid_person_password()
               })

      assert changed.email == email
    end

    test "is refused when the form sends no fields at all", %{conn: conn} do
      conn = post(conn, ~p"/people/update-password", %{"person" => "x"})

      assert redirected_to(conn) == ~p"/account/profile"
      assert [%Event{outcome: :refused, reason: "invalid"}] = events("person.password_change")
    end

    test "is recorded when refused, and changes nothing", %{conn: conn, person: person} do
      conn =
        post(conn, ~p"/people/update-password", %{
          "person" => %{
            "email" => person.email,
            "password" => "too short",
            "password_confirmation" => "too short"
          }
        })

      assert redirected_to(conn) == ~p"/account/profile"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "EHOS did not change your password. Enter the new password again."

      assert [%Event{outcome: :refused, reason: "invalid", details: %{"invalid" => ["password"]}}] =
               events("person.password_change")

      assert events("session.sign_in") == []
      refute Accounts.get_person_by_email_and_password(person.email, "too short")
    end
  end
end
