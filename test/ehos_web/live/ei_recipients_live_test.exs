defmodule EhosWeb.EiRecipientsLiveTest do
  # D-EI: the installation's tab Empowered Intelligence. An administrator adds a recipient and its
  # keys, copies the key file once, removes them, and reads what each application in production
  # lets out. Without an Enterprise license that names the feature, the page stays, says why, and
  # stops only what widens access (D-212, D-247).
  #
  # Not async: the licensing node's process runs under its own name, as a release starts it, and
  # reads the clock and the database the test owns, as global mocks and a shared sandbox give them.
  use EhosWeb.ConnCase, async: false, group: :licensing

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.EiLicenseFixtures
  import Ehos.EiRecipientsFixtures
  import ExUnit.CaptureLog
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Deployments.Deployment
  alias Ehos.EiExport
  alias Ehos.EiExportFixtures
  alias Ehos.EiRecipients
  alias Ehos.Repo

  @moduletag evidence: "D-EI"

  @path "/installation/empowered-intelligence"

  setup :verify_on_exit!

  setup %{conn: conn} do
    licensing = start_licensing()
    stub_ei_address()
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    %{
      conn: log_in_person(conn, administrator),
      administrator: administrator,
      admin: admin,
      licensing: licensing
    }
  end

  describe "the recipients" do
    test "are added with a key file shown once, which the next action forgets", c do
      license(c.licensing, c.admin)
      view = page(c)
      assert has_element?(view, "#no-ei-recipients")
      refute has_element?(view, "#ei-export-off")
      refute has_element?(view, "#ei-recipient-form")

      view |> element("#start-recipient") |> render_click()

      view
      |> form("#ei-recipient-form", recipient: %{name: "Intelligence", days: "30"})
      |> render_submit()

      assert {:ok, [%{id: id, keys: [%{kid: kid}]}]} = EiRecipients.list(c.admin)
      assert has_element?(view, "#ei-recipient-#{id}", "Intelligence")
      assert has_element?(view, "#ei-key-#{kid}", "ends 14 February 2030")

      file = view |> element("#ei-key-file-json") |> render() |> LazyHTML.from_fragment()

      assert %{"clientId" => client_id, "privateJwk" => private} =
               file |> LazyHTML.text() |> Jason.decode!()

      assert {client_id, private["kid"]} == {"recipient:" <> id, kid}

      # The two ways out of the page give the same file, and no address holds it.
      shown = file |> LazyHTML.text() |> Jason.decode!()
      html = render(view) |> LazyHTML.from_fragment()

      for button <- ["#ei-key-file [data-file]", "#ei-key-file [phx-hook$='.Copy']"] do
        assert [value] = html |> LazyHTML.query(button) |> LazyHTML.attribute("data-value")
        assert Jason.decode!(value) == shown, button
      end

      refute has_element?(view, "#ei-key-file a")

      view |> element("#ei-key-file-done") |> render_click()
      refute has_element?(view, "#ei-key-file")
      refute render(view) =~ private["d"]
      refute render(page(c)) =~ private["d"]
    end

    test "keep the private half out of the process's report and out of the log", c do
      license(c.licensing, c.admin)
      view = page(c)

      log =
        capture_log([level: :debug], fn ->
          view |> element("#start-recipient") |> render_click()

          view
          |> form("#ei-recipient-form", recipient: %{name: "One", days: "30"})
          |> render_submit()
        end)

      private = view |> element("#ei-key-file-json") |> render() |> private_half()
      refute log =~ private

      refute inspect(:sys.get_state(view.pid), limit: :infinity, printable_limit: :infinity) =~
               private
    end

    test "say under its field what is wrong with a name or a life", c do
      license(c.licensing, c.admin)
      _taken = ei_recipient_fixture(c.admin, %{"name" => "Taken"})
      view = page(c)
      view |> element("#start-recipient") |> render_click()

      for {given, said} <- [
            {%{name: "Taken", days: "30"}, "A recipient has this name already."},
            {%{name: "New", days: "366"}, "A key works for 1 to 365 days."},
            {%{name: "New", days: ""}, "A key works for 1 to 365 days."},
            {%{name: "New", days: "1.5"}, "A key works for 1 to 365 days."}
          ] do
        view |> form("#ei-recipient-form", recipient: given) |> render_submit()
        assert has_element?(view, "#ei-recipient-form", said), inspect(given)
      end

      # An event with no life is refused, and is not a key of 365 days.
      render_submit(view, "add_recipient", %{"recipient" => %{"name" => "New"}})
      assert has_element?(view, "#ei-recipient-form", "A key works for 1 to 365 days.")
      assert {:ok, [_taken_alone]} = EiRecipients.list(c.admin)
    end

    test "get a second key, lose one, and are removed", c do
      license(c.licensing, c.admin)
      file = ei_recipient_fixture(c.admin, %{"expiresInDays" => 60})
      {id, first} = {file.recipient_id, file.private_jwk["kid"]}
      view = page(c)

      view |> element("#start-ei-key-#{id}") |> render_click()
      view |> form("#ei-key-form", key: %{days: "90"}) |> render_submit()
      assert has_element?(view, "#ei-key-file")
      assert {:ok, [%{keys: [_, _]}]} = EiRecipients.list(c.admin)

      view |> element("#remove-ei-key-#{first}") |> render_click()
      refute has_element?(view, "#ei-key-#{first}")
      refute has_element?(view, "#ei-key-file")

      view |> element("#remove-ei-recipient-#{id}") |> render_click()
      refute has_element?(view, "#ei-recipient-#{id}")
      assert has_element?(view, "#no-ei-recipients")
      assert EiRecipients.list(c.admin) == {:ok, []}
    end

    test "warn from 30 days before the last end of their keys, and after it", c do
      license(c.licensing, c.admin)
      later = ei_recipient_fixture(c.admin, %{"expiresInDays" => 31})
      soon = ei_recipient_fixture(c.admin, %{"expiresInDays" => 5})
      _longer = ei_key_fixture(c.admin, soon, 30)
      ended = ei_recipient_fixture(c.admin, %{"expiresInDays" => 1})
      no_key = ei_recipient_fixture(c.admin)
      {:ok, _} = EiRecipients.remove_key(c.admin, no_key.recipient_id, no_key.private_jwk["kid"])
      after_days(c.licensing, 1)
      view = page(c)

      for {file, ends, said} <- [
            {later, "soon", "Its last key ends on 15 February 2030."},
            {soon, "soon", "Its last key ends on 14 February 2030."},
            {ended, "ended", "Its last key ended on 16 January 2030, so it cannot read."},
            {no_key, "ended", "It has no key, so it cannot read."}
          ] do
        warning = "#ei-recipient-warning-#{file.recipient_id}[data-ends=#{ends}]"
        assert has_element?(view, warning, said), said
      end

      _far = ei_key_fixture(c.admin, later, 200)
      refute has_element?(page(c), "#ei-recipient-warning-#{later.recipient_id}")
    end
  end

  describe "without the Enterprise license" do
    test "the page says why, and stops the button that adds a recipient", c do
      community_license(c.licensing, c.admin)
      view = page(c)

      assert has_element?(view, "#ei-export-off[data-state=not_licensed]")
      assert has_element?(view, ~s(#start-recipient[aria-disabled="true"]))

      view |> element("#start-recipient") |> render_click()
      refute has_element?(view, "#ei-recipient-form")
      assert has_element?(view, "#flash-error", "is an Enterprise feature")

      # The event alone, without the button, is refused where the decision is.
      render_submit(view, "add_recipient", %{"recipient" => %{"name" => "One", "days" => "30"}})
      assert EiRecipients.list(c.admin) == {:ok, []}
    end

    test "after a lapse, a key that ends no later and every removal still work, and a later end does not",
         c do
      license(c.licensing, c.admin, until: 10)
      file = ei_recipient_fixture(c.admin, %{"expiresInDays" => 100})
      other = ei_recipient_fixture(c.admin)
      after_days(c.licensing, 20)
      id = file.recipient_id
      # The sign-in ended in those days too.
      view = page(%{c | conn: log_in_person(build_conn(), c.administrator)})

      assert has_element?(view, "#ei-export-off[data-state=lapsed]", "25 January 2030")
      refute has_element?(view, "#start-ei-key-#{id}[aria-disabled]")

      # The form offers the most days that need no license: 100, less the 20 that passed.
      view |> element("#start-ei-key-#{id}") |> render_click()
      assert has_element?(view, ~s(#ei-key-form input[name="key[days]"][value="80"]))

      view |> form("#ei-key-form", key: %{days: "81"}) |> render_submit()
      assert has_element?(view, "#flash-error", "The Enterprise license ended on 25 January 2030")
      assert has_element?(view, "#ei-key-form")
      refute has_element?(view, "#ei-key-file")

      view |> form("#ei-key-form", key: %{days: "80"}) |> render_submit()
      assert has_element?(view, "#ei-key-file")

      view |> element("#remove-ei-key-#{file.private_jwk["kid"]}") |> render_click()
      view |> element("#remove-ei-recipient-#{other.recipient_id}") |> render_click()
      assert {:ok, [%{id: ^id, keys: [_one]}]} = EiRecipients.list(c.admin)
    end

    test "after a lapse, the warning asks for a license, not for a key it would refuse", c do
      license(c.licensing, c.admin, until: 1)
      file = ei_recipient_fixture(c.admin, %{"expiresInDays" => 20})
      warning = "#ei-recipient-warning-#{file.recipient_id}"
      assert has_element?(page(c), warning, "Add a key before that day, or it stops reading.")

      after_days(c.licensing, 2)
      view = page(%{c | conn: log_in_person(build_conn(), c.administrator)})
      assert has_element?(view, warning, "A key that ends later needs an Enterprise license.")
    end
  end

  describe "what applications let out" do
    test "is each application in production, its state, and its views when opened, with no license",
         c do
      production = environment_fixture(%{name: "live-#{unique()}", type: "production"})
      [exporting, paused, none] = for name <- ["books", "wages", "visits"], do: submitted(c, name)

      deployed(c, exporting, production, ei_export_document_id: kept(exporting))
      deployed(c, paused, production, ei_export_refusal: ["export document: /views: refused"])
      deployed(c, none, production, [])
      view = page(c)
      row = &"#ei-export-#{production.name}-#{&1.name}"

      assert has_element?(view, "#{row.(exporting)}-state[data-state=exported]", "Exports")
      assert has_element?(view, "#{row.(exporting)}-views", "2 (1 also as documents)")
      detail = "#{row.(exporting)}-detail"
      assert has_element?(view, "#{detail} [data-view=entries]", "4 fields")
      assert has_element?(view, "#{detail} [data-view=accounts]", "also read as documents")
      assert has_element?(view, "#{detail} [data-not-exported=audit_log][data-reason=blocked]")

      assert has_element?(view, "#{row.(paused)}-state[data-state=paused]", "Paused")
      assert has_element?(view, "#{row.(paused)}-reasons", "export document: /views: refused")
      assert has_element?(view, "#{row.(paused)}-views", "None")
      assert has_element?(view, "#{row.(none)}-state[data-state=none]", "Exports nothing")
    end
  end

  test "says that the installation does not run the role, and how to turn it on", c do
    license(c.licensing, c.admin)
    file = ei_recipient_fixture(c.admin)
    refute has_element?(page(c), "#ei-not-enabled")

    stub_ei_address(nil)
    view = page(c)
    assert has_element?(view, "#ei-not-enabled code", "--ei")
    assert has_element?(view, "#ei-not-enabled code", "ei.enabled")
    assert has_element?(view, "#start-recipient[disabled]")
    assert has_element?(view, "#start-ei-key-#{file.recipient_id}[disabled]")
    refute has_element?(view, "#remove-ei-recipient-#{file.recipient_id}[disabled]")
  end

  test "is not open to a person who does not manage recipients" do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")

    assert {:error, {:redirect, _to}} = build_conn() |> log_in_person(operator) |> live(@path)
  end

  defp unique, do: System.unique_integer([:positive])

  defp submitted(c, name) do
    name = "#{name}#{unique()}"
    version = submit_manifest!(c.administrator, rename_manifest(manifest_fixture(), name))
    %{name: name, version: version}
  end

  defp kept(application) do
    document = EiExportFixtures.export_document(%{"application" => application.name})
    {:ok, kept} = document |> EiExportFixtures.export_bytes() |> EiExport.read(application.name)
    EiExport.keep(application.version.application_id, kept)
  end

  defp deployed(c, application, environment, export) do
    digest = "sha256:" <> String.duplicate("ab", 32)

    Repo.insert!(%Deployment{
      ei_export_document_id: export[:ei_export_document_id],
      ei_export_refusal: export[:ei_export_refusal],
      application_id: application.version.application_id,
      environment_id: environment.id,
      manifest_version_id: application.version.id,
      image: "registry.example/#{application.name}@" <> digest,
      image_digest: digest,
      manifest_digest: application.version.digest,
      authority_digest: "sha256:" <> String.duplicate("0", 64),
      names: [],
      object: "#{application.name}-#{environment.name}",
      state: :active,
      deployed_by_id: c.administrator.id
    })
  end

  defp page(c) do
    {:ok, view, _html} = live(c.conn, @path)
    view
  end

  defp private_half(html),
    do:
      (html |> LazyHTML.from_fragment() |> LazyHTML.text() |> Jason.decode!())["privateJwk"]["d"]
end
