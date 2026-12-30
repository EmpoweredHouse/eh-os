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
  alias Ehos.Audit
  alias Ehos.Deployments.Deployment
  alias Ehos.EiExport
  alias Ehos.EiExportFixtures
  alias Ehos.EiReads
  alias Ehos.EiReads.PseudonymFingerprint
  alias Ehos.EiRecipients
  alias Ehos.Repo

  @moduletag evidence: "D-EI"

  @path "/installation/empowered-intelligence"
  @pinned String.duplicate("a1", 32)
  @offered String.duplicate("b2", 32)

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
    test "are added with a key file shown once, which Done forgets", c do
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
      refute has_element?(view, "#ei-key-file-json")
      refute render(view) =~ private["d"]
      refute render(page(c)) =~ private["d"]
    end

    # The form that had the focus is gone when the file shows, and the first is above a long list.
    test "give the focus to the form a person opens, then to each key file, then back", c do
      license(c.licensing, c.admin)
      [first, second] = for _ <- 1..2, do: ei_recipient_fixture(c.admin).recipient_id
      view = page(c)

      # The button too, for a form that is open already.
      start = "#start-recipient[phx-click*=focus_first][phx-click*='#ei-recipient-form-new']"
      view |> element(start) |> render_click()
      assert has_element?(view, "#ei-recipient-form-new[phx-mounted*=focus_first] form")
      cancel = "#cancel-ei-recipient[phx-click*=focus][phx-click*='#start-recipient']"
      view |> element(cancel) |> render_click()
      refute has_element?(view, "#ei-recipient-form")

      # An element of its own for each recipient and for each key, so each one takes the focus.
      for id <- [first, second] do
        start = "#start-ei-key-#{id}[phx-click*=focus_first][phx-click*='#ei-key-form-#{id}']"
        view |> element(start) |> render_click()
        assert has_element?(view, "#ei-key-form-#{id}[phx-mounted*=focus_first] #ei-key-form")
        assert has_element?(view, "#cancel-ei-key[phx-click*='#start-ei-key-#{id}']")
        view |> form("#ei-key-form", key: %{days: "5"}) |> render_submit()

        kid = shown_key(view)
        file = "#ei-key-file-#{String.slice(kid, 0, 8)}"
        assert has_element?(view, ~s(#{file}[tabindex="-1"][phx-mounted*=focus]))

        # Its name, which a screen reader says, is the sentence and not the private half.
        assert has_element?(
                 view,
                 "#{file}[aria-labelledby='#{String.slice(file, 1..-1//1)}-said']"
               )

        assert has_element?(view, "#{file}-said[role=status]", "Copy or download the key file")
      end

      assert has_element?(view, "#ei-key-file-done[phx-click*=focus]")
    end

    # When an element before the list comes or goes, LiveView takes the list out of the page and puts
    # it back, and the button in it that had the focus loses it.
    test "keep the place of the form and of the key file on the page, hidden while they are closed",
         c do
      license(c.licensing, c.admin)
      id = ei_recipient_fixture(c.admin).recipient_id
      view = page(c)
      {form, file} = {"#ei-recipients-form", "#ei-key-file"}

      closed = fn place ->
        has_element?(view, "#{place}.hidden") and not has_element?(view, "#{place} > *")
      end

      open = fn place -> has_element?(view, "#{place}:not(.hidden) > *") end
      assert closed.(form) and closed.(file)

      view |> element("#start-ei-key-#{id}") |> render_click()
      assert open.(form) and closed.(file)
      view |> element("#cancel-ei-key") |> render_click()
      assert closed.(form) and closed.(file)

      view |> element("#start-ei-key-#{id}") |> render_click()
      view |> form("#ei-key-form", key: %{days: "5"}) |> render_submit()
      assert closed.(form) and open.(file)
      view |> element("#ei-key-file-done") |> render_click()
      assert closed.(form) and closed.(file)
    end

    test "keep a key file open until Done, the file of another key, or the removal of its key",
         c do
      license(c.licensing, c.admin)
      [id, other] = for _ <- 1..2, do: ei_recipient_fixture(c.admin).recipient_id
      view = page(c)
      add_key = fn -> view |> form("#ei-key-form", key: %{days: "5"}) |> render_submit() end

      view |> element("#start-ei-key-#{id}") |> render_click()
      refute has_element?(view, "#add-ei-key[data-confirm]")
      add_key.()
      kid = shown_key(view)

      for {event, params} <- [
            {"start_recipient", %{}},
            {"cancel", %{}},
            {"start_key", %{"id" => other}},
            {"start_key", %{"id" => Ecto.UUID.generate()}},
            {"remove_key", %{"id" => other, "kid" => "gone"}},
            {"remove_recipient", %{"id" => Ecto.UUID.generate()}},
            {"accept_key", %{"fingerprint" => @offered}},
            {"search", %{"query" => "a"}}
          ] do
        render_click(view, event, params)
        assert shown_key(view) == kid, event
      end

      # The other file is made only after the person agrees that this one goes.
      view |> element("#start-recipient") |> render_click()
      assert has_element?(view, "#add-ei-recipient[data-confirm*='which is still open']")
      view |> element("#start-ei-key-#{other}") |> render_click()
      assert has_element?(view, "#add-ei-key[data-confirm*='EHOS does not show that one again.']")
      add_key.()
      replaced = shown_key(view)
      assert replaced != kid

      view |> element("#remove-ei-key-#{kid}") |> render_click()
      assert shown_key(view) == replaced
      view |> element("#remove-ei-recipient-#{other}") |> render_click()
      refute has_element?(view, "#ei-key-file-json")
    end

    @tag :capture_log
    test "keep the private half out of the process's report and out of the log", c do
      # What the log of a server at any level would hold, not only what the tests' level keeps.
      level = Logger.level()
      Logger.configure(level: :debug)
      on_exit(fn -> Logger.configure(level: level) end)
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
      assert has_element?(view, "#ei-key-file-json")
      assert {:ok, [%{keys: [_, _]}]} = EiRecipients.list(c.admin)

      view |> element("#remove-ei-key-#{first}") |> render_click()
      refute has_element?(view, "#ei-key-#{first}")

      remove = "#remove-ei-recipient-#{id}"
      assert has_element?(view, "#{remove}[data-confirm*='it gets other pseudonyms.']")
      refute has_element?(view, "#{remove}[data-confirm*='Enterprise license']")

      view |> element(remove) |> render_click()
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
      refute has_element?(view, "#ei-key-file-json")

      view |> form("#ei-key-form", key: %{days: "80"}) |> render_submit()
      assert has_element?(view, "#ei-key-file-json")

      view |> element("#remove-ei-key-#{file.private_jwk["kid"]}") |> render_click()
      view |> element("#remove-ei-recipient-#{other.recipient_id}") |> render_click()
      assert {:ok, [%{id: ^id, keys: [_one]}]} = EiRecipients.list(c.admin)
    end

    test "after a lapse, a leaked key that was removed can still be replaced until its end", c do
      license(c.licensing, c.admin, until: 10)
      file = ei_recipient_fixture(c.admin, %{"expiresInDays" => 100})
      after_days(c.licensing, 20)
      id = file.recipient_id
      view = page(%{c | conn: log_in_person(build_conn(), c.administrator)})

      view |> element("#remove-ei-key-#{file.private_jwk["kid"]}") |> render_click()
      view |> element("#start-ei-key-#{id}") |> render_click()
      assert has_element?(view, ~s(#ei-key-form input[name="key[days]"][value="80"]))

      view |> form("#ei-key-form", key: %{days: "20"}) |> render_submit()
      assert has_element?(view, "#ei-key-file-json")

      # The removed key ended later than this one, so a later key needs no license.
      warning = "#ei-recipient-warning-#{id}"
      assert has_element?(view, warning, "Add a key before that day, or it stops reading.")
    end

    test "after a lapse, the question before a removal says that adding again needs a license",
         c do
      license(c.licensing, c.admin, until: 10)
      file = ei_recipient_fixture(c.admin)
      after_days(c.licensing, 20)
      view = page(%{c | conn: log_in_person(build_conn(), c.administrator)})
      remove = "#remove-ei-recipient-#{file.recipient_id}"

      for said <- [
            "it gets other pseudonyms.",
            "You cannot add it again until an Enterprise license allows it.",
            "You cannot undo this."
          ] do
        assert has_element?(view, "#{remove}[data-confirm*='#{said}']"), said
      end

      view |> element(remove) |> render_click()
      assert EiRecipients.list(c.admin) == {:ok, []}

      view |> element("#start-recipient") |> render_click()
      refute has_element?(view, "#ei-recipient-form")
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

      exports = deployed(c, exporting, production, ei_export_document_id: kept(exporting))
      pauses = deployed(c, paused, production, ei_export_refusal: ["export document: refused"])
      lets_out_none = deployed(c, none, production, [])

      view = page(c)
      row = &"#ei-export-#{&1.id}"

      assert has_element?(view, row.(exports), exporting.name)
      assert has_element?(view, "#{row.(exports)}-state[data-state=exported]", "Exports")
      assert has_element?(view, "#{row.(exports)}-views", "2 (1 also as documents)")
      detail = "#{row.(exports)}-detail"
      open(view, exports)
      assert has_element?(view, "#{detail} [data-view=entries] button", "Entries")
      assert has_element?(view, "#{detail} tr:has([data-view=entries])", "5 values")
      refute has_element?(view, "#{detail} tr:has([data-view=entries]) [data-mark=document]")
      assert has_element?(view, "#{detail} tr:has([data-view=accounts]) [data-mark=document]")

      # Nothing waits for an approval here: a view shows how it leaves now.
      refute has_element?(view, "#{detail} th", "If you approve")

      assert has_element?(
               view,
               "#{detail} [data-view=entries] [data-field=member_id]",
               "pseudonym"
             )

      assert has_element?(view, "#{row.(pauses)}-state[data-state=paused]", "Paused")
      assert has_element?(view, "#{row.(pauses)}-reasons", "export document: refused")
      assert has_element?(view, "#{row.(pauses)}-views", "None")

      assert has_element?(
               view,
               "#{row.(pauses)}-detail",
               "no view and no business description of the application leaves"
             )

      assert has_element?(
               view,
               "#{row.(pauses)}-detail",
               "Recipients see that the export is paused, but not the reasons"
             )

      assert has_element?(view, "#{row.(lets_out_none)}-state[data-state=none]", "No export")
      assert has_element?(view, "#{row.(lets_out_none)}-views", "None")

      assert has_element?(
               view,
               "#{row.(lets_out_none)}-detail",
               "nothing of the application leaves"
             )

      # The library writes no export document either when no view that a contract marks can leave.
      assert has_element?(
               view,
               "#{row.(lets_out_none)}-detail",
               "marks it for export, it has a table, and the check of the contracts accepts it"
             )
    end

    # An application can let out thousands of values, and the page lists every application.
    test "sends the values of an application when a person opens it, and keeps them in a search",
         c do
      production = environment_fixture(%{name: "live-#{unique()}", type: "production"})

      [opened, closed] =
        for name <- ["books", "wages"] do
          application = submitted(c, name)
          deployed(c, application, production, ei_export_document_id: kept(application))
        end

      lets_out_none = deployed(c, submitted(c, "visits"), production, [])
      value = &"#ei-export-#{&1.id}-detail [data-field=member_id]"

      view = page(c)
      refute has_element?(view, "[data-field]")

      assert has_element?(
               view,
               "#ei-export-#{opened.id}-unread",
               "The values are not here yet. If they do not show, close the row and open it again."
             )

      refute has_element?(view, "#ei-export-#{lets_out_none.id}-toggle[phx-click*=push]")

      open(view, opened)
      assert has_element?(view, value.(opened), "pseudonym")
      refute has_element?(view, "#ei-export-#{opened.id}-unread")
      refute has_element?(view, value.(closed))

      render_click(view, "search", %{"query" => "books"})
      assert has_element?(view, value.(opened))
      refute has_element?(view, "#ei-export-#{closed.id}")
    end

    test "shows the deployment in force when a person opens one that no longer is", c do
      production = environment_fixture(%{name: "live-#{unique()}", type: "production"})
      application = submitted(c, "books")
      document = kept(application)
      before = deployed(c, application, production, ei_export_document_id: document)
      view = page(c)

      now = deployed(c, application, production, ei_export_document_id: document)
      open(view, before)
      refute has_element?(view, "#ei-export-#{before.id}")
      assert has_element?(view, "#ei-export-#{now.id}")
    end

    test "says of each view and field that does not leave why", c do
      production = environment_fixture(%{name: "live-#{unique()}", type: "production"})
      application = submitted(c, "books")
      not_leaving = EiExportFixtures.audit_log()
      note = EiExportFixtures.leaf("string", "string")

      entries =
        Map.update!(
          EiExportFixtures.entries(),
          "fields",
          &(&1 ++ [EiExportFixtures.field("note", note, "hashed")])
        )

      views = [
        entries,
        not_leaving,
        %{not_leaving | "name" => nil, "read_model" => "drafts", "because" => "no_table"}
      ]

      id = kept(application, %{"views" => views})
      deployment = deployed(c, application, production, ei_export_document_id: id)
      view = page(c)

      for {name, reason, said} <- [
            {"audit_log", "refused", "The check of the contracts refuses it."},
            {"drafts", "no_table", "It has no table, so no page of it can be read."},
            {"entries.note", "dropped", "This EHOS does not know how the field should leave."}
          ] do
        line = ~s([data-not-exported="#{name}"][data-reason=#{reason}])
        assert has_element?(view, "#ei-export-#{deployment.id}-detail #{line}", said), name
      end
    end

    test "keeps two applications apart whose names and environments join to one text", c do
      suffix = unique()
      long = environment_fixture(%{name: "live-eu#{suffix}", type: "production"})
      short = environment_fixture(%{name: "live", type: "production"})
      books = deployed(c, submitted(c, "books"), long, [])
      eu_books = deployed(c, submitted(c, "eu#{suffix}-books"), short, [])
      view = page(c)

      for deployment <- [books, eu_books],
          do: assert(has_element?(view, "#ei-export-#{deployment.id}"))
    end

    test "is searched by the application's name past 8 rows", c do
      production = environment_fixture(%{name: "live-#{unique()}", type: "production"})
      rows = for n <- 1..9, do: deployed(c, submitted(c, "app#{n}x"), production, [])
      [first, second | _rest] = rows
      view = page(c)

      view |> form("#ei-exports-search", query: "APP1x") |> render_change()
      assert has_element?(view, "#ei-export-#{first.id}")
      refute has_element?(view, "#ei-export-#{second.id}")

      view |> form("#ei-exports-search", query: "nothing") |> render_change()
      assert has_element?(view, "#no-ei-exports", ~s(holds "nothing"))
    end
  end

  describe "a person or an event that may not" do
    test "is answered on the page: a third key, and a recipient or a key that is gone", c do
      license(c.licensing, c.admin)
      file = ei_recipient_fixture(c.admin)
      gone = ei_recipient_fixture(c.admin)
      view = page(c)
      {:ok, _} = EiRecipients.remove(c.admin, gone.recipient_id)

      render_click(view, "start_key", %{"id" => gone.recipient_id})
      assert has_element?(view, "#flash-error", "EHOS has no such recipient or key.")
      refute has_element?(view, "#ei-recipient-#{gone.recipient_id}")

      _second = ei_key_fixture(c.admin, file)
      render_submit(view, "add_key", %{"key" => %{"id" => file.recipient_id, "days" => "5"}})
      assert has_element?(view, "#flash-error", "This recipient has two live keys already.")
    end

    test "leaves the page when their capability ended while it was open", c do
      license(c.licensing, c.admin)
      file = ei_recipient_fixture(c.admin)
      {id, kid} = {file.recipient_id, file.private_jwk["kid"]}

      for {event, params} <- [
            {"remove_key", %{"id" => id, "kid" => kid}},
            {"remove_recipient", %{"id" => id}},
            {"start_key", %{"id" => id}},
            {"accept_key", %{"fingerprint" => @offered}},
            {"search", %{"query" => ""}},
            {"open_export", %{"id" => id}}
          ] do
        person = person_fixture()
        binding = bind_role(person, "ehos.administrator")
        view = page(%{c | conn: log_in_person(build_conn(), person)})
        Repo.delete!(binding)
        render_click(view, event, params)
        assert_redirect(view, "/")
      end

      person = person_fixture()
      binding = bind_role(person, "ehos.administrator")
      view = page(%{c | conn: log_in_person(build_conn(), person)})
      Repo.delete!(binding)
      render_submit(view, "add_recipient", %{"recipient" => %{"name" => "One", "days" => "5"}})
      assert has_element?(view, "#flash-error", "needs ehos.ei_recipient.manage")
      refute has_element?(view, "#ei-key-file-json")

      assert {:ok, [%{id: ^id, keys: [%{kid: ^kid}]}]} = EiRecipients.list(c.admin)
    end

    test "changes nothing with an event of another shape", c do
      license(c.licensing, c.admin)
      view = page(c)

      for {event, params} <- [
            {"add_recipient", %{}},
            {"add_recipient", %{"recipient" => "One"}},
            {"add_key", %{"key" => ["One"]}},
            {"search", %{"query" => %{}}},
            {"open_export", %{"id" => ["one"]}},
            {"remove_key", %{"id" => "one"}},
            {"unknown", %{}}
          ] do
        render_click(view, event, params)
      end

      assert has_element?(view, "#no-ei-recipients")
    end
  end

  describe "a pseudonym key that EHOS does not know" do
    setup c do
      file = ei_recipient_fixture(c.admin)
      Repo.insert!(%PseudonymFingerprint{fingerprint: @pinned})

      offered(file, @offered)
      %{key_file: file}
    end

    test "is said, with both ways out, and accepted with no license", c do
      community_license(c.licensing, c.admin)
      view = page(c)
      # A person can tell from the two whether a key they found is the old one.
      assert has_element?(view, "#ei-key-pinned", @pinned)
      assert has_element?(view, "#ei-key-offered", @offered)
      assert has_element?(view, "#ei-key-changed", "in the recovery kit, in the Secret")
      assert has_element?(view, "#ei-key-changed", "in the earlier revisions of Helm")
      assert has_element?(view, "#ei-key-changed code", "ei.pseudonymKey.existingSecret")
      assert has_element?(view, "#ei-key-changed", "put it back and restart the role")
      assert has_element?(view, "#ei-key-changed", "stays until a recipient reads again")

      for said <- ["Accept it only if the old key is lost.", "You cannot undo this."],
          do: assert(has_element?(view, "#accept-ei-key[data-confirm*='#{said}']"), said)

      view |> element("#accept-ei-key") |> render_click()
      refute has_element?(view, "#ei-key-changed")
      assert has_element?(view, "#flash-info", "You accepted the new pseudonym key.")

      assert {:ok, %{pinned: @offered, offered: nil}} = EiReads.pseudonym_key(c.admin)
      assert {:ok, [%{pseudonym_generation: 2}]} = EiRecipients.list(c.admin)
    end

    test "that is not the one offered now is refused, and the page stays", c do
      view = page(c)
      render_click(view, "accept_key", %{"fingerprint" => @pinned})
      assert has_element?(view, "#flash-error", "EHOS kept the key it has.")
      assert has_element?(view, "#ei-key-changed", @offered)
      assert {:ok, %{pinned: @pinned}} = EiReads.pseudonym_key(c.admin)
    end

    test "that changed again since the page opened is refused, and the page shows the newer one",
         c do
      view = page(c)
      newer = String.duplicate("c3", 32)
      offered(c.key_file, newer)

      view |> element("#accept-ei-key") |> render_click()
      assert has_element?(view, "#flash-error", "EHOS kept the key it has.")
      assert has_element?(view, "#ei-key-offered", newer)
      assert has_element?(view, "#accept-ei-key[phx-value-fingerprint='#{newer}']")
      assert {:ok, %{pinned: @pinned}} = EiReads.pseudonym_key(c.admin)
    end

    test "that EHOS replaced before is a pod's or an old copy's, and has no button", c do
      # The key the role offered was pinned once, and another one replaced it.
      Repo.insert!(%PseudonymFingerprint{fingerprint: @offered})
      Repo.insert!(%PseudonymFingerprint{fingerprint: String.duplicate("c3", 32)})
      view = page(c)

      assert has_element?(view, "#ei-key-changed[data-acceptable=false] li", "Restart the role.")
      assert has_element?(view, "#ei-key-changed li", "The Secret of the role holds it again")
      assert has_element?(view, "#ei-key-changed", "give the role a new key")
      refute has_element?(view, "#accept-ei-key")

      render_click(view, "accept_key", %{"fingerprint" => @offered})
      assert has_element?(view, "#flash-error", "EHOS replaced that key before")
      assert {:ok, [%{pseudonym_generation: 1}]} = EiRecipients.list(c.admin)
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

  defp kept(application, overrides \\ %{}) do
    document =
      EiExportFixtures.export_document(Map.put(overrides, "application", application.name))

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

  # Opens the row of what the deployment lets out, as a person does.
  defp open(view, deployment),
    do: view |> element("#ei-export-#{deployment.id}-toggle") |> render_click()

  defp page(c) do
    {:ok, view, _html} = live(c.conn, @path)
    view
  end

  # A read of the recipient of `file`, refused because the role used another pseudonym key.
  defp offered(file, fingerprint) do
    Audit.refused(
      Scope.recipient(%{id: file.recipient_id}),
      "ei.read",
      :pseudonym_key_changed,
      details: %{"kind" => "catalog", "offered" => fingerprint}
    )
  end

  # The id of the key whose file the page shows.
  defp shown_key(view) do
    file = view |> element("#ei-key-file-json") |> render() |> LazyHTML.from_fragment()
    (file |> LazyHTML.text() |> Jason.decode!())["privateJwk"]["kid"]
  end

  defp private_half(html),
    do:
      (html |> LazyHTML.from_fragment() |> LazyHTML.text() |> Jason.decode!())["privateJwk"]["d"]
end
