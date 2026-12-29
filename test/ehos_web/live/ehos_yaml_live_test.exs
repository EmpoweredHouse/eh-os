defmodule EhosWeb.EhosYamlLiveTest do
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.RateLimits, only: [stub_hits: 1]

  alias Ehos.Applications.Manifest
  alias Ehos.Audit.Event
  alias Ehos.Repo

  @moduletag evidence: "D-51"

  @example "schema: ehos.yaml/v1\nneeds:\n  database:\n    engine: postgres\n" <>
             "    migrate: [/app/bin/migrate]\nserves:\n  - name: web\n    port: 4000\n" <>
             "    public: true\nhealth:\n  port: 4001\n  ready: /health/ready\n  live: /health/live\n"

  # Anyone signed in may check a file: this person holds no role at all.
  defp open(conn) do
    {:ok, view, _html} = conn |> log_in_person(person_fixture()) |> live(~p"/ehos-yaml")
    view
  end

  defp paste(view, document) do
    view |> form("#check-form", check: %{document: document}) |> render_submit()
    view
  end

  defp text(view, selector),
    do: view |> element(selector) |> render() |> LazyHTML.from_fragment() |> LazyHTML.text()

  defp rows, do: Repo.aggregate(Event, :count)

  test "someone signed in without any role sees the page, with no way to Applications",
       %{conn: conn} do
    view = open(conn)

    assert has_element?(view, "#check-form")
    assert has_element?(view, "#check-upload")
    assert has_element?(view, "#object-header h1", "Check an ehos.yaml")
    refute has_element?(view, "#object-path")
  end

  @tag evidence: "D-223"
  test "a person who registers applications sees the page under Applications", %{conn: conn} do
    registrar = person_fixture()
    bind_role(registrar, "ehos.application_administrator")
    {:ok, view, _html} = conn |> log_in_person(registrar) |> live(~p"/ehos-yaml")

    assert has_element?(view, ~s(#object-path a[href="/applications"]), "Applications")
    assert has_element?(view, "#nav-applications[aria-current=page]")
  end

  test "someone not signed in is sent to sign in", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/people/log-in"}}} = live(conn, ~p"/ehos-yaml")
  end

  test "a valid file shows what EHOS reads and what the generator adds, and records nothing",
       %{conn: conn} do
    view = open(conn)
    before = rows()

    paste(view, @example)

    assert has_element?(view, "#check-valid")
    refute has_element?(view, "#check-refused")
    assert text(view, "#check-application") =~ "From the contract, when the manifest is generated"

    assert text(view, "#check-database") =~
             "postgres, any version; migrated first by /app/bin/migrate"

    assert text(view, "#check-serve-web") =~ "Asks to be public"
    assert has_element?(view, "#check-adds-application")
    assert has_element?(view, "#check-adds-offers")
    assert rows() == before
  end

  test "a file that names its application shows it, and the generator does not add one",
       %{conn: conn} do
    view =
      conn |> open() |> paste(String.replace(@example, "needs:", "application: payroll\nneeds:"))

    assert text(view, "#check-application") =~ "payroll"
    refute has_element?(view, "#check-adds-application")
  end

  test "a file with no serves says so", %{conn: conn} do
    view =
      conn
      |> open()
      |> paste("schema: ehos.yaml/v1\nhealth:\n  port: 4001\n  ready: /r\n  live: /l\n")

    assert has_element?(view, "#check-serves_empty:only-child #check-no-serves")
    assert text(view, "#check-database") =~ "None"
  end

  test "a refused file lists each reason with its path and line", %{conn: conn} do
    view = conn |> open() |> paste(String.replace(@example, "port: 4000", "port: 4001"))

    assert has_element?(view, "#check-refused")
    refute has_element?(view, "#check-valid")
    row = text(view, "#check-error-0")
    assert row =~ "11"
    assert row =~ "health.port"
    assert row =~ "is also the port of serves[0]; it is never served"
  end

  test "a reason about the file as a whole says so", %{conn: conn} do
    view = conn |> open() |> paste("- not a mapping\n")

    assert text(view, "#check-error-0") =~ "the file"
  end

  test "nothing pasted is said, not checked", %{conn: conn} do
    view = conn |> open() |> paste("  \n")

    assert text(view, "#check_document-errors") =~ "Paste a file first."
    refute has_element?(view, "#check-empty")
  end

  test "a manifest shows its application and roles", %{conn: conn} do
    view = conn |> open() |> paste(Jason.encode!(manifest_fixture()))

    assert has_element?(view, "#check-manifest")
    assert text(view, "#check-application") =~ "office"
    assert text(view, "#check-digest") =~ "sha256:"
    assert text(view, "#check-authority-digest") =~ "sha256:"
    assert has_element?(view, "#check-role-office\\.accountant")
    refute has_element?(view, "#check-health")
  end

  @tag evidence: "D-52"
  test "a v2 manifest shows its two digests, its roles and what EHOS reads from its ehos.yaml keys",
       %{conn: conn} do
    document = File.read!("test/support/fixtures/manifests/ledger.v2.json")
    {:ok, parsed} = Manifest.parse(document)
    view = conn |> open() |> paste(document)

    assert text(view, "#check-application") =~ "ledger"
    assert text(view, "#check-digest") =~ parsed.digest
    assert text(view, "#check-authority-digest") =~ parsed.authority_digest
    assert text(view, "#check-ehos-yaml") =~ "ehos.yaml/v1"
    assert has_element?(view, "#check-role-ledger\\.clerk")
    assert text(view, "#check-database") =~ "postgres >= 16; migrated first by /app/bin/migrate"
    assert has_element?(view, "#check-serve-web", "Asks to be public")
    assert text(view, "#check-health") =~ "port 4001"
  end

  # D-69: whether the file's pages sign people in, and for which other applications.
  test "a v2 file shows whether its pages sign people in", %{conn: conn} do
    file = """
    schema: ehos.yaml/v2
    serves:
      - name: web
        port: 4000
        public: true
    health:
      port: 4001
      ready: /r
      live: /l
    """

    assert conn |> open() |> paste(file) |> text("#check-sign-in") =~ "sign nobody in"

    assert conn
           |> open()
           |> paste(file <> "sign_in:\n  applications: [ledger]\n")
           |> text("#check-sign-in") =~ "for ledger"
  end

  # D-81: whether the workload reads the people.
  @tag evidence: "D-81"
  test "a v3 file shows whether it reads the people", %{conn: conn} do
    file = """
    schema: ehos.yaml/v3
    health:
      port: 4001
      ready: /r
      live: /l
    """

    assert conn |> open() |> paste(file) |> text("#check-people") =~
             "does not read the people directory"

    # v1 and v2 have no needs.people, so the row is not shown for them.
    v2 = String.replace(file, "ehos.yaml/v3", "ehos.yaml/v2")
    refute conn |> open() |> paste(v2) |> has_element?("#check-people")

    assert conn
           |> open()
           |> paste(file <> "needs:\n  people: read\n")
           |> text("#check-people") =~ "after a people manager agrees"
  end

  @tag evidence: "D-259"
  test "a v9 file shows whose people it lists, and whether it asks to check them",
       %{conn: conn} do
    file = """
    schema: ehos.yaml/v9
    health:
      port: 4001
      ready: /r
      live: /l
    """

    assert conn |> open() |> paste(file) |> text("#check-people") =~
             "does not read the people directory"

    own = conn |> open() |> paste(file <> "needs:\n  people:\n    list: application\n")
    assert text(own, "#check-people") =~ "only the people with a role in this application."
    refute text(own, "#check-people") =~ "check which capabilities"

    both = "needs:\n  people:\n    list: company\n    capabilities: check\n"
    shown = conn |> open() |> paste(file <> both) |> text("#check-people")
    assert shown =~ "everyone in the company, and to check which capabilities"
  end

  # D-98: a seed, run in an ephemeral environment only.
  @tag evidence: "D-98"
  test "a v4 file shows its seed, and that it runs in an ephemeral environment only", %{
    conn: conn
  } do
    file = """
    schema: ehos.yaml/v4
    needs:
      database:
        engine: postgres
        migrate: [/app/bin/migrate]
        seed: [/app/bin/seed, demo]
    health:
      port: 4001
      ready: /r
      live: /l
    """

    assert conn |> open() |> paste(file) |> text("#check-database") ==
             "postgres, any version; migrated first by /app/bin/migrate; " <>
               "seeded by /app/bin/seed demo in an ephemeral environment only"
  end

  # D-135: the hosts outside the installation, as authority.
  @tag evidence: "D-135"
  test "a v5 file shows the hosts it reaches, and v4 has no such row", %{conn: conn} do
    file = """
    schema: ehos.yaml/v5
    health:
      port: 4001
      ready: /r
      live: /l
    """

    assert conn |> open() |> paste(file) |> text("#check-egress") =~
             "reaches no host outside the installation"

    v4 = String.replace(file, "ehos.yaml/v5", "ehos.yaml/v4")
    refute conn |> open() |> paste(v4) |> has_element?("#check-egress")

    hosts =
      "needs:\n  egress:\n    - host: registry.example.org\n" <>
        "    - host: test.registry.example.org\n      port: 8443\n"

    shown = conn |> open() |> paste(file <> hosts) |> text("#check-egress")
    assert shown =~ "registry.example.org:443, test.registry.example.org:8443"
    assert shown =~ "register the application"
    assert shown =~ "gives the workload a proxy of its own"
    refute shown =~ "still refused"
  end

  # D-140: the mail the workload asks to send, which waits for an agreement and is not sent yet.
  @tag evidence: "D-140"
  test "a v6 file shows the mail it asks to send, and v5 has no such row", %{conn: conn} do
    file = """
    schema: ehos.yaml/v6
    health:
      port: 4001
      ready: /r
      live: /l
    """

    assert conn |> open() |> paste(file) |> text("#check-mail") =~ "sends no mail"

    v5 = String.replace(file, "ehos.yaml/v6", "ehos.yaml/v5")
    refute conn |> open() |> paste(v5) |> has_element?("#check-mail")

    mail = "needs:\n  mail:\n    level: internal\n    reply_domains: [reply.office.example.org]\n"

    shown = conn |> open() |> paste(file <> mail) |> text("#check-mail")
    assert shown =~ "to people in EHOS's directory only, with replies to reply.office.example.org"
    assert shown =~ "A person who manages mail"
    assert shown =~ "sends only what that mail agreement allows"
  end

  # D-143: the CPU and memory the containers ask for, the environment's defaults without it.
  @tag evidence: "D-143"
  test "a v7 file shows the CPU and memory it asks for, and v6 has no such row", %{conn: conn} do
    file = """
    schema: ehos.yaml/v7
    health:
      port: 4001
      ready: /r
      live: /l
    """

    assert conn |> open() |> paste(file) |> text("#check-compute") =~
             "use the defaults of their environment"

    v6 = String.replace(file, "ehos.yaml/v7", "ehos.yaml/v6")
    refute conn |> open() |> paste(v6) |> has_element?("#check-compute")

    compute = "needs:\n  compute:\n    memory: 1Gi\n"
    shown = conn |> open() |> paste(file <> compute) |> text("#check-compute")
    assert shown =~ "ask for the environment's default CPU and 1Gi of memory"
    assert shown =~ "the most each may use"

    cpu = "needs:\n  compute:\n    cpu: 250m\n"
    shown = conn |> open() |> paste(file <> cpu) |> text("#check-compute")
    assert shown =~ "ask for 250m of CPU and the environment's default memory"
    refute shown =~ "the most each may use"
  end

  # D-175: what the workload is and the utility services it asks to call.
  @tag evidence: "D-175"
  test "a v8 file shows its kind, the utility services it asks for and its manifest's keys, and v7 has no such rows",
       %{conn: conn} do
    file = """
    schema: ehos.yaml/v8
    health:
      port: 4001
      ready: /r
      live: /l
    """

    view = conn |> open() |> paste(file)
    assert text(view, "#check-kind") =~ "Application. The workload has a contract."
    assert text(view, "#check-services") =~ "None. The workload calls no utility service."
    assert has_element?(view, "#check-adds-offers")

    v7 = conn |> open() |> paste(String.replace(file, "ehos.yaml/v8", "ehos.yaml/v7"))
    refute has_element?(v7, "#check-kind")
    refute has_element?(v7, "#check-services")
    assert has_element?(v7, "#check-manifest-adds")

    services = "needs:\n  services:\n    - name: stamps\n    - name: invoice-pdf\n"
    shown = conn |> open() |> paste(file <> services) |> text("#check-services")
    assert shown =~ "Asks to call invoice-pdf, stamps."
    assert shown =~ "waits until a service agreement for that utility service holds"

    service = file <> "kind: service\napplication: invoice-pdf\n"
    view = conn |> open() |> paste(service)
    assert text(view, "#check-kind") =~ "Utility service. The workload has no contract."
    assert text(view, "#check-application") =~ "invoice-pdf"
    assert has_element?(view, "#check-adds-schema", "ehos.manifest/v9")
    refute has_element?(view, "#check-adds-offers")

    refused = conn |> open() |> paste(service <> "sign_in: {}\n")
    assert text(refused, "#check-errors") =~ "is not for a utility service, which signs nobody in"
  end

  test "an uploaded file is checked as a pasted one is", %{conn: conn} do
    view = open(conn)

    file =
      file_input(view, "#check-upload", :document, [
        %{name: "ehos.yaml", content: @example, type: "application/yaml"}
      ])

    assert render_upload(file, "ehos.yaml") =~ "ehos.yaml"
    view |> form("#check-upload") |> render_submit()

    assert has_element?(view, "#check-valid")
  end

  test "an uploaded file keeps what is typed, and what typing clears stays cleared", %{conn: conn} do
    view = conn |> open() |> paste("  \n")
    assert has_element?(view, "#check_document-errors")

    view |> form("#check-form", check: %{document: "name: half typed"}) |> render_change()
    refute has_element?(view, "#check_document-errors")

    file =
      file_input(view, "#check-upload", :document, [
        %{name: "ehos.yaml", content: @example, type: "application/yaml"}
      ])

    render_upload(file, "ehos.yaml")
    view |> form("#check-upload") |> render_submit()

    assert has_element?(view, "#check-valid")
    refute has_element?(view, "#check_document-errors")
    assert has_element?(view, "#check_document", "name: half typed")
  end

  # #1388: counted with the person's checks through the API.
  test "a person over the limit is told when to try again, and nothing is checked", %{conn: conn} do
    person = person_fixture()
    {:ok, view, _html} = conn |> log_in_person(person) |> live(~p"/ehos-yaml")
    stub_hits(%{"document_checks:#{person.id}" => {:deny, 29_000}})

    said = "EHOS did not check the file. You made too many checks."

    paste(view, @example)
    assert text(view, "#check-empty") =~ said <> " Try again in 30 seconds."
    refute has_element?(view, "#check-valid")

    view
    |> file_input("#check-upload", :document, [
      %{name: "ehos.yaml", content: @example, type: "application/yaml"}
    ])
    |> render_upload("ehos.yaml")

    view |> form("#check-upload") |> render_submit()
    assert text(view, "#check-empty") =~ said <> " Choose the file again in 30 seconds."
  end

  test "checking the upload with no file chosen says so", %{conn: conn} do
    view = open(conn)
    view |> form("#check-upload") |> render_submit()

    assert text(view, "#check-empty") =~ "Choose a file to upload first."
  end

  test "checking a file refused as too large says so, and another can be chosen", %{conn: conn} do
    view = open(conn)
    too_large = String.duplicate("#", Ehos.Applications.max_manifest_bytes() + 1)

    file =
      file_input(view, "#check-upload", :document, [
        %{name: "ehos.yaml", content: too_large, type: "application/yaml"}
      ])

    assert {:error, [[_ref, :too_large]]} = render_upload(file, "ehos.yaml")
    view |> form("#check-upload") |> render_submit()

    assert text(view, "#check-empty") =~ "The file is larger than 1 MiB. EHOS did not check it."

    file =
      file_input(view, "#check-upload", :document, [
        %{name: "ehos.yaml", content: @example, type: "application/yaml"}
      ])

    render_upload(file, "ehos.yaml")
    view |> form("#check-upload") |> render_submit()
    assert has_element?(view, "#check-valid")
  end
end
