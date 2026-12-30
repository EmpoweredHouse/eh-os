defmodule EhosWeb.PromotionControllerTest do
  # D-105 (#515): a candidate's promotion to production through EHOS's API, by the functions the
  # console calls: listed, requested, approved, refused and withdrawn, each refusal with its code.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.Templates
  alias Ehos.Repo

  @moduletag evidence: "D-105"
  @moduletag :capture_log

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @forbidden "the promotion needs a capability the caller does not hold there: requesting or " <>
               "withdrawing needs ehos.application.deploy in that production environment, and " <>
               "approving or refusing needs ehos.release.approve there. Approving needs " <>
               "ehos.application.register there too, for any of these: the promotion changes the " <>
               "authority, it opens to an assistant a capability that production hides, it starts " <>
               "to let out a personal value to recipients, or it lets out as it is an identifier " <>
               "that was a pseudonym for recipients."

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
      admin: admin,
      developer: developer,
      owner: owner,
      production: production,
      ephemeral: ephemeral,
      candidate: candidate
    }
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  defp request(conn, c, person \\ nil) do
    conn
    |> as(person || c.developer)
    |> post(~p"/api/v1/applications/ledger/promotions", %{
      candidate: c.candidate.id,
      environment: c.production.name
    })
  end

  test "a candidate is listed with its environment, and promoted, approved and listed", c do
    listed = build_conn() |> as(c.owner) |> get(~p"/api/v1/applications/ledger/promotions")
    body = json_response(listed, 200)
    assert [%{"id" => id, "environment" => environment}] = body["candidates"]
    assert id == c.candidate.id and environment == c.ephemeral.name
    assert c.production.name in body["production"]

    # #802: the step of the way, which the owner, who approves there, is told whole.
    assert body["way"][c.production.name] == %{
             "at" => "candidate",
             "in_production" => false,
             "known" => true
           }

    assert body["four_eyes"] == true

    assert %{"promotion" => %{"id" => promotion, "state" => "requested"}} =
             json_response(request(build_conn(), c), 201)

    approved =
      build_conn() |> as(c.owner) |> post(~p"/api/v1/promotions/#{promotion}/approve", %{})

    assert %{
             "promotion" => %{"state" => "approved", "self_approved" => false},
             "deployment" => %{"state" => "activating"}
           } = json_response(approved, 200)

    listed = build_conn() |> as(c.developer) |> get(~p"/api/v1/applications/ledger/promotions")

    assert [%{"state" => "approved", "requested_by" => by, "decided_by" => decided}] =
             json_response(listed, 200)["promotions"]

    assert by == c.developer.email and decided == c.owner.email
  end

  test "the requester's own approval is refused with four eyes", c do
    %{"promotion" => %{"id" => id}} = json_response(request(build_conn(), c), 201)
    bind_role(c.developer, "ehos.process_owner")

    refused =
      build_conn() |> as(c.developer) |> post(~p"/api/v1/promotions/#{id}/approve", %{})

    assert json_response(refused, 409) == %{
             "error" => "self_approval",
             "message" =>
               "With four eyes, neither the candidate's deployer nor the requester may approve it."
           }
  end

  test "a refusal keeps its reason, and a decided promotion is not decided again", c do
    %{"promotion" => %{"id" => id}} = json_response(request(build_conn(), c), 201)

    refused =
      build_conn()
      |> as(c.owner)
      |> post(~p"/api/v1/promotions/#{id}/refuse", %{reason: "not before the audit"})

    assert %{"promotion" => %{"state" => "refused", "reason" => "not before the audit"}} =
             json_response(refused, 200)

    again =
      build_conn() |> as(c.developer) |> post(~p"/api/v1/promotions/#{id}/withdraw", %{})

    assert json_response(again, 409) == %{
             "error" => "not_requested",
             "message" => "The promotion was already decided."
           }
  end

  test "a request is refused to someone who may not deploy there, and when it cannot be", c do
    assert json_response(request(build_conn(), c, c.owner), 403) == %{
             "error" => "forbidden",
             "message" => @forbidden
           }

    Repo.delete_all(from b in Ehos.Resources.Binding, where: b.environment_id == ^c.production.id)

    assert %{"error" => "would_be_refused", "refusals" => [refusal]} =
             json_response(request(build_conn(), c), 409)

    assert refusal =~ "needs.database"
  end

  # #649: someone else's waiting request is withdrawn only when the caller says so.
  test "someone else's waiting request is replaced only when replace names it", c do
    %{"promotion" => %{"id" => theirs}} = json_response(request(build_conn(), c), 201)

    colleague = person_fixture()

    bind_role(
      colleague,
      "ehos.application_administrator",
      {:application, c.ephemeral.application_id}
    )

    assert %{"error" => "already_requested", "waiting" => ^theirs} =
             json_response(request(build_conn(), c, colleague), 409)

    replacing = fn replace ->
      build_conn()
      |> as(colleague)
      |> post(~p"/api/v1/applications/ledger/promotions", %{
        candidate: c.candidate.id,
        environment: c.production.name,
        replace: replace
      })
    end

    for wrong <- [true, "yes", 7] do
      assert %{"error" => "invalid", "fields" => %{"replace" => _}} =
               json_response(replacing.(wrong), 422)
    end

    assert %{"promotion" => %{"id" => mine, "state" => "requested"}} =
             json_response(replacing.(theirs), 201)

    assert mine != theirs
    assert Repo.get!(Ehos.Deployments.Promotion, theirs).state == :withdrawn
  end

  test "a request needs its candidate and its environment", c do
    missing =
      build_conn()
      |> as(c.developer)
      |> post(~p"/api/v1/applications/ledger/promotions", %{candidate: c.candidate.id})

    assert %{"error" => "invalid", "fields" => %{"environment" => _}} =
             json_response(missing, 422)
  end

  test "a reason too long is invalid, and the requester withdraws it", c do
    %{"promotion" => %{"id" => id}} = json_response(request(build_conn(), c), 201)

    long =
      build_conn()
      |> as(c.owner)
      |> post(~p"/api/v1/promotions/#{id}/refuse", %{reason: String.duplicate("a", 1025)})

    assert %{"error" => "invalid", "fields" => %{"reason" => _}} = json_response(long, 422)

    without = build_conn() |> as(c.owner) |> post(~p"/api/v1/promotions/#{id}/refuse", %{})

    assert json_response(without, 422) == %{
             "error" => "invalid",
             "fields" => %{"reason" => ["is text of 1 to 1024 characters"]},
             "message" => "A refusal's reason is text of 1 to 1024 characters."
           }

    withdrawn =
      build_conn() |> as(c.developer) |> post(~p"/api/v1/promotions/#{id}/withdraw", %{})

    assert %{"promotion" => %{"state" => "withdrawn"}} = json_response(withdrawn, 200)
  end

  test "an approval production refuses says why, and the promotion waits", c do
    %{"promotion" => %{"id" => id}} = json_response(request(build_conn(), c), 201)

    Repo.delete_all(from b in Ehos.Resources.Binding, where: b.environment_id == ^c.production.id)

    refused = build_conn() |> as(c.owner) |> post(~p"/api/v1/promotions/#{id}/approve", %{})
    assert %{"error" => "unbound", "message" => message} = json_response(refused, 409)
    assert message =~ "cannot bind"
  end

  test "a list is refused to someone with nothing in the application", c do
    stranger = person_fixture()
    refused = build_conn() |> as(stranger) |> get(~p"/api/v1/applications/ledger/promotions")

    assert json_response(refused, 403) == %{
             "error" => "forbidden",
             "message" => @forbidden
           }

    not_found = build_conn() |> as(c.owner) |> get(~p"/api/v1/applications/none/promotions")

    assert json_response(not_found, 404) == %{
             "error" => "not_found",
             "message" => "No such application, environment, candidate or promotion."
           }
  end

  test "what waits for an approver, and its review, are read as the console reads them", c do
    %{"promotion" => %{"id" => id}} = json_response(request(build_conn(), c), 201)

    waiting = build_conn() |> as(c.owner) |> get(~p"/api/v1/promotions")

    assert %{"promotions" => [%{"id" => ^id, "application" => "ledger"}]} =
             json_response(waiting, 200)

    mine = build_conn() |> as(c.developer) |> get(~p"/api/v1/promotions")
    assert json_response(mine, 200) == %{"promotions" => []}

    review = build_conn() |> as(c.owner) |> get(~p"/api/v1/promotions/#{id}")

    assert %{
             "there" => true,
             "approvable" => true,
             "authority" => "unchanged",
             "refusals" => [],
             "kind" => "application",
             "service_callers" => nil
           } = json_response(review, 200)

    stranger = build_conn() |> as(person_fixture()) |> get(~p"/api/v1/promotions/#{id}")

    assert json_response(stranger, 403) == %{
             "error" => "forbidden",
             "message" => @forbidden
           }
  end

  # D-214 (#2152): a candidate that opens a capability production hides lists it in the review,
  # with who opened it and its guidance, as the console shows it.
  @tag evidence: "D-214"
  test "a review lists what the candidate changes for an AI assistant", c do
    document =
      Ehos.AssistantFixtures.document_with([
        {{"ledger.record_entry", "command"},
         %{"guidance" => "Ask for the amount.", "opened_by" => "domain"}}
      ])

    {:ok, candidate} =
      Deployments.deploy(Scope.for_person(c.developer), c.ephemeral, @image, File.read!(@v2),
        assistant: Jason.encode!(document)
      )

    Repo.update_all(from(d in Deployment, where: d.id == ^candidate.id), set: [state: :active])

    %{"promotion" => %{"id" => id}} =
      json_response(request(build_conn(), %{c | candidate: candidate}), 201)

    review = build_conn() |> as(c.owner) |> get(~p"/api/v1/promotions/#{id}")

    assert %{"assistants" => assistants, "diff" => %{"capabilities_opened" => opened}} =
             json_response(review, 200)

    assert assistants == [
             %{
               "capability" => "ledger.record_entry",
               "kind" => "command",
               "label" => "Do record_entry",
               "from" => %{
                 "exposure" => "hidden",
                 "confirm" => nil,
                 "guidance" => nil,
                 "opened_by" => nil
               },
               "to" => %{
                 "exposure" => "listed",
                 "confirm" => true,
                 "guidance" => "Ask for the amount.",
                 "opened_by" => "domain"
               }
             }
           ]

    assert opened == ["ledger.record_entry"]
  end

  # D-EI: a candidate's export document against production's, in the words of the review's JSON.
  @tag evidence: "D-EI"
  test "a review gives what the candidate starts to let out to recipients, and that it widens",
       c do
    email =
      Ehos.EiExportFixtures.field(
        "email",
        Ehos.EiExportFixtures.leaf("string", "string", %{"x-ehos-contract-text" => true}),
        "plain",
        %{"personal_allowed" => true}
      )

    document =
      Ehos.EiExportFixtures.export_document(%{
        "views" => [Ehos.EiExportFixtures.view("entries", [email], ["email"])],
        "untyped_ids" => [
          %{"view" => "entries", "field" => "email", "path" => [], "exit" => "plain"}
        ]
      })

    {:ok, candidate} =
      Deployments.deploy(Scope.for_person(c.developer), c.ephemeral, @image, File.read!(@v2),
        ei_export: Ehos.EiExportFixtures.export_bytes(document)
      )

    Repo.update_all(from(d in Deployment, where: d.id == ^candidate.id), set: [state: :active])

    %{"promotion" => %{"id" => id}} =
      json_response(request(build_conn(), %{c | candidate: candidate}), 201)

    review = build_conn() |> as(c.owner) |> get(~p"/api/v1/promotions/#{id}")

    assert %{
             "ei_export" => ei_export,
             "register" => %{"needed" => true, "held" => false},
             "approvable" => false
           } = json_response(review, 200)

    # The owner may approve, but not let out the personal value: the refusal says what is needed.
    refused = build_conn() |> as(c.owner) |> post(~p"/api/v1/promotions/#{id}/approve", %{})
    assert json_response(refused, 403) == %{"error" => "forbidden", "message" => @forbidden}

    # No deployment was in force in production, so `from` is null.
    assert ei_export == %{
             "from" => nil,
             "to" => %{"state" => "exported", "reasons" => []},
             "description" => %{"from" => false, "to" => true},
             "changed" => false,
             "widens" => true,
             "views" => [
               %{
                 "view" => "entries",
                 "label" => "Entries",
                 "contract" => "ledger.entries",
                 "read_model" => "entries",
                 "document" => %{"from" => false, "to" => false},
                 "change" => "starts",
                 "fields" => [
                   %{
                     "field" => "email",
                     "path" => [],
                     "label" => "Email",
                     "change" => "starts",
                     "from" => nil,
                     "to" => "plain",
                     "pseudonym" => %{"from" => nil, "to" => nil},
                     "elsewhere" => false,
                     "personal" => true,
                     "free_text" => true,
                     "untyped_id" => true,
                     "widens" => true
                   }
                 ]
               }
             ]
           }
  end

  # D-146 (#1012): production's side says what it would take to compare the candidate with it.
  @tag evidence: "D-146"
  test "a review gives the comparison with production, or what is missing for it", c do
    %{"promotion" => %{"id" => id}} = json_response(request(build_conn(), c), 201)
    review = build_conn() |> as(c.owner) |> get(~p"/api/v1/promotions/#{id}")

    # A version is in force in production with no deployment running it, and the candidate was
    # deployed by a person who stated nothing.
    assert %{"compare" => %{"url" => nil, "missing" => ["in_force_unknown", "candidate"]}} =
             json_response(review, 200)
  end

  # #2390: a deployment takes no v1 manifest, so the review of a waiting promotion of one says why
  # production would refuse it.
  test "a review of a waiting promotion whose manifest is a v1 gives production's refusal", c do
    %{"promotion" => %{"id" => id}} = json_response(request(build_conn(), c), 201)

    {:ok, v1, :created} =
      Applications.submit_manifest(
        c.admin,
        File.read!("test/support/fixtures/manifests/ledger.json")
      )

    Repo.update_all(from(p in Ehos.Deployments.Promotion, where: p.id == ^id),
      set: [manifest_version_id: v1.id]
    )

    review = build_conn() |> as(c.owner) |> get(~p"/api/v1/promotions/#{id}")

    assert %{"approvable" => false, "refusals" => [refusal]} = json_response(review, 200)
    assert refusal =~ "a deployment needs an ehos.manifest/v2 or later"
  end

  test "an unknown promotion is not found", c do
    unknown =
      build_conn()
      |> as(c.owner)
      |> post(~p"/api/v1/promotions/#{Ecto.UUID.generate()}/approve", %{})

    assert json_response(unknown, 404) == %{
             "error" => "not_found",
             "message" => "No such application, environment, candidate or promotion."
           }
  end
end
