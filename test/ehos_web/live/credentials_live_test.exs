defmodule EhosWeb.CredentialsLiveTest do
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Credentials
  alias Ehos.Repo

  @moduletag evidence: "D-33"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    staging = environment_fixture(%{name: "staging-#{System.unique_integer([:positive])}"})
    {:ok, _} = put_in_force(Scope.for_person(administrator), version, staging)

    %{
      administrator: administrator,
      version: version,
      app: version.application_id,
      staging: staging
    }
  end

  defp open(conn, person) do
    {:ok, view, _html} = conn |> log_in_person(person) |> live(~p"/account/credentials")
    view
  end

  defp token(view) do
    view
    |> element("#issued-token")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.trim()
  end

  test "issues a credential for an application in an environment where a role is bound", c do
    grace = person_fixture()
    bind_role(grace, "office.accountant", {:application, c.app, c.staging.id})
    view = open(c.conn, grace)

    view
    |> form("#credential-form", credential: %{audience: "#{c.app}:#{c.staging.id}"})
    |> render_submit()

    assert has_element?(view, "#issued-audience", "office/#{c.staging.name}")
    assert has_element?(view, "#issued-capabilities", "office.retrigger_verification")

    assert has_element?(
             view,
             ~s(#issued-capabilities [data-capability="office.retrigger_verification"]),
             "Ponowienie weryfikacji rejestrowej"
           )

    assert {:ok, %{"sub" => sub, "aud" => aud}} =
             Credentials.verify(token(view), "office/#{c.staging.name}")

    assert {sub, aud} == {grace.id, "office/#{c.staging.name}"}
  end

  test "issues a credential for EHOS's API to anyone signed in", c do
    view = open(c.conn, person_fixture())

    view |> form("#credential-form", credential: %{audience: "ehos"}) |> render_submit()

    assert has_element?(view, "#issued-audience", "ehos")
    assert has_element?(view, "#issued-credential-explained", "does not show it again")
    refute has_element?(view, "#issued-capabilities")
    assert {:ok, _claims} = Credentials.verify(token(view), "ehos")
  end

  test "offers only EHOS's API and the environments where a role of the application is bound",
       c do
    grace = person_fixture()
    bind_role(grace, "office.accountant", {:application, c.app, c.staging.id})

    assert has_element?(open(c.conn, grace), "option[value='#{c.app}:#{c.staging.id}']")

    nobody = open(c.conn, person_fixture())
    assert has_element?(nobody, "option[value='ehos']")
    refute has_element?(nobody, "option[value='#{c.app}:#{c.staging.id}']")
  end

  @tag evidence: "D-131"
  test "a page left open issues nothing, an application's included, once the console is closed",
       c do
    grace = person_fixture()
    bind_role(grace, "office.accountant", {:application, c.app, c.staging.id})
    view = open(c.conn, grace)

    Repo.delete!(
      Repo.get_by!(Ehos.Authority.RoleBinding, principal_id: grace.id, role: "ehos.member")
    )

    render_submit(view, "issue", %{"credential" => %{"audience" => "#{c.app}:#{c.staging.id}"}})

    assert has_element?(view, "#flash-error", "no longer has access to EHOS itself")
    refute has_element?(view, "#issued-credential")

    assert %Event{reason: "missing_capability", capability: "ehos.console.use"} =
             Repo.get_by!(Event, action: "credential.issue", actor_id: grace.id)
  end

  @tag evidence: "FM-16"
  test "refuses, and records, a credential where no role bound to the caller grants anything",
       c do
    linus = person_fixture()
    view = open(c.conn, linus)

    render_submit(view, "issue", %{"credential" => %{"audience" => "#{c.app}:#{c.staging.id}"}})

    assert has_element?(view, "#flash-error", "No role that you hold there grants a capability")
    refute has_element?(view, "#issued-credential")

    assert %Event{outcome: :refused, reason: "no_capability", actor_id: actor} =
             Repo.get_by!(Event, action: "credential.issue", actor_id: linus.id)

    assert actor == linus.id
  end

  test "refuses a choice that names nothing", c do
    view = open(c.conn, person_fixture())

    render_submit(view, "issue", %{"credential" => %{"audience" => "office/staging"}})

    assert has_element?(view, "#credential_audience-errors", "does not exist")
    refute has_element?(view, "#flash-error")
    refute has_element?(view, "#issued-credential")

    render_submit(view, "issue", %{})

    assert has_element?(view, "#credential_audience-errors", "does not exist")
  end

  # D-39: a crafted event's audience can be anything; it is refused and recorded as naming nothing.
  @tag evidence: "D-39"
  test "refuses, and records, an audience that is not a string", c do
    person = person_fixture()
    view = open(c.conn, person)

    for audience <- [%{"x" => "1"}, ["ehos"], 1] do
      render_submit(view, "issue", %{"credential" => %{"audience" => audience}})
      assert has_element?(view, "#credential_audience-errors", "does not exist")
    end

    render_submit(view, "issue", %{"credential" => "ehos"})
    assert has_element?(view, "#credential_audience-errors", "does not exist")

    rows = Repo.all_by(Event, action: "credential.issue", actor_id: person.id)
    assert length(rows) == 4
    assert Enum.all?(rows, &({&1.outcome, &1.reason} == {:refused, "unknown_audience"}))
  end
end
