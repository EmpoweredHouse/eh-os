defmodule EhosWeb.PromotionsLiveTest do
  # D-105 (#515): an application's candidates and their promotions in the console, through
  # Ehos.Promotions as the API goes (P-4): a developer promotes a candidate, the process owner, who
  # holds nothing else, finds it waiting, reviews what its approval binds to, and approves or
  # refuses it; four eyes keeps the developer from approving their own.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Ecto.Query
  import Hammox
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Deployments
  alias Ehos.Deployments.{Deployment, Promotion}
  alias Ehos.Environments
  alias Ehos.Environments.Templates
  alias Ehos.Promotions
  alias Ehos.Repo

  @moduletag evidence: "D-105"
  @moduletag :capture_log

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @later "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)

  setup :verify_on_exit!

  setup do
    mock_apply_application_ok()
    mock_apply_deployment_ok()
    mock_environment_status_not_found()
    mock_apply_environment_ok()

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    production = environment_fixture(%{type: "production"})
    default_binding_fixture(production, resource_fixture(serves: :production))
    {:ok, version, :created} = Applications.submit_manifest(admin, File.read!(@v2))
    {:ok, _} = put_in_force(admin, version, production)
    application = Repo.get!(Ehos.Applications.Application, version.application_id)

    developer = person_fixture()
    bind_role(developer, "ehos.application_administrator", {:application, application.id})
    owner = person_fixture()
    bind_role(owner, "ehos.process_owner", {:application, application.id})

    name = "sandbox-#{System.unique_integer([:positive])}"
    {:ok, template} = Templates.create(admin, %{"name" => name})

    {:ok, _} =
      Ehos.Resources.bind_template(admin, template, resource_fixture(serves: :non_production))

    {:ok, ephemeral} =
      Ehos.EnvironmentLifecycle.create_ephemeral(Scope.for_person(developer), %{
        "name" => "try-#{System.unique_integer([:positive])}",
        "application" => "ledger",
        "template" => name
      })

    {:ok, candidate} =
      Deployments.deploy(Scope.for_person(developer), ephemeral, @image, File.read!(@v2))

    Repo.update_all(from(d in Deployment, where: d.id == ^candidate.id), set: [state: :active])

    %{
      administrator: administrator,
      developer: developer,
      owner: owner,
      production: production,
      ephemeral: ephemeral,
      candidate: candidate,
      template: name
    }
  end

  defp promoted(c, conn) do
    {:ok, view, _html} =
      conn |> log_in_person(c.developer) |> live(~p"/applications/ledger/promotions")

    assert has_element?(view, "#candidate-#{c.candidate.id}")

    # Two candidates of one version would otherwise offer the same words.
    assert has_element?(
             view,
             "#promote-#{c.candidate.id}-#{c.production.name}",
             "Promote #{c.ephemeral.name} to #{c.production.name}"
           )

    view
    |> element("#promote-#{c.candidate.id}-#{c.production.name}")
    |> render_click()

    Repo.one!(from p in Promotion, where: p.state == :requested)
  end

  # #696: a candidate whose capability another kind of principal may use, against v2 in force.
  defp regranted(c) do
    manifest =
      File.read!(@v2)
      |> Jason.decode!()
      |> put_in(["offers", "capabilities", Access.at(0), "principals"], ["agent", "human"])
      |> Jason.encode!()

    {:ok, candidate} =
      Deployments.deploy(Scope.for_person(c.developer), c.ephemeral, @later, manifest)

    Repo.update_all(from(d in Deployment, where: d.id == ^candidate.id), set: [state: :active])

    {:ok, promotion} =
      Promotions.request(Scope.for_person(c.developer), "ledger", candidate.id, c.production.name)

    promotion
  end

  defp changes_shown(view),
    do:
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#promotion-assistants .assistant-change")
      |> Enum.count()

  # A promotion's review, as the owner reads it unless `as:` names someone else; `refuse: true`
  # opens it at its refusal's address.
  defp reviewed(c, promotion, opts \\ []) do
    query = Keyword.take(opts, [:refuse])

    {:ok, view, _html} =
      build_conn()
      |> log_in_person(Keyword.get(opts, :as, c.owner))
      |> live(~p"/applications/ledger/promotions/#{promotion.id}?#{query}")

    view
  end

  # D-214 (#2152): what the candidate changes for an AI assistant, beside the rest of what it changes
  # in production, while it waits.
  describe "a review of what a promotion changes for an AI assistant" do
    @describetag evidence: "D-214"

    test "shows the capability it opens, who opens it, the confirmation and the guidance", c do
      document =
        Ehos.AssistantFixtures.document_with([
          {{"ledger.record_entry", "command"},
           %{"guidance" => "Ask for the amount.", "opened_by" => "domain"}}
        ])

      {:ok, candidate} =
        Deployments.deploy(Scope.for_person(c.developer), c.ephemeral, @later, File.read!(@v2),
          assistant: Jason.encode!(document)
        )

      Repo.update_all(from(d in Deployment, where: d.id == ^candidate.id), set: [state: :active])

      {:ok, promotion} =
        Promotions.request(
          Scope.for_person(c.developer),
          "ledger",
          candidate.id,
          c.production.name
        )

      view = reviewed(c, promotion)

      change =
        ~s(#promotion-assistants .assistant-change[data-capability="ledger.record_entry"][data-from="hidden"][data-to="listed"])

      assert has_element?(view, change)
      assert has_element?(view, change <> ~s( [data-opened-by="domain"]))
      assert has_element?(view, change <> ~s( [data-confirm="true"]))
      assert has_element?(view, change <> ~s( [data-guidance="from"]), "none")
      assert has_element?(view, change <> ~s( [data-guidance="to"]), "Ask for the amount.")
    end

    # #2154: a document may change a thousand capabilities, each with its guidance; the review sends
    # the first ones on each event, and the rest only to whoever asks for them.
    test "shows the first twenty changes, and the rest on demand", c do
      names = for n <- 1..22, do: "ledger.task_#{n}"

      manifest =
        File.read!(@v2)
        |> Jason.decode!()
        |> update_in(["offers", "capabilities"], fn offered ->
          offered ++
            for name <- names do
              "ledger." <> command = name

              %{
                "name" => name,
                "command" => command,
                "label" => "Task #{command}",
                "process" => "entries",
                "principals" => ["human"]
              }
            end
        end)
        |> Jason.encode!()

      document = Ehos.AssistantFixtures.document(for name <- names, do: {name, "command"})

      {:ok, candidate} =
        Deployments.deploy(Scope.for_person(c.developer), c.ephemeral, @later, manifest,
          assistant: Jason.encode!(document)
        )

      Repo.update_all(from(d in Deployment, where: d.id == ^candidate.id), set: [state: :active])

      {:ok, promotion} =
        Promotions.request(
          Scope.for_person(c.developer),
          "ledger",
          candidate.id,
          c.production.name
        )

      view = reviewed(c, promotion)

      assert changes_shown(view) == 20
      assert has_element?(view, "#promotion-assistants-more", "2 more")

      view |> element("#promotion-assistants-all") |> render_click()

      assert changes_shown(view) == 22
      refute has_element?(view, "#promotion-assistants-more")
    end

    # #2246: production's newest deployment, still starting, opens what the candidate opens, so the
    # list shows no change; the one before it hides it, and is in force again if the newer fails.
    test "names what only an earlier deployment that may be in force again hides", c do
      document = Ehos.AssistantFixtures.document([{"ledger.flag_entry", "command"}])

      {:ok, candidate} =
        Deployments.deploy(Scope.for_person(c.developer), c.ephemeral, @later, File.read!(@v2),
          assistant: Jason.encode!(document)
        )

      Repo.update_all(from(d in Deployment, where: d.id == ^candidate.id), set: [state: :active])

      %Deployment{} = built = Ecto.put_meta(candidate, state: :built)

      in_production = fn state, document_id, at ->
        Repo.insert!(%Deployment{
          built
          | id: nil,
            environment_id: c.production.id,
            object: "ledger-#{c.production.name}",
            state: state,
            assistant_document_id: document_id,
            inserted_at: at
        })
      end

      now = DateTime.utc_now()
      in_production.(:active, nil, DateTime.add(now, -60))
      in_production.(:activating, candidate.assistant_document_id, now)

      {:ok, promotion} =
        Promotions.request(
          Scope.for_person(c.developer),
          "ledger",
          candidate.id,
          c.production.name
        )

      view = reviewed(c, promotion)

      assert has_element?(view, "#assistants-opened-earlier", "ledger.flag_entry")
      assert has_element?(view, "#promotion-assistants", "none")
    end

    test "says none when the candidate changes nothing for an assistant", c do
      view = reviewed(c, promoted(c, build_conn()))
      assert has_element?(view, "#promotion-assistants", "none")
      refute has_element?(view, "#promotion-assistants .assistant-change")
    end
  end

  # #802: the way to production, and where the application is on it, at each step.
  # D-235: each version's step on the way to production, and one sentence for each production
  # environment, in place of the diagram of 5 steps (#802).
  # D-EI: what the candidate lets out to recipients, beside what it changes for an AI assistant,
  # while it waits.
  describe "a review of what a promotion lets out to recipients" do
    @describetag evidence: "D-EI"

    defp exporting_candidate(c, opts) do
      {:ok, candidate} =
        Deployments.deploy(
          Scope.for_person(c.developer),
          c.ephemeral,
          @later,
          File.read!(@v2),
          opts
        )

      Repo.update_all(from(d in Deployment, where: d.id == ^candidate.id), set: [state: :active])

      {:ok, promotion} =
        Promotions.request(
          Scope.for_person(c.developer),
          "ledger",
          candidate.id,
          c.production.name
        )

      promotion
    end

    test "marks a field marked personal and a field a person writes, and asks for the right to register",
         c do
      email =
        Ehos.EiExportFixtures.field(
          "email",
          Ehos.EiExportFixtures.leaf("string", "string", %{"x-ehos-contract-text" => true}),
          "plain",
          %{"personal_allowed" => true}
        )

      untyped = %{"view" => "entries", "field" => "account_id", "path" => [], "exit" => "plain"}
      pseudonym = %{untyped | "field" => "member_id", "exit" => "pseudonym"}

      document =
        update_in(
          Ehos.EiExportFixtures.export_document(%{"untyped_ids" => [untyped, pseudonym]}),
          ["views", Access.at(0), "fields"],
          &(&1 ++ [email])
        )

      promotion =
        exporting_candidate(c, ei_export: Ehos.EiExportFixtures.export_bytes(document))

      view = reviewed(c, promotion)

      entries = ~s(#promotion-ei-export [data-view="entries"][data-change="starts"])

      assert has_element?(view, entries <> " button[aria-expanded=false]", "Entries")

      assert has_element?(
               view,
               entries <> ~s( .ei-export-field[data-field="member_id"]),
               "pseudonym"
             )

      assert has_element?(
               view,
               entries <> ~s( .ei-export-field[data-field="email"] [data-mark="personal"])
             )

      assert has_element?(
               view,
               entries <> ~s( .ei-export-field[data-field="email"] [data-mark="free-text"])
             )

      refute has_element?(view, ~s(.ei-export-field[data-field="name"] [data-mark="free-text"]))

      for {field, said} <- [
            {"account_id", "Make sure that it names no person."},
            {"member_id", "The contract does not say what this identifier names."}
          ] do
        mark = entries <> ~s( .ei-export-field[data-field="#{field}"] [data-mark="untyped-id"])
        assert has_element?(view, mark, said)
      end

      assert has_element?(
               view,
               ~s{#promotion-ei-export tr:has([data-view="accounts"]) [data-mark="document"]},
               "Also as documents"
             )

      assert has_element?(
               view,
               entries <> ~s( .ei-export-field[data-field="lines"][data-path="amount"]),
               "lines.amount"
             )

      refute has_element?(view, ~s(#promotion-ei-export [data-view="audit_log"]))
      assert has_element?(view, "#promotion-ei-export-description", "starts to leave")
      assert has_element?(view, "#ei-export-widens")
      assert has_element?(view, ~s(#register-needed [data-reason="ei-export"]))
      refute has_element?(view, ~s(#register-needed [data-reason="authority"]))
    end

    test "says that nothing leaves with a candidate without an export document", c do
      promotion = exporting_candidate(c, [])
      view = reviewed(c, promotion)

      assert has_element?(view, "#promotion-ei-export-none", "nothing of the")
      assert has_element?(view, "#promotion-ei-export", "none")
      refute has_element?(view, "#promotion-ei-export-description")
      refute has_element?(view, "#ei-export-widens")
    end

    test "gives a candidate's refused document its reasons", c do
      refused = Ehos.EiExportFixtures.export_document(%{"application" => "orders"})

      promotion =
        exporting_candidate(c, ei_export: Ehos.EiExportFixtures.export_bytes(refused))

      assert has_element?(reviewed(c, promotion), "#promotion-ei-export-paused", "orders")
    end
  end

  describe "the step of a version" do
    defp tab(c, person \\ nil) do
      {:ok, view, _html} =
        build_conn()
        |> log_in_person(person || c.owner)
        |> live(~p"/applications/ledger/promotions")

      view
    end

    # Where the newest attempt is on its way to production, as the API gives it (#802).
    defp at(c) do
      {:ok, overview} = Promotions.overview(Scope.for_person(c.owner), "ledger")
      overview.way[c.production.id].at
    end

    defp state(deployment, state),
      do:
        Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id), set: [state: state])

    defp row(c), do: "#candidate-#{c.candidate.id}"
    defp promote(c), do: "#promote-#{c.candidate.id}-#{c.production.name}"
    defp waiting(c), do: "#waiting-#{c.candidate.id}-#{c.production.name}"
    defp approved(c), do: "#approved-candidate-#{c.candidate.id}-#{c.production.name}"
    defp in_production(c), do: "#in-production-candidate-#{c.candidate.id}-#{c.production.name}"
    defp sentence(c), do: "#production-#{c.production.name}"

    test "a deployment by hand not yet active has no row, and the diagram is gone", c do
      state(c.candidate, :activating)
      view = tab(c)
      assert at(c) == :deployed
      refute has_element?(view, row(c))
      refute has_element?(view, "#way")
      assert has_element?(view, sentence(c), "Runs no version of ledger")
    end

    # #1129: the Roles tab says the roles in force in production came with a promotion, and names
    # who approved it, which decided the deployment, not who asked for it.
    test "the Roles tab names the promotion and its approver for the roles in production", c do
      promotion = promoted(c, build_conn())
      {:ok, _approved} = Promotions.approve(Scope.for_person(c.owner), promotion.id)

      {:ok, view, _html} =
        build_conn() |> log_in_person(c.administrator) |> live(~p"/applications/ledger/access")

      row = ~s(#environments-#{c.production.id} .put-in-force[data-how="deployment"])
      assert has_element?(view, row, "from a promotion by #{c.owner.email}")
      refute has_element?(view, row, c.developer.email)
    end

    test "marks a candidate, its promotion asked for, approved, and in production", c do
      view = tab(c, c.developer)
      assert has_element?(view, row(c), "Candidate in")
      assert has_element?(view, promote(c))

      promotion = promoted(c, build_conn())
      view = tab(c, c.developer)
      assert has_element?(view, waiting(c), "Review its promotion to #{c.production.name}")
      refute has_element?(view, promote(c))
      assert has_element?(view, "#waits-in-#{c.production.name}", "waits for approval")

      {:ok, approved} = Promotions.approve(Scope.for_person(c.owner), promotion.id)
      assert at(c) == :approved
      view = tab(c)

      assert has_element?(
               view,
               ~s(#{approved(c)}[href="/applications/ledger/promotions/#{promotion.id}"]),
               "Approved, deploying to #{c.production.name}"
             )

      state(approved.deployment, :active)
      view = tab(c)
      refute has_element?(view, approved(c))
      assert has_element?(view, in_production(c), "Runs in #{c.production.name}")
      assert has_element?(view, sentence(c), "sha256:aaaaaaaaaaaa")

      # A newer candidate is the next attempt, while production runs the promoted version.
      {:ok, later} =
        Deployments.deploy(Scope.for_person(c.developer), c.ephemeral, @later, File.read!(@v2))

      state(later, :active)
      assert at(c) == :candidate
      view = tab(c, c.developer)
      assert has_element?(view, "#promote-#{later.id}-#{c.production.name}")
      refute has_element?(view, "#in-production-candidate-#{later.id}-#{c.production.name}")

      # The production tab names the promotion that brought what runs there.
      {:ok, tab, _html} =
        build_conn()
        |> log_in_person(c.developer)
        |> live(~p"/applications/ledger/environments/#{c.production.name}")

      assert has_element?(
               tab,
               "#in-force-promotion[href='/applications/ledger/promotions/#{promotion.id}']"
             )
    end

    # As setting a secret rolls production (D-99): the same image and manifest, a deployment no
    # promotion names.
    defp rotated(deployment, state) do
      deployment
      |> Ecto.put_meta(state: :built)
      |> Map.merge(%{id: nil, state: state, inserted_at: nil, promotion: nil})
      |> Repo.insert!()
    end

    test "stays in production while a rotation starts there, and names its promotion after", c do
      promotion = promoted(c, build_conn())
      {:ok, approved} = Promotions.approve(Scope.for_person(c.owner), promotion.id)
      state(approved.deployment, :active)

      rotation = rotated(approved.deployment, :pending)
      assert at(c) == :in_production
      assert has_element?(tab(c), in_production(c))

      state(rotation, :active)
      state(approved.deployment, :superseded)
      assert at(c) == :in_production
      assert has_element?(tab(c), in_production(c))

      {:ok, tab, _html} =
        build_conn()
        |> log_in_person(c.developer)
        |> live(~p"/applications/ledger/environments/#{c.production.name}")

      assert has_element?(
               tab,
               "#in-force-promotion[href='/applications/ledger/promotions/#{promotion.id}']"
             )
    end

    test "names after a rotation the promotion whose deployment ran, not a later one that failed",
         c do
      approved = approved_active(c)
      rotation = rotated(approved.deployment, :active)
      state(approved.deployment, :superseded)

      # The same candidate promoted again, its deployment failed.
      {:ok, again} =
        Promotions.request(
          Scope.for_person(c.developer),
          "ledger",
          c.candidate.id,
          c.production.name
        )

      {:ok, failed} = Promotions.approve(Scope.for_person(c.owner), again.id)
      state(failed.deployment, :failed)
      state(rotation, :active)

      {:ok, tab, _html} =
        build_conn()
        |> log_in_person(c.developer)
        |> live(~p"/applications/ledger/environments/#{c.production.name}")

      assert has_element?(
               tab,
               "#in-force-promotion[href='/applications/ledger/promotions/#{approved.id}']"
             )
    end

    test "goes back to the candidate when production did not start the approved one", c do
      promotion = promoted(c, build_conn())
      {:ok, approved} = Promotions.approve(Scope.for_person(c.owner), promotion.id)
      state(approved.deployment, :failed)

      assert at(c) == :candidate
      view = tab(c, c.developer)
      refute has_element?(view, approved(c))
      refute has_element?(view, in_production(c))
      assert has_element?(view, promote(c))
    end

    defp approved_active(c) do
      promotion =
        Promotions.request(
          Scope.for_person(c.developer),
          "ledger",
          c.candidate.id,
          c.production.name
        )
        |> elem(1)

      {:ok, approved} = Promotions.approve(Scope.for_person(c.owner), promotion.id)
      state(approved.deployment, :active)
      approved
    end

    defp later_candidate(c) do
      {:ok, later} =
        Deployments.deploy(Scope.for_person(c.developer), c.ephemeral, @later, File.read!(@v2))

      state(later, :active)
      later
    end

    test "takes a candidate decided before the promoted one for no new attempt", c do
      older = later_candidate(c)
      before = DateTime.add(c.candidate.inserted_at, -60, :second)
      Repo.update_all(from(d in Deployment, where: d.id == ^older.id), set: [inserted_at: before])
      state(c.candidate, :active)
      approved_active(c)

      assert at(c) == :in_production
    end

    test "takes a candidate decided while a promotion waited for the next attempt", c do
      later_candidate(c)
      state(c.candidate, :active)
      approved_active(c)

      assert at(c) == :candidate
    end

    test "keeps a newer candidate the next attempt after a rotation in production", c do
      approved = approved_active(c)
      later_candidate(c)
      rotation = rotated(approved.deployment, :active)
      state(approved.deployment, :superseded)
      assert rotation.image_digest == approved.deployment.image_digest

      assert at(c) == :candidate
    end

    test "tells production's side only to someone who acts there", c do
      promotion = promoted(c, build_conn())
      {:ok, approved} = Promotions.approve(Scope.for_person(c.owner), promotion.id)
      tester = person_fixture()

      bind_role(
        tester,
        "ehos.application_administrator",
        {:application, c.candidate.application_id, c.ephemeral.id}
      )

      view = tab(c, tester)
      refute has_element?(view, approved(c))
      assert has_element?(view, sentence(c), "EHOS shows its state only")
      assert has_element?(tab(c), approved(c))

      state(approved.deployment, :active)
      view = tab(c, tester)
      assert has_element?(view, row(c))
      refute has_element?(view, in_production(c))
      refute has_element?(view, sentence(c), "sha256:")
      assert has_element?(tab(c), in_production(c))
    end

    test "goes back to the candidate when its promotion is refused", c do
      promotion = promoted(c, build_conn())
      {:ok, _refused} = Promotions.refuse(Scope.for_person(c.owner), promotion.id, "Not yet.")
      assert at(c) == :candidate
      view = tab(c, c.developer)
      refute has_element?(view, waiting(c))
      assert has_element?(view, promote(c))
    end

    # #805: the list follows the application's deployments while it is open, as the poller moves
    # them.
    test "marks production once its deployment is active, without a reload", c do
      promotion = promoted(c, build_conn())
      {:ok, approved} = Promotions.approve(Scope.for_person(c.owner), promotion.id)
      view = tab(c)
      assert has_element?(view, approved(c))

      activated(approved.deployment)

      assert has_element?(view, in_production(c))
      refute has_element?(view, approved(c))
    end
  end

  describe "the Overview of the application" do
    test "says what runs in production and what waits for a decision, and leads to Promotions",
         c do
      {:ok, view, _html} =
        build_conn() |> log_in_person(c.developer) |> live(~p"/applications/ledger")

      assert has_element?(view, "#in-production #production-#{c.production.name}")
      assert has_element?(view, "#waiting-candidate-#{c.candidate.id}", c.ephemeral.name)

      assert has_element?(
               view,
               "#waiting-candidate-#{c.candidate.id}-promotions[href='/applications/ledger/promotions#candidate-#{c.candidate.id}']"
             )

      promotion = promoted(c, build_conn())

      {:ok, view, _html} =
        build_conn() |> log_in_person(c.administrator) |> live(~p"/applications/ledger")

      review = "/applications/ledger/promotions/#{promotion.id}"
      assert has_element?(view, "#waiting-promotion-#{promotion.id}", c.developer.email)
      assert has_element?(view, "#waiting-promotion-#{promotion.id}-review[href='#{review}']")
      refute has_element?(view, "#waiting-candidate-#{c.candidate.id}")

      {:ok, _approved} = Promotions.approve(Scope.for_person(c.owner), promotion.id)
      refute has_element?(view, "#waiting-promotion-#{promotion.id}")
    end

    # D-145: a reader whose bindings went since the page opened is not refused on each event.
    test "an event read for someone who may no longer read the promotions records no refusal",
         c do
      {:ok, view, _html} =
        build_conn() |> log_in_person(c.developer) |> live(~p"/applications/ledger")

      assert has_element?(view, "#in-production")

      Repo.delete_all(
        from b in Ehos.Authority.RoleBinding, where: b.principal_id == ^c.developer.id
      )

      send(view.pid, {Promotions, :decided, nil})

      refute has_element?(view, "#in-production")

      assert Repo.all(
               from e in Ehos.Audit.Event,
                 where: e.action == "promotion.read" and e.outcome == :refused
             ) == []
    end

    # #649, D-105: that production moved past a waiting request is told only to someone who acts
    # there.
    test "says a waiting request is behind production only to someone who acts there", c do
      promotion = promoted(c, build_conn())

      Repo.update_all(from(p in Promotion, where: p.id == ^promotion.id),
        set: [in_force_digest: "sha256:old"]
      )

      {:ok, view, _html} =
        build_conn() |> log_in_person(c.administrator) |> live(~p"/applications/ledger")

      assert has_element?(
               view,
               "#waiting-promotion-#{promotion.id}",
               "Production runs another version"
             )

      outsider = person_fixture()

      bind_role(
        outsider,
        "ehos.application_administrator",
        {:application, promotion.application_id, c.ephemeral.id}
      )

      {:ok, view, _html} =
        build_conn() |> log_in_person(outsider) |> live(~p"/applications/ledger")

      assert has_element?(view, "#waiting-promotion-#{promotion.id}")

      refute has_element?(
               view,
               "#waiting-promotion-#{promotion.id}",
               "Production runs another version"
             )
    end
  end

  # The cluster reports `deployment` available on its own image, and the poller compares it.
  defp activated(deployment) do
    deployment = Repo.reload!(deployment)

    _moved =
      Deployments.reconcile(
        %{
          deployment.object => %{
            "metadata" => %{"name" => deployment.object, "generation" => 1},
            "spec" => deployment.spec,
            "status" => %{
              "deployment" => deployment.id,
              "image" => deployment.image_digest,
              "conditions" => [
                %{"type" => "Available", "status" => "True", "reason" => "Available"},
                %{
                  "type" => "Progressing",
                  "status" => "True",
                  "reason" => "NewReplicaSetAvailable"
                }
              ]
            }
          }
        },
        pending_after: 30_000
      )

    %Deployment{state: :active} = Repo.reload!(deployment)
  end

  test "what changes in grants is told while it waits and once approved, in tense", c do
    promotion = regranted(c)

    view = reviewed(c, promotion)

    assert has_element?(
             view,
             "#grants-changed[data-state=requested] [data-tense=present]",
             "This changes what people can do"
           )

    assert has_element?(view, "#grants-changed", "ledger.flag_entry")
    assert has_element?(view, ~s(#register-needed [data-reason="authority"]))
    refute has_element?(view, ~s(#register-needed [data-reason="ei-export"]))

    bind_role(
      c.owner,
      "ehos.registrar",
      {:application, promotion.application_id, c.production.id}
    )

    view = reviewed(c, promotion)
    refute has_element?(view, "#register-needed")

    view |> element("#approve") |> render_click()
    assert %Promotion{state: :approved} = Repo.reload!(promotion)

    assert has_element?(
             view,
             "#grants-changed[data-state=approved] [data-tense=past]",
             "This changed what people can do"
           )
  end

  # D-41 (#1918): a candidate that starts to publish and subscribe to events puts another
  # authority in force, and its review names them for whoever approves it.
  @tag evidence: "D-41"
  test "a review names the events a candidate starts to publish and subscribe to", c do
    manifest =
      File.read!(@v2)
      |> Jason.decode!()
      |> Map.put("schema", "ehos.manifest/v10")
      |> put_in(["offers", "publishes"], [
        %{
          "name" => "ledger.entry_recorded.v1",
          "fields" => [%{"name" => "entry_id", "type" => "id"}]
        }
      ])
      |> put_in(["needs", "subscribes"], [
        %{"name" => "billing.invoice_issued.v1", "consumers" => ["ledger.books:inbox:issued"]}
      ])
      |> Jason.encode!()

    {:ok, candidate} =
      Deployments.deploy(Scope.for_person(c.developer), c.ephemeral, @later, manifest)

    Repo.update_all(from(d in Deployment, where: d.id == ^candidate.id), set: [state: :active])

    {:ok, promotion} =
      Promotions.request(Scope.for_person(c.developer), "ledger", candidate.id, c.production.name)

    view = reviewed(c, promotion)

    assert has_element?(view, "#promotion-publications-added", "ledger.entry_recorded.v1")
    assert has_element?(view, "#promotion-publications-added", "entry_id: id")
    assert has_element?(view, "#promotion-subscriptions-added", "billing.invoice_issued.v1")
    assert has_element?(view, "#register-needed")
  end

  # #722: production's clerk may grant auditor, and the candidate grows auditor under that rule.
  @tag evidence: "D-112"
  test "a review says who may grant a role that grows under a rule that does not change", c do
    ruled = fn auditor_capabilities ->
      File.read!(@v2)
      |> Jason.decode!()
      |> Map.put("schema", "ehos.manifest/v5")
      |> update_in(["offers", "roles"], fn roles ->
        Enum.map(roles, fn
          %{"name" => "ledger.clerk"} = clerk ->
            Map.put(clerk, "may_grant", ["ledger.auditor"])

          %{"name" => "ledger.auditor"} = auditor ->
            %{auditor | "capabilities" => auditor_capabilities}
        end)
      end)
      |> Jason.encode!()
    end

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    {:ok, in_force, :created} = Applications.submit_manifest(admin, ruled.(["ledger.flag_entry"]))
    {:ok, _} = put_in_force(admin, in_force, c.production)

    {:ok, candidate} =
      Deployments.deploy(
        Scope.for_person(c.developer),
        c.ephemeral,
        @later,
        ruled.(["ledger.flag_entry", "ledger.record_entry"])
      )

    Repo.update_all(from(d in Deployment, where: d.id == ^candidate.id), set: [state: :active])

    {:ok, promotion} =
      Promotions.request(Scope.for_person(c.developer), "ledger", candidate.id, c.production.name)

    view = reviewed(c, promotion)

    assert has_element?(view, "#promotion-grants-widened", "none")

    assert has_element?(
             view,
             ~s(#promotion-grantable-grown .grantable-change[data-role="ledger.auditor"]),
             ~r/ledger\.clerk\s+may grant\s+ledger\.auditor,\s+which\s+gains\s+ledger\.record_entry/
           )
  end

  test "what would have changed in grants is not told as a change once refused", c do
    promotion = regranted(c)

    view = reviewed(c, promotion)
    view |> element("#refuse-promotion") |> render_click()
    view |> form("#refuse-form", refusal: %{reason: "not this one"}) |> render_submit()

    assert %Promotion{state: :refused} = Repo.reload!(promotion)
    assert has_element?(view, "#not-applied[data-state=refused]")
    refute has_element?(view, "#grants-changed")
    refute has_element?(view, "#register-needed")
  end

  # #705: nor once withdrawn, to the owner, who was told of both while it waited.
  test "what would have changed in grants is not told as a change once withdrawn", c do
    promotion = regranted(c)

    view = reviewed(c, promotion)
    assert has_element?(view, "#grants-changed[data-state=requested]")
    assert has_element?(view, "#register-needed")

    reviewed(c, promotion, as: c.developer) |> element("#withdraw") |> render_click()
    assert %Promotion{state: :withdrawn} = Repo.reload!(promotion)

    view = reviewed(c, promotion)
    assert has_element?(view, "#not-applied[data-state=withdrawn]")
    refute has_element?(view, "#grants-changed")
    refute has_element?(view, "#register-needed")
  end

  test "a developer promotes a candidate, and the owner approves it from what waits", c do
    promotion = promoted(c, c.conn)

    {:ok, view, _html} = build_conn() |> log_in_person(c.owner) |> live(~p"/promotions")
    assert has_element?(view, "#waiting-#{promotion.id}")
    # #764: what waits links the promotion's own page.
    assert has_element?(
             view,
             "#waiting-#{promotion.id} a[href='/applications/ledger/promotions/#{promotion.id}']"
           )

    view = reviewed(c, promotion)

    assert has_element?(view, "#promotion-review")
    assert has_element?(view, "#not-verified")

    assert has_element?(
             view,
             "#authority-unchanged[data-state=requested] [data-tense=present]",
             "changes no one"
           )

    assert view |> element("#review-image") |> render() =~ c.candidate.image_digest

    view |> element("#approve") |> render_click()

    assert %Promotion{state: :approved} = Repo.reload!(promotion)
    refute has_element?(view, "#approve")

    # #689: once approved, it says in the past what it changed, beside what was in force then.
    assert has_element?(
             view,
             "#authority-unchanged[data-state=approved] [data-tense=past]",
             "changed no one"
           )

    assert has_element?(view, "#review-in-force-asked")
  end

  # #764: a promotion is asked for from the list, and reviewed on its own page; the list shows
  # no review.
  test "asking for a promotion opens its page, and the list only lists", c do
    {:ok, view, _html} =
      c.conn |> log_in_person(c.developer) |> live(~p"/applications/ledger/promotions")

    view |> element("#promote-#{c.candidate.id}-#{c.production.name}") |> render_click()
    promotion = Repo.one!(from p in Promotion, where: p.state == :requested)

    assert_patch(view, ~p"/applications/ledger/promotions/#{promotion.id}")
    assert has_element?(view, "#promotion-review")
    # D-239: the application's header stays; the review's line is under the tabs.
    assert has_element?(view, "#object-header h1", "ledger")
    assert has_element?(view, "#level-header h2", "Review of a promotion")
    assert page_title(view) =~ "Review of a promotion · ledger"
    refute has_element?(view, "#builds")
    refute has_element?(view, "#promotions")

    view |> element("#level-back") |> render_click()
    assert_patch(view, ~p"/applications/ledger/promotions")
    refute page_title(view) =~ "Review of a promotion"

    assert has_element?(
             view,
             ~s(#promotion-#{promotion.id}-open[href="/applications/ledger/promotions/#{promotion.id}"])
           )

    refute has_element?(view, "#promotion-review")
  end

  # #764: the review shows where to try the candidate, and the list is read again when it is
  # shown, so a decision made elsewhere is there.
  test "a promotion's page shows where to try it, and the list is read again on the way back",
       c do
    promotion = promoted(c, c.conn)
    view = reviewed(c, promotion)

    # As the candidates list shows it, while it runs.
    assert has_element?(view, "#review-address-0[href^='https://']")

    {:ok, _} = Promotions.withdraw(Scope.for_person(c.developer), promotion.id)

    view |> element("#level-back") |> render_click()
    assert has_element?(view, "#promotion-#{promotion.id}", "withdrawn")
  end

  # #764: the old address patched to from a list already open leads to the promotion's page too.
  test "the old address, patched to from the list, replaces itself with the page's", c do
    promotion = promoted(c, c.conn)

    {:ok, view, _html} =
      build_conn() |> log_in_person(c.owner) |> live(~p"/applications/ledger/promotions")

    render_patch(view, ~p"/applications/ledger/promotions?#{[promotion: promotion.id]}")
    assert_patch(view, ~p"/applications/ledger/promotions/#{promotion.id}")
    assert has_element?(view, "#promotion-review")
  end

  # D-129: a candidate shows where it came from, under a label from its kind, never from its text,
  # and its promotion's production deployment keeps it.
  @tag evidence: "D-129"
  test "a candidate shows where it came from, and production keeps it once approved", c do
    run = %{
      "kind" => "github_run",
      "repository" => "EmpoweredHouse/ledger",
      "ref" => "refs/pull/42/merge",
      "commit" => String.duplicate("a", 40),
      "event" => "pull_request",
      "run_id" => 40_001,
      "run_attempt" => 2
    }

    Repo.update_all(from(d in Deployment, where: d.id == ^c.candidate.id), set: [source: run])

    {:ok, view, _html} =
      c.conn |> log_in_person(c.developer) |> live(~p"/applications/ledger/promotions")

    candidate = "#candidate-source-#{c.candidate.id}[data-kind=github_run]"
    assert has_element?(view, candidate, "From GitHub's token")
    assert has_element?(view, candidate, "pull request #42")

    assert has_element?(
             view,
             candidate <> " a[href='https://github.com/EmpoweredHouse/ledger/pull/42']"
           )

    assert has_element?(view, candidate, "test-merge commit")

    assert has_element?(
             view,
             candidate <>
               " a[href='https://github.com/EmpoweredHouse/ledger/actions/runs/40001/attempts/2']"
           )

    promotion = promoted(c, c.conn)
    view = reviewed(c, promotion)
    assert has_element?(view, "#review-source[data-kind=github_run]", "pull request #42")

    # A format character in a branch's name GitHub signed is shown, never applied.
    Repo.update_all(from(d in Deployment, where: d.id == ^c.candidate.id),
      set: [source: %{run | "ref" => "refs/heads/\u202emain"}]
    )

    view = reviewed(c, promotion)
    assert has_element?(view, "#review-source", "branch <U+202E>main")
    refute render(view) =~ "\u202e"

    Repo.update_all(from(d in Deployment, where: d.id == ^c.candidate.id), set: [source: run])
    view = reviewed(c, promotion)

    view |> element("#approve") |> render_click()
    %Promotion{deployment_id: production} = Repo.reload!(promotion)
    assert Repo.get!(Deployment, production).source == run

    # A stated one says whose statement it is, its stater's whoever decides the next deployment,
    # and links nothing.
    stated = %{
      "kind" => "stated",
      "commit" => String.duplicate("b", 40),
      "ref" => "refs/heads/main",
      "stated_by" => "ada@example.com"
    }

    Repo.update_all(from(d in Deployment, where: d.id == ^c.candidate.id), set: [source: stated])

    {:ok, view, _html} =
      c.conn |> log_in_person(c.developer) |> live(~p"/applications/ledger/promotions")

    candidate = "#candidate-source-#{c.candidate.id}[data-kind=stated]"
    assert has_element?(view, candidate, "Stated by ada@example.com")
    refute has_element?(view, candidate <> " a")
    refute has_element?(view, candidate, "From GitHub's token")
  end

  # #764: the address a review had below the list, in mail and bookmarks, leads to its page.
  test "the old address of a review, and of its refusal, leads to its page", c do
    promotion = promoted(c, c.conn)
    conn = build_conn() |> log_in_person(c.owner)

    assert {:error, {:live_redirect, %{to: to}}} =
             live(conn, ~p"/applications/ledger/promotions?#{[promotion: promotion.id]}")

    assert to == ~p"/applications/ledger/promotions/#{promotion.id}"

    assert {:error, {:live_redirect, %{to: to}}} =
             live(
               conn,
               ~p"/applications/ledger/promotions?#{[promotion: promotion.id, refuse: true]}"
             )

    assert to == ~p"/applications/ledger/promotions/#{promotion.id}?#{[refuse: true]}"

    {:ok, view, _html} = live(conn, to)
    assert has_element?(view, "#refuse-form")
  end

  # #750: an approval without a second person is marked where it is listed and in its review;
  # one with a second person is not.
  test "a self-approval is marked in the list and its review", c do
    promotion = promoted(c, c.conn)
    {:ok, approved} = Promotions.approve(Scope.for_person(c.owner), promotion.id)

    view = reviewed(c, approved)
    refute has_element?(view, "#self-approved")
    render_patch(view, ~p"/applications/ledger/promotions")
    refute has_element?(view, "#self-approved-#{promotion.id}")

    # As Ehos.Promotions records one made while four eyes is off (promotions_four_eyes_test.exs).
    Repo.update_all(from(p in Promotion, where: p.id == ^promotion.id),
      set: [four_eyes: false, self_approved: true]
    )

    view = reviewed(c, approved)
    assert has_element?(view, "#self-approved", "No second person approved it")
    render_patch(view, ~p"/applications/ledger/promotions")
    assert has_element?(view, "#self-approved-#{promotion.id}", "self-approved")
  end

  # #2390: a deployment takes no v1 manifest, so the review of a waiting promotion of one says why
  # production would refuse it, and offers to refuse it.
  test "the review of a waiting promotion whose manifest is a v1 says production refuses it", c do
    promotion = promoted(c, c.conn)
    admin = Scope.for_person(c.administrator)

    {:ok, v1, :created} =
      Applications.submit_manifest(
        admin,
        File.read!("test/support/fixtures/manifests/ledger.json")
      )

    Repo.update_all(from(p in Promotion, where: p.id == ^promotion.id),
      set: [manifest_version_id: v1.id]
    )

    view = reviewed(c, promotion)
    assert has_element?(view, "#production-refusals", "ehos.manifest/v2 or later")
    assert has_element?(view, "#refuse-promotion")
  end

  # #711: only `refuse=true` opens the form; any other value is the review's address.
  test "an address with another value of refuse is the review's", c do
    promotion = promoted(c, c.conn)
    review = ~p"/applications/ledger/promotions/#{promotion.id}"

    view = reviewed(c, promotion)

    for value <- ["false", "", "1"] do
      render_patch(view, review <> "?refuse=#{value}")
      assert_patch(view, review)
      refute has_element?(view, "#refuse-form")
    end
  end

  # #710, as #688 for forms: the refusal's address, for someone who may not refuse, is the review's.
  test "the refusal's address takes someone who may not refuse to the review", c do
    promotion = promoted(c, c.conn)
    review = ~p"/applications/ledger/promotions/#{promotion.id}"

    view = reviewed(c, promotion, as: c.developer)
    refute has_element?(view, "#refuse-promotion")

    # It is read once, not again by the patch back to its own address.
    {_html, read} =
      Ehos.Queries.made_by(view.pid, fn ->
        render_patch(
          view,
          ~p"/applications/ledger/promotions/#{promotion.id}?#{[refuse: true]}"
        )
      end)

    assert_patch(view, review)
    refute has_element?(view, "#refuse-form")
    assert Enum.count(read, &(&1 == "promotions")) == 1
  end

  # #710: a decision that lands while the refusal's form is open, a crafted or late approval, takes
  # the form with it.
  test "a promotion decided while its refusal's form is open shows no form", c do
    promotion = regranted(c)

    bind_role(
      c.owner,
      "ehos.registrar",
      {:application, promotion.application_id, c.production.id}
    )

    view = reviewed(c, promotion, refuse: true)

    assert has_element?(view, "#refuse-form")

    render_click(view, "approve", %{"id" => promotion.id})

    assert %Promotion{state: :approved} = Repo.reload!(promotion)
    refute has_element?(view, "#refuse-form")
    # #711: and its address with it.
    assert_patch(view, ~p"/applications/ledger/promotions/#{promotion.id}")
  end

  # #730: a decision that did not decide leaves the promotion waiting, and the form open with what
  # was written; a patch to the review's address would have closed it.
  test "an approval that fails while the refusal's form is open keeps the form", c do
    promotion = promoted(c, c.conn)
    view = reviewed(c, promotion, refuse: true)

    long = String.duplicate("a", 1025)
    view |> form("#refuse-form", refusal: %{reason: long}) |> render_submit()
    assert has_element?(view, "#refusal_reason-errors", "1 to 1024 characters")
    refute has_element?(view, "#flash-error")
    Repo.delete_all(from b in Ehos.Resources.Binding, where: b.environment_id == ^c.production.id)

    render_click(view, "approve", %{"id" => promotion.id})

    assert Repo.reload!(promotion).state == :requested
    assert has_element?(view, "#flash-error", "cannot bind")
    assert has_element?(view, "#refuse-form textarea", long)

    # A withdrawal by someone who may not withdraw it, likewise, named in another case.
    render_click(view, "withdraw", %{"id" => String.upcase(promotion.id)})

    assert Repo.reload!(promotion).state == :requested
    assert has_element?(view, "#flash-error", "needs a capability")
    assert has_element?(view, "#refuse-form textarea", long)
  end

  # #730: a crafted decision on another promotion, which leaves it waiting, does not carry the
  # form there.
  test "a failed decision on another promotion takes it to that one's review, no form", c do
    promotion = promoted(c, c.conn)
    other = environment_fixture(%{type: "production"})
    default_binding_fixture(other, resource_fixture(serves: :production))
    admin = person_fixture()
    bind_role(admin, "ehos.administrator")
    {:ok, version, _} = Applications.submit_manifest(Scope.for_person(admin), File.read!(@v2))
    {:ok, _} = put_in_force(Scope.for_person(admin), version, other)

    {:ok, theirs} =
      Promotions.request(Scope.for_person(c.developer), "ledger", c.candidate.id, other.name)

    Repo.delete_all(from b in Ehos.Resources.Binding, where: b.environment_id == ^other.id)
    view = reviewed(c, promotion, refuse: true)

    render_click(view, "approve", %{"id" => theirs.id})

    assert Repo.reload!(theirs).state == :requested
    assert_patch(view, ~p"/applications/ledger/promotions/#{theirs.id}")
    refute has_element?(view, "#refuse-form")
  end

  # #730: and one whose review cannot be read afterwards says both, the decision's first, and
  # leaves the refusal's address.
  test "a decision on a promotion not read afterwards says so after its own error", c do
    promotion = promoted(c, c.conn)
    view = reviewed(c, promotion, refuse: true)

    # Another application's now: the owner may neither decide it nor read it here. Named for this
    # test alone, so no other test waits on it or it on another (#768).
    admin = person_fixture()
    bind_role(admin, "ehos.administrator")
    other = rename_manifest(manifest_fixture(), "other#{System.unique_integer([:positive])}")

    {:ok, version, :created} =
      Applications.submit_manifest(Scope.for_person(admin), Jason.encode!(other))

    Repo.update_all(from(p in Promotion, where: p.id == ^promotion.id),
      set: [application_id: version.application_id]
    )

    render_click(view, "approve", %{"id" => promotion.id})

    # #764: its page, with nothing to show, leads to the list, which says why.
    assert_patch(view, ~p"/applications/ledger/promotions")
    assert has_element?(view, "#flash-error", ~r/\.\s+EHOS cannot show this promotion/)
    refute has_element?(view, "#promotion-review")
    refute has_element?(view, "#refuse-form")
  end

  # #764: someone whose bindings went while a promotion's page was open is sent away after a
  # decision, as the list sends them away.
  test "a decision by someone who may no longer read the promotions sends them away", c do
    promotion = promoted(c, c.conn)
    view = reviewed(c, promotion, as: c.developer)

    Repo.delete_all(
      from b in Ehos.Authority.RoleBinding, where: b.principal_id == ^c.developer.id
    )

    # Its requester may withdraw it whatever they hold; reading it again is what they may not.
    render_click(view, "withdraw", %{"id" => promotion.id})
    assert Repo.reload!(promotion).state == :withdrawn
    assert_redirect(view, ~p"/")
  end

  # D-235: a move read again for someone whose bindings went sends them away before the overview
  # records a refusal for each move (D-145).
  test "a move seen by someone who may no longer read the promotions sends them away, unrecorded",
       c do
    {:ok, view, _html} =
      build_conn() |> log_in_person(c.developer) |> live(~p"/applications/ledger/promotions")

    Repo.delete_all(
      from b in Ehos.Authority.RoleBinding, where: b.principal_id == ^c.developer.id
    )

    send(view.pid, {Deployments, :moved, nil})

    assert_redirect(view, ~p"/")

    assert Repo.all(
             from e in Ehos.Audit.Event,
               where: e.action == "promotion.read" and e.outcome == :refused
           ) == []
  end

  # #730: one that found no such promotion says it once.
  test "a decision on a promotion that is gone says so once", c do
    promotion = promoted(c, c.conn)
    view = reviewed(c, promotion, refuse: true)
    Repo.delete!(promotion)

    render_click(view, "approve", %{"id" => promotion.id})

    assert_patch(view, ~p"/applications/ledger/promotions")
    assert has_element?(view, "#flash-error", "No such application")
    refute has_element?(view, "#flash-error", "EHOS cannot show this promotion")
  end

  test "four eyes keeps the developer from approving their own, and the owner refuses it", c do
    promotion = promoted(c, c.conn)
    bind_role(c.developer, "ehos.process_owner", {:application, promotion.application_id})

    view = reviewed(c, promotion, as: c.developer)

    assert has_element?(view, "#self-approval")
    refute has_element?(view, "#approve")

    view = reviewed(c, promotion)

    # #710: the decisions stand in a row; refusing opens its reason's form in their place, at an
    # address of its own, and Cancel goes back to them.
    assert has_element?(view, "#review-actions #approve")
    refute has_element?(view, "#refuse-form")

    # #758: each decision says what follows from it, beside the buttons.
    assert has_element?(view, "#approve-explained", "EHOS deploys this image")
    assert has_element?(view, "#refuse-explained", "sees your reason")
    view |> element("#refuse-promotion") |> render_click()

    assert_patch(
      view,
      ~p"/applications/ledger/promotions/#{promotion.id}?#{[refuse: true]}"
    )

    refute has_element?(view, "#review-actions")
    view |> element("#refuse-cancel") |> render_click()
    assert_patch(view, ~p"/applications/ledger/promotions/#{promotion.id}")
    assert has_element?(view, "#review-actions")

    view |> element("#refuse-promotion") |> render_click()

    # A reason refused keeps the form, with what was written, and why under it.
    view |> form("#refuse-form", refusal: %{reason: ""}) |> render_submit()
    assert Repo.reload!(promotion).state == :requested
    assert has_element?(view, "#refusal_reason-errors", "1 to 1024 characters")
    assert has_element?(view, "#refuse-form")

    long = String.duplicate("a", 1025)
    view |> form("#refuse-form", refusal: %{reason: long}) |> render_submit()
    assert Repo.reload!(promotion).state == :requested
    assert has_element?(view, "#refuse-form textarea", long)

    view
    |> form("#refuse-form", refusal: %{reason: String.duplicate("a", 16_385)})
    |> render_submit()

    refute has_element?(view, "#refuse-form textarea", "aaaa")

    reason = "not before the audit, " <> String.duplicate("and the auditor's notes ", 40)
    view |> form("#refuse-form", refusal: %{reason: reason}) |> render_submit()
    assert %Promotion{state: :refused, reason: ^reason} = Repo.reload!(promotion)
    assert_patch(view, ~p"/applications/ledger/promotions/#{promotion.id}")
    refute has_element?(view, "#refuse-form")

    # #758: a long reason is cut to two lines in the list, and whole in the review.
    assert has_element?(view, "#review-reason", "not before the audit")
    render_patch(view, ~p"/applications/ledger/promotions")
    assert has_element?(view, "#reason-#{promotion.id}.line-clamp-2")
    render_patch(view, ~p"/applications/ledger/promotions/#{promotion.id}")

    # #689: a refused one changed nothing, and needs no one's register right.
    assert has_element?(view, "#not-applied[data-state=refused]")
    refute has_element?(view, "#authority-unchanged")
    refute has_element?(view, "#register-needed")
  end

  test "a review says what production would refuse, what changed, and what needs more", c do
    promotion = promoted(c, c.conn)

    # Nothing in force in production now: its authority changes, and not as at the request.
    Repo.delete_all(
      from v in Ehos.Applications.VersionInForce, where: v.environment_id == ^c.production.id
    )

    Repo.delete_all(from b in Ehos.Resources.Binding, where: b.environment_id == ^c.production.id)

    view = reviewed(c, promotion)

    assert has_element?(view, "#in-force-changed")
    assert has_element?(view, "#production-refusals")
    assert has_element?(view, "#register-needed")
    refute has_element?(view, "#approve")
  end

  test "Approve is not offered while production would refuse it", c do
    promotion = promoted(c, c.conn)
    Repo.delete_all(from b in Ehos.Resources.Binding, where: b.environment_id == ^c.production.id)

    view = reviewed(c, promotion)

    refute has_element?(view, "#in-force-changed")
    assert has_element?(view, "#production-refusals")
    refute has_element?(view, "#approve")
  end

  test "an approval refused meanwhile says why", c do
    promotion = promoted(c, c.conn)

    view = reviewed(c, promotion)

    {:ok, _} = Ehos.Promotions.withdraw(Scope.for_person(c.developer), promotion.id)

    # The page drops Approve once it hears of the withdrawal (#805); a click sent before it did
    # is refused all the same.
    refute has_element?(view, "#approve")
    assert render_click(view, "approve", %{"id" => promotion.id}) =~ "already decided"
    refute has_element?(view, "#withdraw")
  end

  test "a promotion that is not the application's is not reviewed", c do
    id = Ecto.UUID.generate()
    conn = build_conn() |> log_in_person(c.developer)

    # #764: its page leads to the list, which says why; at its refusal's address too (#730).
    for path <- [
          ~p"/applications/ledger/promotions/#{id}",
          ~p"/applications/ledger/promotions/#{id}?#{[refuse: true]}"
        ] do
      assert {:error, {:live_redirect, %{to: "/applications/ledger/promotions", flash: flash}}} =
               live(conn, path)

      assert flash["error"] =~ "EHOS cannot show this promotion"
    end

    # Patched to from the list, the same.
    {:ok, view, _html} = live(conn, ~p"/applications/ledger/promotions")
    render_patch(view, ~p"/applications/ledger/promotions/#{id}?#{[refuse: true]}")
    assert_patch(view, ~p"/applications/ledger/promotions")
    refute has_element?(view, "#promotion-review")
    refute has_element?(view, "#refuse-form")
    assert has_element?(view, "#flash-error", "EHOS cannot show this promotion")
  end

  test "an application with no candidate says so", c do
    Repo.update_all(from(d in Deployment, where: d.id == ^c.candidate.id),
      set: [state: :superseded]
    )

    {:ok, view, _html} =
      c.conn |> log_in_person(c.developer) |> live(~p"/applications/ledger/promotions")

    assert has_element?(view, "#no-builds")
    # #760: each section says what it lists, whether or not it lists anything.
    assert has_element?(view, "#builds-explained", "each build that runs as a candidate")
    assert has_element?(view, "#promotions-explained", "newest first")
  end

  # #758: what refusing and withdrawing leave says whether the candidate still runs.
  test "a promotion whose candidate stopped says it cannot be asked for again", c do
    promotion = promoted(c, c.conn)

    Repo.update_all(from(d in Deployment, where: d.id == ^c.candidate.id),
      set: [state: :superseded]
    )

    {:ok, view, _html} =
      build_conn()
      |> log_in_person(c.developer)
      |> live(~p"/applications/ledger/promotions/#{promotion.id}")

    assert has_element?(view, "#candidate-gone")
    assert has_element?(view, "#withdraw-explained", "nobody can ask for its promotion again")
    refute has_element?(view, "#withdraw-explained", "You can ask for the promotion again")
  end

  test "the requester withdraws it", c do
    promotion = promoted(c, c.conn)

    view = reviewed(c, promotion, as: c.developer)

    assert has_element?(view, "#withdraw-explained", "nobody decides on it")
    view |> element("#withdraw") |> render_click()
    assert Repo.reload!(promotion).state == :withdrawn
  end

  test "a request production would refuse says why", c do
    Repo.delete_all(from b in Ehos.Resources.Binding, where: b.environment_id == ^c.production.id)

    {:ok, view, _html} =
      c.conn |> log_in_person(c.developer) |> live(~p"/applications/ledger/promotions")

    html =
      view |> element("#promote-#{c.candidate.id}-#{c.production.name}") |> render_click()

    assert html =~ "needs.database"
    refute Repo.exists?(Promotion)
  end

  # D-237: the console names the prefixes, as the API does.
  @tag evidence: "D-237"
  test "a request for an image the installation does not run names the prefixes", c do
    stub(Ehos.Installation.SettingsMock, :allowed_image_prefixes, fn -> ["quay.io/acme/"] end)

    {:ok, view, _html} =
      c.conn |> log_in_person(c.developer) |> live(~p"/applications/ledger/promotions")

    view |> element("#promote-#{c.candidate.id}-#{c.production.name}") |> render_click()

    assert has_element?(
             view,
             "#flash-error",
             "This installation runs only images under quay.io/acme/."
           )

    refute Repo.exists?(Promotion)
  end

  # #649: in step 6's check the approver, who may deploy too, clicked Promote, which withdrew the
  # waiting request and made them its requester, so four eyes hid Approve.
  test "an approver who may deploy is led to the waiting request, not offered Promote", c do
    promotion = promoted(c, c.conn)
    approver = person_fixture()
    bind_role(approver, "ehos.process_owner", {:application, promotion.application_id})

    bind_role(
      approver,
      "ehos.application_administrator",
      {:application, promotion.application_id}
    )

    {:ok, view, _html} =
      build_conn() |> log_in_person(approver) |> live(~p"/applications/ledger/promotions")

    refute has_element?(view, "#promote-#{c.candidate.id}-#{c.production.name}")

    view |> element("#waiting-#{c.candidate.id}-#{c.production.name}") |> render_click()

    assert has_element?(view, "#approve")
    assert Repo.reload!(promotion).state == :requested
  end

  test "someone else's waiting request is replaced only once the notice is accepted", c do
    theirs = promoted(c, c.conn)
    colleague = person_fixture()
    bind_role(colleague, "ehos.application_administrator", {:application, theirs.application_id})

    {:ok, other} =
      Ehos.EnvironmentLifecycle.create_ephemeral(Scope.for_person(colleague), %{
        "name" => "next-#{System.unique_integer([:positive])}",
        "application" => "ledger",
        "template" => c.template
      })

    later = "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)
    {:ok, next} = Deployments.deploy(Scope.for_person(colleague), other, later, File.read!(@v2))
    Repo.update_all(from(d in Deployment, where: d.id == ^next.id), set: [state: :active])

    {:ok, view, _html} =
      build_conn() |> log_in_person(colleague) |> live(~p"/applications/ledger/promotions")

    view |> element("#promote-#{next.id}-#{c.production.name}") |> render_click()

    assert has_element?(view, "#replace-request")
    assert Repo.reload!(theirs).state == :requested

    # Its own link shows the request it would replace, and the notice stays.
    view |> element("#replacing-review-#{theirs.id}") |> render_click()
    assert has_element?(view, "#promotion-review")
    assert has_element?(view, "#replace-request")

    # #730: a review that cannot be read takes the notice with it.
    render_patch(view, ~p"/applications/ledger/promotions/#{Ecto.UUID.generate()}")
    refute has_element?(view, "#replace-request")
    render_patch(view, ~p"/applications/ledger/promotions")
    view |> element("#promote-#{next.id}-#{c.production.name}") |> render_click()

    view |> element("#replace") |> render_click()

    assert Repo.reload!(theirs).state == :withdrawn

    assert %Promotion{candidate_id: candidate_id} =
             Repo.one!(from p in Promotion, where: p.state == :requested)

    assert candidate_id == next.id
    refute has_element?(view, "#replace-request")

    # #758: a withdrawal's reason says what withdrew it, under its own heading.
    {:ok, view, _html} =
      build_conn()
      |> log_in_person(colleague)
      |> live(~p"/applications/ledger/promotions/#{theirs.id}")

    assert has_element?(
             view,
             "#review-reason[data-state=withdrawn]",
             "a newer promotion was requested"
           )

    assert has_element?(view, "#promotion-review", "Reason for the withdrawal")
  end

  # #805: decisions made elsewhere reach an open list and an open promotion's page.
  test "the list shows a promotion someone else asks for while it is open", c do
    {:ok, view, _html} =
      build_conn() |> log_in_person(c.owner) |> live(~p"/applications/ledger/promotions")

    assert has_element?(view, "#no-promotions")

    {:ok, promotion} =
      Promotions.request(
        Scope.for_person(c.developer),
        "ledger",
        c.candidate.id,
        c.production.name
      )

    assert has_element?(view, "#promotion-#{promotion.id}")
    assert has_element?(view, "#waiting-#{c.candidate.id}-#{c.production.name}")
  end

  test "a promotion's page shows its withdrawal by someone else, and closes the refusal's form",
       c do
    promotion = promoted(c, c.conn)
    view = reviewed(c, promotion, refuse: true)
    assert has_element?(view, "#refuse-form")
    # Four eyes holds in this suite, so its notice is not shown (#765).
    refute has_element?(view, "#four-eyes-off")

    {:ok, _withdrawn} = Promotions.withdraw(Scope.for_person(c.developer), promotion.id)

    assert_patch(view, ~p"/applications/ledger/promotions/#{promotion.id}")
    refute has_element?(view, "#refuse-form")
    assert has_element?(view, "#review-reason[data-state=withdrawn]")
  end

  test "the list shows a promotion withdrawn by its candidate's teardown", c do
    promotion = promoted(c, c.conn)
    mock_delete_environment()

    {:ok, view, _html} =
      build_conn() |> log_in_person(c.owner) |> live(~p"/applications/ledger/promotions")

    assert has_element?(view, "#promotion-#{promotion.id}", "requested")

    {:ok, _removed} =
      Ehos.EnvironmentLifecycle.remove(
        Scope.for_person(c.developer),
        c.ephemeral,
        c.ephemeral.name
      )

    assert has_element?(view, "#promotion-#{promotion.id}", "withdrawn")
  end

  test "a promotion's page shows its withdrawal when a newer candidate supersedes its own", c do
    promotion = promoted(c, c.conn)
    view = reviewed(c, promotion)
    assert has_element?(view, "#approve")

    {:ok, later} =
      Deployments.deploy(Scope.for_person(c.developer), c.ephemeral, @later, File.read!(@v2))

    activated(later)

    refute has_element?(view, "#approve")
    assert has_element?(view, "#review-reason[data-state=withdrawn]")
  end

  test "a promotion's page sends away someone who may no longer read it, on a decision", c do
    promotion = promoted(c, c.conn)
    view = reviewed(c, promotion)

    Repo.delete_all(
      from b in Ehos.Authority.RoleBinding,
        where: b.principal_id == ^c.owner.id and b.role == "ehos.process_owner"
    )

    {:ok, _withdrawn} = Promotions.withdraw(Scope.for_person(c.developer), promotion.id)

    assert_redirect(view, ~p"/")
  end

  # #765: asked from a promotion's page, a request refused as already asked is shown on the list,
  # with the notice naming who asked; on the page of the request it would replace, the notice
  # offers no link to the page it is on.
  test "a request refused as already asked from a promotion's page leads to the list's notice",
       c do
    theirs = promoted(c, c.conn)
    colleague = person_fixture()
    bind_role(colleague, "ehos.application_administrator", {:application, theirs.application_id})

    {:ok, view, _html} =
      build_conn()
      |> log_in_person(colleague)
      |> live(~p"/applications/ledger/promotions/#{theirs.id}")

    render_click(view, "request", %{
      "candidate" => c.candidate.id,
      "environment" => c.production.name
    })

    assert_patch(view, ~p"/applications/ledger/promotions")
    assert has_element?(view, "#replace-request")
    assert has_element?(view, "#replacing-review-#{theirs.id}", c.developer.email)

    view |> element("#replacing-review-#{theirs.id}") |> render_click()
    assert has_element?(view, "#promotion-review")
    assert has_element?(view, "#replace-request")
    refute has_element?(view, "#replacing-review-#{theirs.id}")
    assert Repo.reload!(theirs).state == :requested
  end

  test "a waiting request production has moved past is linked beside Promote", c do
    promotion = promoted(c, c.conn)

    Repo.update_all(from(p in Promotion, where: p.id == ^promotion.id),
      set: [in_force_digest: "sha256:" <> String.duplicate("c", 64)]
    )

    {:ok, view, _html} =
      build_conn() |> log_in_person(c.developer) |> live(~p"/applications/ledger/promotions")

    assert has_element?(view, "#waiting-#{c.candidate.id}-#{c.production.name}")
    assert has_element?(view, "#promote-#{c.candidate.id}-#{c.production.name}")
  end

  # #1095, D-223: what waits is on Home, whose page in full says where promotions are when none
  # waits.
  test "a process owner finds what waits on Home, told where promotions are when none waits",
       c do
    {:ok, view, _html} = c.conn |> log_in_person(c.owner) |> live(~p"/promotions")
    assert has_element?(view, "#nav-home[aria-current=page]")
    refute has_element?(view, "#nav-approvals")
    assert has_element?(view, "#object-path a[href='/']", "Home")
    assert has_element?(view, "#object-header h1", "For you")
    assert has_element?(view, "#nothing-waiting")
    # They may not open the applications, so nothing links there.
    assert has_element?(view, "#where-promotions-are", "shows here")
    refute has_element?(view, "#to-applications")

    {:ok, view, _html} = build_conn() |> log_in_person(c.administrator) |> live(~p"/promotions")
    assert has_element?(view, "#where-promotions-are", ~r/select\s+Promotions:/)
    assert has_element?(view, "#to-applications[href='/applications']")
  end

  @tag evidence: "D-223"
  test "a promotion that waits for the owner is on Home's For you, linked to its review", c do
    promotion = promoted(c, c.conn)

    document =
      build_conn()
      |> log_in_person(c.owner)
      |> get(~p"/")
      |> html_response(200)
      |> LazyHTML.from_document()

    row = LazyHTML.query(document, "#for-you-promotion-#{promotion.id}")
    assert LazyHTML.text(row) =~ "Promote ledger to #{c.production.name}"
    assert LazyHTML.text(row) =~ "Tried in #{c.ephemeral.name}."

    assert row
           |> LazyHTML.query("a[href='/applications/ledger/promotions/#{promotion.id}']")
           |> Enum.count() == 1

    # Nothing else waits, so the foot leads to the page in full by what else it holds.
    [all] = document |> LazyHTML.query(~s(#for-you-all[href="/promotions"])) |> Enum.to_list()
    assert all |> LazyHTML.text() |> String.trim() == "All decisions, the agreements you gave too"
  end

  test "the owner, who may not deploy, is offered no promotion of a candidate", c do
    {:ok, view, _html} =
      c.conn |> log_in_person(c.owner) |> live(~p"/applications/ledger/promotions")

    assert has_element?(view, "#candidate-#{c.candidate.id}")
    refute has_element?(view, "#promote-#{c.candidate.id}-#{c.production.name}")
  end

  test "someone with nothing in the application is sent away, and sees no promotions link", c do
    stranger = person_fixture()

    assert {:error, {:redirect, _}} =
             c.conn |> log_in_person(stranger) |> live(~p"/applications/ledger/promotions")

    assert {:error, {:redirect, _}} =
             build_conn() |> log_in_person(stranger) |> live(~p"/promotions")
  end

  test "the application's page links to its promotions", c do
    {:ok, view, _html} = c.conn |> log_in_person(c.developer) |> live(~p"/applications/ledger")
    assert has_element?(view, "#object-tab-promotions[href='/applications/ledger/promotions']")
  end

  # D-143: the approver reads what the candidate's containers ask for; whether production has room
  # is among the refusals.
  @tag evidence: "D-143"
  test "a promotion's review says the CPU and memory its candidate asks for, and nothing for one that names none",
       c do
    {:ok, plain} =
      Promotions.request(
        Scope.for_person(c.developer),
        "ledger",
        c.candidate.id,
        c.production.name
      )

    refute has_element?(reviewed(c, plain), "#promotion-compute")

    computing =
      File.read!(@v2)
      |> Jason.decode!()
      |> Map.merge(%{"schema" => "ehos.manifest/v8", "ehos_yaml" => "ehos.yaml/v7"})
      |> put_in(["needs", "compute"], %{"cpu" => "250m", "memory" => "512Mi"})
      |> Jason.encode!()

    {:ok, candidate} =
      Deployments.deploy(Scope.for_person(c.developer), c.ephemeral, @later, computing)

    Repo.update_all(from(d in Deployment, where: d.id == ^candidate.id), set: [state: :active])

    {:ok, promotion} =
      Promotions.request(Scope.for_person(c.developer), "ledger", candidate.id, c.production.name)

    assert reviewed(c, promotion) |> element("#promotion-compute") |> render() =~
             "ask for 250m of CPU and 512Mi of memory, which is also the most each may use"
  end

  # D-146 (#1012): the review links to GitHub's comparison of production's deployment with the
  # candidate, from the commits GitHub's token named for each, within production's side.
  describe "a review's comparison with production" do
    @describetag evidence: "D-146"

    @production_commit String.duplicate("1", 40)
    @candidate_commit String.duplicate("2", 40)

    defp run(commit),
      do: %{
        "kind" => "github_run",
        "repository" => "acme/office",
        "ref" => "refs/heads/main",
        "commit" => commit,
        "run_id" => 7,
        "run_attempt" => 1
      }

    defp sourced(id, source),
      do: Repo.update_all(from(d in Deployment, where: d.id == ^id), set: [source: source])

    setup c do
      promotion = promoted(c, build_conn())
      {:ok, approved} = Promotions.approve(Scope.for_person(c.owner), promotion.id)

      Repo.update_all(from(d in Deployment, where: d.id == ^approved.deployment.id),
        set: [state: :active]
      )

      sourced(approved.deployment.id, run(@production_commit))

      {:ok, next} =
        Deployments.deploy(Scope.for_person(c.developer), c.ephemeral, @later, File.read!(@v2))

      Repo.update_all(from(d in Deployment, where: d.id == ^next.id), set: [state: :active])
      sourced(next.id, run(@candidate_commit))

      {:ok, promotion} =
        Promotions.request(Scope.for_person(c.developer), "ledger", next.id, c.production.name)

      %{promotion: promotion, next: next}
    end

    test "links to GitHub's comparison of the two commits", c do
      view = reviewed(c, c.promotion)

      assert has_element?(
               view,
               "#review-compare[href='https://github.com/acme/office/compare/" <>
                 "#{@production_commit}...#{@candidate_commit}']"
             )

      refute has_element?(view, "#review-compare-missing")
    end

    test "says which side names no commit GitHub's token gave", c do
      sourced(c.next.id, %{"kind" => "stated", "commit" => @candidate_commit})
      view = reviewed(c, c.promotion)

      refute has_element?(view, "#review-compare")

      assert has_element?(
               view,
               "#review-compare-missing[data-missing=candidate]",
               "The candidate names no commit"
             )
    end

    test "says when EHOS does not know what production ran", c do
      Repo.update_all(from(p in Promotion, where: p.id == ^c.promotion.id),
        set: [in_force_deployment_id: nil]
      )

      Repo.update_all(
        from(d in Deployment,
          where: d.environment_id == ^c.production.id and d.state == :active
        ),
        set: [state: :failed]
      )

      assert has_element?(
               reviewed(c, c.promotion),
               "#review-compare-missing[data-missing=in_force_unknown]",
               "EHOS does not know which deployment production ran"
             )
    end

    test "is shown to no one who does not act in production", c do
      tester = person_fixture()

      bind_role(
        tester,
        "ehos.application_administrator",
        {:application, c.candidate.application_id, c.ephemeral.id}
      )

      view = reviewed(c, c.promotion, as: tester)
      refute has_element?(view, "#review-compare")
      refute has_element?(view, "#review-compare-missing")
    end
  end

  defp mock_delete_environment,
    do: stub(Environments.ClusterMock, :delete_environment, fn _name -> :ok end)
end
