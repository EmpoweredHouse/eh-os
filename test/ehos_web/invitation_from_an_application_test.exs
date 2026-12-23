defmodule EhosWeb.InvitationFromAnApplicationTest do
  # D-207: an invitation into the installation of a person an application brought in asks first,
  # and a people manager may mail that application's invitation link again, which binds nothing
  # and keeps where the link lands.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.RateLimits

  alias Ehos.Accounts
  alias Ehos.Accounts.{PersonToken, Scope}
  alias Ehos.Audit.Event
  alias Ehos.Authority
  alias Ehos.Authority.RoleBinding
  alias Ehos.Repo

  @moduletag evidence: "D-207"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    name = "clients#{System.unique_integer([:positive])}"
    version = submit_manifest!(administrator, rename_manifest(manifest_fixture(), name))
    environment = environment_fixture()
    target = {version.application_id, environment.id}

    %{admin: administrator, application: name, target: target, client: client(target, name)}
  end

  describe "an invitation from the console of a person an application brought in" do
    test "asks first, and changes nothing until it is confirmed", c do
      {:ok, view, _html} = c.conn |> log_in_person(c.admin) |> live(~p"/people?new")

      view |> form("#invite-form", invitation: %{"email" => c.client.email}) |> render_submit()

      assert view |> element("#invite-confirmation") |> render() =~
               "An application invited #{c.client.email}."

      refute Authority.console?(c.client)
      assert [%{application_id: application_id}] = invitations(c.client)
      assert application_id == elem(c.target, 0)
      assert [%{outcome: :refused, reason: "confirmation_required"}] = events("person.invite", c)
      refute_received {:email, _email}
    end

    test "once confirmed, binds ehos.member and mails a link that names no application", c do
      {:ok, view, _html} = c.conn |> log_in_person(c.admin) |> live(~p"/people?new")
      view |> form("#invite-form", invitation: %{"email" => c.client.email}) |> render_submit()

      view |> element("#confirm-invite") |> render_click()

      assert Authority.console?(c.client)
      assert [%{application_id: nil}] = invitations(c.client)
      assert_received {:email, %Swoosh.Email{subject: "Your invitation to " <> _} = email}
      assert email.to == [{"", c.client.email}]

      assert "person.invite" |> events(c) |> Enum.map(& &1.outcome) |> Enum.sort() ==
               [:allowed, :refused]
    end

    test "can send the invitation of the application again instead", c do
      {:ok, view, _html} = c.conn |> log_in_person(c.admin) |> live(~p"/people?new")
      view |> form("#invite-form", invitation: %{"email" => c.client.email}) |> render_submit()

      view |> element("#resend-instead") |> render_click()

      refute Authority.console?(c.client)
      assert [_resent, _first] = invitations(c.client)
      assert_received {:email, %Swoosh.Email{subject: subject}}
      assert subject == "Your invitation to #{c.application}"
    end

    test "tells someone who only reads the people nothing of an address an event names", c do
      reader = person_fixture()
      bind_role(reader, "ehos.people_reader")
      {:ok, {disabled, _tokens}} = Accounts.disable_person(Scope.for_person(c.admin), c.client)
      {:ok, view, _html} = c.conn |> log_in_person(reader) |> live(~p"/people")

      known = render_click(view, "resend_invitation", %{"email" => disabled.email})
      unknown = render_click(view, "resend_invitation", %{"email" => unique_person_email()})

      assert known =~ "That person no longer exists."
      assert unknown =~ "That person no longer exists."
      assert events("person.invitation_resend", c) == []
    end

    test "asks nothing for a person who may open the console", c do
      bind_role(c.client, Authority.member_role())

      assert {:ok, _person, :mailed} = invite(c, c.client.email, [])
      assert [%{application_id: nil}] = invitations(c.client)
    end

    test "asks for a person who holds an application's role, and no link from it", c do
      person = unconfirmed_person_fixture()
      bind_application_role(person, c, {"#{c.application}.client", nil})

      assert invite(c, person.email, []) == {:error, :confirmation_required}
    end

    test "asks for a person who holds a link from an application, and no role", c do
      {:ok, person, _token} = Accounts.invite_person_by_mail(unique_person_email(), c.target)

      assert invite(c, person.email, []) == {:error, :confirmation_required}
    end

    # D-203: only a role binding to a production environment's data has an end.
    test "asks nothing for a person whose role binding in an application has ended", c do
      person = unconfirmed_person_fixture()
      bind_application_role(person, c, {"ehos.data_reader", ~U[2026-01-01 00:00:00Z]})

      assert {:ok, _person, :mailed} = invite(c, person.email, [])
    end

    test "asks nothing for a new address", c do
      assert {:ok, _person, :mailed} = invite(c, unique_person_email(), [])
    end
  end

  describe "an invitation through the API of a person an application brought in" do
    test "is refused as confirmation_required, and recorded", c do
      conn = c.conn |> as(c.admin) |> post("/api/v1/people", %{email: c.client.email})

      assert %{"error" => "confirmation_required", "message" => message} =
               json_response(conn, 422)

      assert message =~ ~s(send the request again with "confirm": true)
      refute Authority.console?(c.client)
      assert [%{outcome: :refused, reason: "confirmation_required"}] = events("person.invite", c)
    end

    test "with confirm, binds ehos.member and ends the link of the application", c do
      conn =
        c.conn |> as(c.admin) |> post("/api/v1/people", %{email: c.client.email, confirm: true})

      assert %{"delivery" => "mailed"} = json_response(conn, 201)
      assert Authority.console?(c.client)
      assert [%{application_id: nil}] = invitations(c.client)
    end

    test "asks for a confirm of null, as for none", c do
      conn =
        c.conn |> as(c.admin) |> post("/api/v1/people", %{email: c.client.email, confirm: nil})

      assert json_response(conn, 422)["error"] == "confirmation_required"
    end

    test "answers 422 for a confirm that is not true or false", c do
      conn =
        c.conn |> as(c.admin) |> post("/api/v1/people", %{email: c.client.email, confirm: "yes"})

      assert json_response(conn, 422)["message"] =~ "confirm must be true or false"
      assert events("person.invite", c) == []
    end
  end

  describe "sending the invitation of an application again" do
    test "from the person's page mails a new link to the same application, binding nothing", c do
      bindings = role_bindings(c.client)

      {:ok, view, _html} =
        c.conn |> log_in_person(c.admin) |> live(~p"/people?edit=#{c.client.id}")

      assert view |> element("#resend-invitation-#{c.client.id}") |> render_click()

      assert_received {:email, %Swoosh.Email{subject: subject, text_body: body}}
      assert subject == "Your invitation to #{c.application}"
      [_url, token] = Regex.run(~r{/people/log-in/([A-Za-z0-9_-]+)}, body)

      # Where the new link lands: the application environment its token holds (D-163).
      assert {%{id: id}, target} = Accounts.get_invitation(token)
      assert id == c.client.id
      assert target == c.target

      # The link the application sent still works, and nothing was bound.
      assert [_resent, _first] = invitations(c.client)
      assert role_bindings(c.client) == bindings
      refute Authority.console?(c.client)

      assert [%{outcome: :allowed, actor_id: actor}] = events("person.invitation_resend", c)
      assert actor == c.admin.id
    end

    # #2519: the page offers one "Send invitation again", the application's, not the reset's,
    # whose invitation link names no application.
    test "is the only invitation the person's page offers", c do
      {:ok, view, _html} =
        c.conn |> log_in_person(c.admin) |> live(~p"/people?edit=#{c.client.id}")

      assert has_element?(view, "#resend-invitation-#{c.client.id}")
      refute has_element?(view, "#reset-password-#{c.client.id}")
    end

    test "is not offered for a person no application invited", c do
      person = unconfirmed_person_fixture()
      {:ok, view, _html} = c.conn |> log_in_person(c.admin) |> live(~p"/people?edit=#{person.id}")

      refute has_element?(view, "#resend-invitation-#{person.id}")
    end

    test "is not offered for a disabled person", c do
      {:ok, {disabled, _tokens}} = Accounts.disable_person(Scope.for_person(c.admin), c.client)

      {:ok, view, _html} =
        c.conn |> log_in_person(c.admin) |> live(~p"/people?edit=#{disabled.id}")

      refute has_element?(view, "#resend-invitation-#{disabled.id}")
    end

    test "through the API answers 202 with the person, and never the link", c do
      conn = c.conn |> as(c.admin) |> post("/api/v1/people/#{c.client.id}/invitation-resend")

      assert json_response(conn, 202) == %{
               "person" => %{
                 "id" => c.client.id,
                 "email" => c.client.email,
                 "name" => nil,
                 "state" => "invited",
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
             |> post("/api/v1/people/#{c.client.id}/invitation-resend")
             |> json_response(403)
             |> Map.fetch!("error") == "forbidden"

      assert [%{outcome: :refused, reason: "forbidden"}] = events("person.invitation_resend", c)
      refute_received {:email, _email}
    end

    test "is refused without mail", c do
      mock_enabled(false)

      assert c.conn
             |> as(c.admin)
             |> post("/api/v1/people/#{c.client.id}/invitation-resend")
             |> json_response(409)
             |> Map.fetch!("error") == "mail_required"

      assert [_first] = invitations(c.client)
    end

    test "is refused for a person no application invited", c do
      person = unconfirmed_person_fixture()

      assert c.conn
             |> as(c.admin)
             |> post("/api/v1/people/#{person.id}/invitation-resend")
             |> json_response(409)
             |> Map.fetch!("error") == "no_application_invitation"

      assert [%{outcome: :refused, reason: "no_application_invitation"}] =
               Repo.all(
                 from e in Event,
                   where: e.action == "person.invitation_resend" and e.subject_id == ^person.id
               )
    end

    test "is refused for a person who has joined", c do
      joined = person_fixture()

      assert resend(c, joined) == {:error, :joined}
    end

    test "is refused for a disabled person", c do
      {:ok, {disabled, _tokens}} = Accounts.disable_person(Scope.for_person(c.admin), c.client)

      assert resend(c, disabled) == {:error, :disabled}
      refute_received {:email, _email}
    end

    test "is refused past its own limit", c do
      key = "accounts:invitation_resends:#{c.client.id}"
      stub_hits(%{key => {:deny, 1_000}})

      assert resend(c, c.client) == {:error, :too_many_links}
      assert_received {:hit, ^key, 3_600_000, 3, 1}
      assert [_first] = invitations(c.client)
    end

    test "answers 502 when the mail server refuses the mail", c do
      Hammox.stub(Ehos.Mailer.DeliveryMock, :deliver, fn _email -> {:error, :refused} end)

      assert c.conn
             |> as(c.admin)
             |> post("/api/v1/people/#{c.client.id}/invitation-resend")
             |> json_response(502)
             |> Map.fetch!("error") == "not_mailed"
    end
  end

  # As a grant through the application invites: the link made for its environment, the role bound.
  defp client(target, application) do
    {:ok, person, _token} = Accounts.invite_person_by_mail(unique_person_email(), target)
    {application_id, environment_id} = target

    Repo.insert!(%RoleBinding{
      principal_id: person.id,
      role: "#{application}.client",
      application_id: application_id,
      environment_id: environment_id
    })

    person
  end

  defp bind_application_role(person, c, {role, expires_at}) do
    {application_id, environment_id} = c.target

    Repo.insert!(%RoleBinding{
      principal_id: person.id,
      role: role,
      application_id: application_id,
      environment_id: environment_id,
      expires_at: expires_at,
      reason: if(expires_at, do: "a reason")
    })
  end

  defp invite(c, email, opts) do
    Ehos.People.invite_person(Scope.for_person(c.admin), email, &"https://x/#{&1}", opts)
  end

  defp resend(c, person) do
    Ehos.People.resend_invitation(Scope.for_person(c.admin), person, &"https://x/#{&1}")
  end

  defp invitations(person) do
    Repo.all(
      from t in PersonToken,
        where: t.person_id == ^person.id and t.context == "invitation",
        order_by: [desc: t.inserted_at, desc: t.id]
    )
  end

  defp role_bindings(person),
    do: Repo.all(from b in RoleBinding, where: b.principal_id == ^person.id, order_by: b.id)

  defp events(action, c) do
    Repo.all(
      from e in Event,
        where: e.action == ^action and e.subject_id == ^c.client.id,
        order_by: [desc: e.occurred_at, desc: e.id]
    )
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  defp mock_enabled(enabled?),
    do: Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> enabled? end)
end
