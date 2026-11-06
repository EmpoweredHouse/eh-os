defmodule EhosWeb.FirstVisitTest do
  # D-163: a mailed invitation's link opens a page that sets a password and creates the account in
  # one submission, and someone who may not open the console goes on to their application.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, PersonToken, Scope}
  alias Ehos.Repo

  @moduletag evidence: "D-163"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @password "a password long enough"

  setup do
    Hammox.stub(Ehos.Deployments.ClusterMock, :apply_application, fn _name -> :ok end)
    Hammox.stub(Ehos.Deployments.ClusterMock, :apply_deployment, fn _spec -> :ok end)
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{admin: Scope.for_person(administrator)}
  end

  describe "an invitation through an application" do
    test "opens a page that names the application and the address, and uses nothing", c do
      {deployment, environment} = serving(c)
      {person, token} = invited(deployment, environment)

      {:ok, view, html} = live(c.conn, ~p"/people/log-in/#{token}")

      assert html =~ "You are invited to ledger."
      assert html =~ "Set a password to create your account."

      assert view |> element("#invitation_email") |> render() =~
               ~s(value="#{person.email}")

      refute has_element?(view, "#without_password_form")
      assert {%Person{}, _target} = Accounts.get_invitation(token)
    end

    test "creates the account with the password and takes the person to that application", c do
      {deployment, environment} = serving(c)
      {person, token} = invited(deployment, environment)

      {:ok, view, _html} = live(c.conn, ~p"/people/log-in/#{token}")

      assert has_element?(
               view,
               ~s(#invitation_form input[name="person[token]"][value="#{token}"])
             )

      form = form(view, "#invitation_form", person: Map.put(passwords(@password), "token", token))
      assert render_submit(form) =~ "phx-trigger-action"

      conn = follow_trigger_action(form, c.conn)
      assert redirected_to(conn) == ~p"/"

      assert Phoenix.Flash.get(conn.assigns.flash, :info) ==
               "You created your account and signed in."

      home = conn |> recycle() |> get(~p"/") |> html_response(200)
      address = Ehos.Deployments.web_address("ledger", environment.name)

      assert home
             |> LazyHTML.from_document()
             |> LazyHTML.query("#application-continue-link")
             |> LazyHTML.attribute("href") == [address]

      assert home =~ ~s(content="0;url=#{address}")

      joined = Repo.get!(Person, person.id)
      assert joined.confirmed_at
      assert Accounts.get_person_by_email_and_password(person.email, @password)

      assert Repo.all(
               from t in PersonToken, where: t.person_id == ^person.id and t.context != "session"
             ) == []
    end

    test "a refused password leaves the link usable and the person not joined", c do
      {deployment, environment} = serving(c)
      {person, token} = invited(deployment, environment)

      conn =
        post(c.conn, ~p"/people/log-in?_action=joined", %{
          "person" => Map.put(passwords("short"), "token", token)
        })

      assert redirected_to(conn) == ~p"/people/log-in/#{token}"
      assert Accounts.get_invitation(token)
      refute Repo.get!(Person, person.id).confirmed_at
    end

    test "cannot be accepted without a password", c do
      {deployment, environment} = serving(c)
      {person, token} = invited(deployment, environment)

      conn =
        post(c.conn, ~p"/people/log-in?_action=joined_without_password", %{
          "person" => %{"token" => token}
        })

      assert redirected_to(conn) == ~p"/people/log-in/#{token}"
      assert Accounts.get_invitation(token)
      refute Repo.get!(Person, person.id).confirmed_at
    end

    test "is used once: the second submission is refused", c do
      {deployment, environment} = serving(c)
      {_person, token} = invited(deployment, environment)
      params = %{"person" => Map.put(passwords(@password), "token", token)}

      assert redirected_to(post(c.conn, ~p"/people/log-in?_action=joined", params)) == ~p"/"

      assert redirected_to(post(build_conn(), ~p"/people/log-in?_action=joined", params)) ==
               ~p"/people/log-in?link=refused"
    end

    test "lives 7 days", c do
      {deployment, environment} = serving(c)
      {_person, token} = invited(deployment, environment)
      hashed = :crypto.hash(:sha256, Base.url_decode64!(token, padding: false))

      aged(hashed, 6)
      assert Accounts.get_invitation(token)

      aged(hashed, 8)
      assert Accounts.get_invitation(token) == nil
    end

    test "a role bound before the person joins ends their sign-in links, not the invitation", c do
      {deployment, environment} = serving(c)
      {person, token} = invited(deployment, environment)
      sign_in = sign_in_link(person)

      Repo.delete_all(from b in Ehos.Authority.RoleBinding, where: b.principal_id == ^person.id)

      {:ok, _binding} =
        Ehos.RoleBindings.bind(
          c.admin,
          person.id,
          "ledger.clerk",
          {:application, deployment.application_id, environment.id}
        )

      assert Accounts.get_invitation(token)
      assert Accounts.get_person_by_magic_link_token(sign_in) == nil
    end

    test "a later invitation ends it, and a sign-in link the person asks for does not", c do
      {deployment, environment} = serving(c)
      {person, token} = invited(deployment, environment)

      {:ok, _person} = Accounts.request_login_link(nil, person.email, &"https://x/#{&1}")
      assert Accounts.get_invitation(token)

      {:ok, _person, _newer} = Accounts.invite_person_by_mail(person.email, nil)
      assert Accounts.get_invitation(token) == nil
    end
  end

  describe "an invitation into the installation" do
    test "may be accepted without a password, which signs the person in", c do
      email = unique_person_email()
      {:ok, person, token} = Accounts.invite_person_by_mail(email, nil)
      bind_role(person, "ehos.member")

      {:ok, view, html} = live(c.conn, ~p"/people/log-in/#{token}")
      assert html =~ "You are invited to #{Ehos.Installation.display_name()}."
      assert has_element?(view, "#without_password_form")

      conn =
        post(c.conn, ~p"/people/log-in?_action=joined_without_password", %{
          "person" => %{"token" => token}
        })

      assert redirected_to(conn) == ~p"/"
      joined = Repo.get!(Person, person.id)
      assert joined.confirmed_at
      refute joined.hashed_password
    end
  end

  describe "where a person who may not open the console lands" do
    test "on their only application, without an invitation", c do
      {deployment, environment} = serving(c)
      person = person_fixture()
      bind_role(person, "ledger.clerk", {:application, deployment.application_id, environment.id})

      home = c.conn |> log_in_person(person, member: false) |> get(~p"/") |> html_response(200)

      assert home =~
               ~s(content="0;url=#{Ehos.Deployments.web_address("ledger", environment.name)}")
    end

    test "on the list when they hold several, which does not name the console", c do
      {deployment, first} = serving(c)
      {_deployment, second} = serving(c)
      person = person_fixture()
      bind_role(person, "ledger.clerk", {:application, deployment.application_id, first.id})
      bind_role(person, "ledger.clerk", {:application, deployment.application_id, second.id})

      home = c.conn |> log_in_person(person, member: false) |> get(~p"/") |> html_response(200)

      assert home |> LazyHTML.from_document() |> LazyHTML.query("#applications a") |> Enum.count() ==
               2

      refute home =~ "EHOS console"
    end

    test "in the application the invitation names, among several", c do
      {deployment, first} = serving(c)
      {_deployment, second} = serving(c)
      {person, token} = invited(deployment, second)
      bind_role(person, "ledger.clerk", {:application, deployment.application_id, first.id})

      conn =
        post(c.conn, ~p"/people/log-in?_action=joined", %{
          "person" => Map.put(passwords(@password), "token", token)
        })

      home = conn |> recycle() |> get(~p"/") |> html_response(200)
      assert home =~ ~s(content="0;url=#{Ehos.Deployments.web_address("ledger", second.name)}")
    end

    test "not in the application the invitation names once they hold no role there", c do
      {deployment, first} = serving(c)
      {_deployment, second} = serving(c)
      {person, token} = invited(deployment, second)
      bind_role(person, "ledger.clerk", {:application, deployment.application_id, first.id})

      Repo.delete_all(
        from b in Ehos.Authority.RoleBinding,
          where: b.principal_id == ^person.id and b.environment_id == ^second.id
      )

      conn =
        post(c.conn, ~p"/people/log-in?_action=joined", %{
          "person" => Map.put(passwords(@password), "token", token)
        })

      home = conn |> recycle() |> get(~p"/") |> html_response(200)
      assert home =~ ~s(content="0;url=#{Ehos.Deployments.web_address("ledger", first.name)}")
    end
  end

  # An environment of the ledger application whose deployment signs people in, so it serves pages.
  defp serving(c) do
    environment = environment_fixture()

    Ehos.ResourcesFixtures.default_binding_fixture(
      environment,
      Ehos.ResourcesFixtures.resource_fixture(serves: :non_production)
    )

    manifest =
      @v2
      |> File.read!()
      |> Jason.decode!()
      |> Map.put("ehos_yaml", "ehos.yaml/v2")
      |> Map.put("sign_in", %{})
      |> Jason.encode!()

    {:ok, deployment} = Ehos.Deployments.deploy(c.admin, environment, @image, manifest)

    Repo.update_all(from(d in Ehos.Deployments.Deployment, where: d.id == ^deployment.id),
      set: [state: :active, client_key: %{"kty" => "OKP"}]
    )

    {deployment, environment}
  end

  # As a grant through the application invites: the role bound, the link made for it.
  defp invited(deployment, environment) do
    email = unique_person_email()

    {:ok, person, token} =
      Accounts.invite_person_by_mail(email, {deployment.application_id, environment.id})

    Repo.insert!(%Ehos.Authority.RoleBinding{
      principal_id: person.id,
      role: "ledger.clerk",
      application_id: deployment.application_id,
      environment_id: environment.id
    })

    {person, token}
  end

  defp sign_in_link(person) do
    {encoded, row} = PersonToken.build_email_token(person, "login")
    Repo.insert!(row)
    encoded
  end

  defp aged(hashed, days) do
    at = DateTime.utc_now() |> DateTime.add(-days, :day) |> DateTime.truncate(:second)
    Repo.update_all(from(t in PersonToken, where: t.token == ^hashed), set: [inserted_at: at])
  end

  defp passwords(password),
    do: %{"password" => password, "password_confirmation" => password}
end
