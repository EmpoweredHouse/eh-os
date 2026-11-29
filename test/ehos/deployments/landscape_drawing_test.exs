defmodule Ehos.Deployments.LandscapeDrawingTest do
  # D-123's Confirmation, for reading an environment's landscape (#791): joined from each visible
  # application's latest active deployment there, for what the reader may see, with what the
  # picture leaves out said beside it, and nothing kept. What a deployment keeps is
  # Ehos.Landscape.KeepingTest's.
  # #768: it makes many applications, ledger and billing among them, which other async tests
  # make too, and making one name at once deadlocks now and then; run alone, it adds to nobody's.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GraphDocumentFixtures
  import Ehos.ResourcesFixtures
  import Ehos.ClusterMocks
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.{Environment, SettingsImpl, SettingsMock, Templates}
  alias Ehos.Landscape
  alias Ehos.Landscape.Document

  @moduletag evidence: "D-123"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  # D-143: dozens of applications in one environment, more than the chart's ephemeral quota has
  # room for, which this module does not test.
  setup do
    room = %{
      "requests.cpu" => "64",
      "requests.memory" => "256Gi",
      "limits.memory" => "512Gi",
      "pods" => "256"
    }

    mock_ephemeral(quota: room, ceiling: room)
    :ok
  end

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    mock_apply_application_ok()
    mock_apply_deployment_ok()

    %{admin: admin, target: target}
  end

  defp manifest(name), do: @v2 |> File.read!() |> Jason.decode!() |> rename_manifest_v2(name)

  # D-41: `name`'s manifest at v10, publishing `publishes` (each `{name, fields}`) and subscribing
  # to `subscribes`.
  defp manifest(name, publishes, subscribes) do
    manifest(name)
    |> Map.put("schema", "ehos.manifest/v10")
    |> put_in(
      ["offers", "publishes"],
      for {event, fields} <- publishes do
        %{
          "name" => event,
          "fields" => for(field <- fields, do: %{"name" => field, "type" => "string"}),
          "idempotent_on" => Enum.take(fields, 1)
        }
      end
    )
    |> put_in(
      ["needs", "subscribes"],
      for(
        event <- subscribes,
        do: %{"name" => event, "consumers" => ["#{name}.books:inbox:read"]}
      )
    )
  end

  defp deploy(c, name, documents, environment \\ nil),
    do: deploy_manifest(c, manifest(name), documents, environment)

  defp deploy_manifest(c, manifest, documents, environment \\ nil) do
    {:ok, deployment} =
      Deployments.deploy(
        c.admin,
        environment || c.target,
        @image,
        Jason.encode!(manifest),
        documents: documents
      )

    deployment
  end

  defp moved(deployment, state) do
    Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id), set: [state: state])
    Repo.reload!(deployment)
  end

  defp active(c, name, documents, environment \\ nil),
    do: c |> deploy(name, documents, environment) |> moved(:active)

  defp boxes(%{landscape: %{"nodes" => %{"domain" => domains}}}),
    do: domains |> Enum.map(& &1["application"]) |> Enum.sort()

  defp publication(%{landscape: %{"nodes" => %{"publication" => publications}}}, name),
    do: Enum.find(publications, &(&1["name"] == name))

  describe "an environment's landscape" do
    test "joins the applications' domains where one publishes what another subscribes to", c do
      active(c, "ledger", [ledger_graph()])
      active(c, "billing", [graph_fixture("billing")])

      landscape = Deployments.landscape_of_environment(c.admin, c.target)

      assert boxes(landscape) == ["billing", "ledger"]
      # billing publishes it, ledger subscribes: one card, drawn as published in the set.
      assert %{"outside" => false} =
               publication(landscape, "billing.invoice.issued.v1")

      # Nobody here publishes what ledger subscribes to from payroll.
      assert %{"outside" => true} = publication(landscape, "payroll.run.closed.v1")

      assert %{no_active_deployment: [], no_documents: [], unread_versions: []} = landscape
      refute Map.has_key?(landscape, :quiet_domains)
    end

    # D-134 (#884): a deployment's contracts' documents are kept, and the landscape joins the
    # domains' alone.
    test "joins only the domains' documents of a deployment that carried its contracts' too", c do
      active(c, "billing", [graph_fixture("billing")])
      only_domain = Deployments.landscape_of_environment(c.admin, c.target)

      active(c, "billing", [graph_fixture("billing"), part_fixture("billing.subscriptions")])
      with_parts = Deployments.landscape_of_environment(c.admin, c.target)

      assert with_parts.landscape == only_domain.landscape
      assert with_parts.drawn == ["billing"]
    end

    test "says beside the picture what it leaves out, and why", c do
      active(c, "ledger", [ledger_graph(), ledger_graph_of_version(2)])
      active(c, "lending", [graph_fixture("lending")])
      active(c, "nodocs", [])
      deploy(c, "failing", []) |> moved(:failed)

      landscape = Deployments.landscape_of_environment(c.admin, c.target)

      assert landscape.no_active_deployment == ["failing"]
      assert landscape.no_documents == ["nodocs"]
      assert landscape.unread_versions == [%{application: "ledger", versions: [2]}]
      refute "failing" in boxes(landscape)
    end

    # #1078: an application whose active deployment carried no document the landscape reads is a
    # box of its own, drawn as one nothing describes, not a name under the picture alone.
    test "draws an application its active deployment did not describe as a box of its own", c do
      active(c, "lending", [graph_fixture("lending")])
      active(c, "nodocs", [])
      active(c, "unread", [ledger_graph_of_version(2)])

      landscape = Deployments.landscape_of_environment(c.admin, c.target)

      assert Enum.map(landscape.landscape["nodes"]["application"], & &1["application"]) ==
               ["nodocs", "unread"]

      assert landscape.drawn == ["lending", "nodocs", "unread"]
      assert Map.keys(landscape.deployments) == ["lending", "nodocs", "unread"]
      # The API's answer still names them beside the picture, as ehosctl reads it.
      assert landscape.no_documents == ["nodocs"]
      assert landscape.unread_versions == [%{application: "unread", versions: [2]}]
    end

    test "draws a domain that publishes and subscribes to nothing as a box of its own", c do
      active(c, "lending", [graph_fixture("lending")])

      landscape = Deployments.landscape_of_environment(c.admin, c.target)

      assert landscape.drawn == ["lending"]
      assert boxes(landscape) == ["lending"]
      assert landscape.landscape["nodes"]["contract"] == []
    end

    test "keeps nothing it joined, and records nothing", c do
      active(c, "ledger", [ledger_graph()])
      tables = fn -> Repo.aggregate(Event, :count) end
      before = tables.()

      assert Deployments.landscape_of_environment(c.admin, c.target) ==
               Deployments.landscape_of_environment(c.admin, c.target)

      assert tables.() == before
    end
  end

  describe "the deployment drawn" do
    test "is the latest active one, not one rolled out after it or one that failed", c do
      first = active(c, "ledger", [ledger_graph()])
      relabelled = ledger_graph(&Map.put(&1, "label", "Ledger, relabelled"))

      for state <- [:pending, :activating, :failed] do
        c |> deploy("ledger", [relabelled]) |> moved(state)
        landscape = Deployments.landscape_of_environment(c.admin, c.target)

        assert [%{"name" => "ledger"}] = landscape.landscape["nodes"]["domain"]
        refute Jason.encode!(landscape) =~ "relabelled"
        assert Repo.reload!(first).state == :active
      end
    end

    # A rotation of secrets is a deployment that names the documents of the one it replaces.
    test "once a rotation is active, is the rotation, with the documents it carried", c do
      first = active(c, "ledger", [ledger_graph()])
      rotation = deploy(c, "ledger", [])
      :ok = Landscape.carry(first, rotation)
      moved(first, :superseded)
      moved(rotation, :active)

      assert boxes(Deployments.landscape_of_environment(c.admin, c.target)) == ["ledger"]
    end
  end

  describe "who sees what" do
    test "a reader bound on one application sees its box, and of another only a name it hears",
         c do
      ledger = active(c, "ledger", [ledger_graph()])
      active(c, "billing", [graph_fixture("billing")])
      deploy(c, "failing", []) |> moved(:failed)
      active(c, "nodocs", [])

      reader = person_fixture()
      bind_role(reader, "ehos.application_administrator", {:application, ledger.application_id})
      landscape = Deployments.landscape_of_environment(Scope.for_person(reader), c.target)

      assert boxes(landscape) == ["ledger"]
      # billing's publication is drawn as ledger declares it, from outside the set.
      assert %{"outside" => true} = publication(landscape, "billing.invoice.issued.v1")

      assert %{no_active_deployment: [], no_documents: [], unread_versions: []} = landscape

      said =
        landscape
        |> Jason.encode!()
        |> String.replace("billing.invoice.issued.v1", "")

      refute said =~ "billing"
      refute said =~ "failing"
      refute said =~ "nodocs"
    end

    # D-137: the applications running there that the reader may not see are counted, and named
    # nowhere; one with no active deployment there is not counted.
    test "a reader is told how many applications running there they may not see, and not which",
         c do
      ledger = active(c, "ledger", [ledger_graph()])
      active(c, "lending", [graph_fixture("lending")])
      active(c, "nodocs", [])
      deploy(c, "failing", []) |> moved(:failed)

      assert Deployments.landscape_of_environment(c.admin, c.target).hidden_applications == 0

      reader = person_fixture()
      bind_role(reader, "ehos.application_administrator", {:application, ledger.application_id})
      landscape = Deployments.landscape_of_environment(Scope.for_person(reader), c.target)

      assert boxes(landscape) == ["ledger"]
      assert landscape.hidden_applications == 2

      said = Jason.encode!(landscape)
      refute said =~ "lending"
      refute said =~ "nodocs"
      refute said =~ "failing"
    end

    test "an application with several active deployments there is counted once", c do
      active(c, "ledger", [ledger_graph()])
      active(c, "ledger", [ledger_graph()])

      landscape =
        Deployments.landscape_of_environment(Scope.for_person(person_fixture()), c.target)

      assert landscape.hidden_applications == 1
    end

    test "a reader who may see no application there sees an empty picture", c do
      active(c, "ledger", [ledger_graph()])

      landscape =
        Deployments.landscape_of_environment(Scope.for_person(person_fixture()), c.target)

      assert boxes(landscape) == []
      assert landscape.no_active_deployment == []
      assert landscape.hidden_applications == 1
    end

    # D-98, #647: an ephemeral environment holds nothing of an application but its own, even for a
    # reader whose binding covers the whole of another.
    test "another application's ephemeral environment shows nothing of this one", c do
      ledger = active(c, "ledger", [ledger_graph()])
      billing = active(c, "billing", [graph_fixture("billing")])

      # billing's deployment there was made before the environment became ledger's own, as an
      # ephemeral one made from a template is.
      {:ok, template} =
        Templates.create(c.admin, %{
          "name" => "sandbox-#{System.unique_integer([:positive])}"
        })

      Repo.update_all(from(e in Environment, where: e.id == ^c.target.id),
        set: [
          application_id: ledger.application_id,
          template_id: template.id,
          expires_at: DateTime.add(DateTime.utc_now(), 3600)
        ]
      )

      environment = Repo.reload!(c.target)
      everything = Deployments.landscape_of_environment(c.admin, environment)
      assert boxes(everything) == ["ledger"]
      # D-137: billing's deployment there is not of the environment, so it is not counted either.
      assert everything.hidden_applications == 0

      reader = person_fixture()

      bind_role(
        reader,
        "ehos.application_administrator",
        {:application, billing.application_id}
      )

      landscape = Deployments.landscape_of_environment(Scope.for_person(reader), environment)
      assert boxes(landscape) == []
      assert landscape.no_active_deployment == []
      # ledger's own, which billing's reader may not see. Only a direct call gets here:
      # landscape_environment/2 refuses this reader the environment, so through the console and
      # the API the count in an ephemeral environment is always nought.
      assert landscape.hidden_applications == 1
    end
  end

  # D-41, D-137 as D-41 amends it: ledger publishes entry_recorded.v1, in force, and declares
  # entry_voided.v1 in its documents alone; billing, with no documents, is granted entry_recorded;
  # audit's documents subscribe to both, granted neither; vault is granted entry_recorded, and only
  # an administrator may see it.
  describe "the events in force (D-41)" do
    @describetag evidence: "D-41"

    setup c do
      ledger =
        c
        |> deploy_manifest(
          manifest("ledger", [{"ledger.entry_recorded.v1", ["entry_id", "amount"]}], []),
          [domain_graph("ledger", ["ledger.entry_recorded.v1", "ledger.entry_voided.v1"], [])]
        )
        |> moved(:active)

      billing =
        c
        |> deploy_manifest(manifest("billing", [], ["ledger.entry_recorded.v1"]), [])
        |> moved(:active)

      audit =
        active(c, "audit", [
          domain_graph("audit", [], ["ledger.entry_recorded.v1", "ledger.entry_voided.v1"])
        ])

      c
      |> deploy_manifest(manifest("vault", [], ["ledger.entry_recorded.v1"]), [])
      |> moved(:active)

      reader = person_fixture()

      for deployment <- [ledger, billing, audit],
          do:
            bind_role(
              reader,
              "ehos.application_administrator",
              {:application, deployment.application_id}
            )

      %{reader: Scope.for_person(reader), billing: billing}
    end

    test "a reader who may see the publisher sees what is in force, its readers, and a count",
         c do
      landscape = Deployments.landscape_of_environment(c.reader, c.target)

      assert landscape.events == [
               %{
                 application: "ledger",
                 publications: [
                   %{
                     name: "ledger.entry_recorded.v1",
                     state: :in_force,
                     fields: ["amount: string", "entry_id: string"],
                     idempotent_on: ["entry_id"],
                     readers: [
                       %{application: "audit", state: :declared},
                       %{application: "billing", state: :granted}
                     ],
                     hidden_readers: 1
                   },
                   %{
                     name: "ledger.entry_voided.v1",
                     state: :declared,
                     fields: nil,
                     idempotent_on: nil,
                     readers: [%{application: "audit", state: :declared}],
                     hidden_readers: 0
                   }
                 ]
               }
             ]

      refute Jason.encode!(landscape) =~ "vault"
    end

    test "an administrator sees every granted reader by name, and none hidden", c do
      assert Deployments.landscape_of_environment(c.admin, c.target).events == [
               %{
                 application: "ledger",
                 publications: [
                   %{
                     name: "ledger.entry_recorded.v1",
                     state: :in_force,
                     fields: ["amount: string", "entry_id: string"],
                     idempotent_on: ["entry_id"],
                     readers: [
                       %{application: "audit", state: :declared},
                       %{application: "billing", state: :granted},
                       %{application: "vault", state: :granted}
                     ],
                     hidden_readers: 0
                   },
                   %{
                     name: "ledger.entry_voided.v1",
                     state: :declared,
                     fields: nil,
                     idempotent_on: nil,
                     readers: [%{application: "audit", state: :declared}],
                     hidden_readers: 0
                   }
                 ]
               }
             ]
    end

    test "a reader who may not see the publisher sees nothing of its events", c do
      reader = person_fixture()

      bind_role(
        reader,
        "ehos.application_administrator",
        {:application, c.billing.application_id}
      )

      landscape = Deployments.landscape_of_environment(Scope.for_person(reader), c.target)

      assert landscape.events == []
    end
  end

  # D-123 leaves a kept join for when reads grow slow: this measures one over many applications.
  @tag timeout: 120_000
  test "a read over many applications is measured", c do
    {:ok, kept} = Document.read("ledger", ledger_graph())

    for n <- 1..60 do
      deployment = active(c, "app#{n}", [])
      :ok = Landscape.keep(deployment, %{documents: [kept], skipped: []})
    end

    {microseconds, landscape} =
      :timer.tc(fn -> Deployments.landscape_of_environment(c.admin, c.target) end)

    assert length(boxes(landscape)) == 60

    # 7 ms on a laptop (#791); the bound leaves a busy CI runner room, as the documents' timing does.
    assert microseconds < 1_000_000, "took #{microseconds} µs, over 1,000 ms"
  end

  # The installation's ephemeral settings, with `over` in place of what it names.
  defp mock_ephemeral(over),
    do:
      Hammox.stub(SettingsMock, :ephemeral, fn ->
        Map.merge(SettingsImpl.ephemeral(), Map.new(over))
      end)
end
