defmodule Ehos.DeploymentDecisionsTest do
  # D-52, D-53, D-54, D-55: deploying an image by digest with its manifest is one decision, which
  # keeps the manifest, puts it in force, binds each need and writes the cluster's objects, or
  # refuses, records why, and writes nothing (FM-28).
  use Ehos.DataCase, async: true, group: :ledger_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Ehos.ClusterMocks
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Manifest
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.{ClusterMock, Deployment}
  alias Ehos.Environments.Templates
  alias Ehos.Resources.Binding

  @moduletag evidence: "D-52"

  @v1 "test/support/fixtures/manifests/ledger.json"
  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()
    resource = resource_fixture(serves: :non_production)
    default_binding_fixture(target, resource)

    {:ok, version, :created} = Applications.submit_manifest(admin, File.read!(@v1))
    {:ok, _} = put_in_force(admin, version, target)

    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")

    %{
      admin: admin,
      operator: Scope.for_person(operator),
      target: target,
      resource: resource,
      v1: version
    }
  end

  defp v2, do: @v2 |> File.read!() |> Jason.decode!()

  # v2 with a role that grows, which puts another authority in force (D-52).
  defp grown, do: update_in(v2(), ["offers", "roles"], &Enum.map(&1, fn role -> grown(role) end))

  defp grown(%{"name" => "ledger.clerk"} = role),
    do: %{role | "capabilities" => role["capabilities"] ++ ["ledger.flag_entry"]}

  defp grown(role), do: role

  defp deploy(scope, environment, document, image \\ @image),
    do: Deployments.deploy(scope, environment, image, Jason.encode!(document))

  defp events(outcome, action \\ "deployment.deploy") do
    Repo.all(
      from e in Event,
        where: e.action == ^action and e.outcome == ^outcome,
        order_by: e.occurred_at
    )
  end

  defp application(_c), do: Applications.get_application_by_name("ledger")

  defp deployments, do: Repo.all(Deployment)

  defp flush_cluster do
    receive do
      {kind, _} when kind in [:application] -> flush_cluster()
      {:deployment, _, _} -> flush_cluster()
    after
      0 -> :ok
    end
  end

  # A promotion's decision is always bound to the version in force it was asked for against: one
  # that names none is a defect of its caller, not a decision with no binding.
  # What a promotion's decision is bound to, but `key`.
  defp without(key),
    do:
      Keyword.delete(
        [
          in_force: nil,
          assistant_in_force: nil,
          ei_export_in_force: nil,
          in_force_deployment: nil
        ],
        key
      )

  # #2466: the document shown is bound with the deployment that carried it.
  test "a promotion's decision names the deployment in force it was asked for against" do
    assert_raise KeyError, ~r/key :in_force_deployment not found/, fn ->
      Deployments.decide_promoted(
        nil,
        nil,
        %Ehos.Environments.Environment{},
        @image,
        %{manifest: %{application: "ledger", runtime: nil}},
        without(:in_force_deployment),
        %Deployment{}
      )
    end
  end

  test "a deployment takes the assistant document shown only with the deployment that carried it",
       c do
    for opts <- [[assistant_in_force: nil], [in_force_deployment: nil]] do
      assert_raise ArgumentError, ~r/assistant_in_force: with in_force_deployment:/, fn ->
        Deployments.deploy(c.admin, c.target, @image, Jason.encode!(v2()), opts)
      end
    end
  end

  @tag evidence: "D-EI"
  test "a promotion's decision names the export document it was asked for against" do
    assert_raise KeyError, ~r/key :ei_export_in_force not found/, fn ->
      Deployments.decide_promoted(
        nil,
        nil,
        %Ehos.Environments.Environment{},
        @image,
        %{manifest: %{application: "ledger", runtime: nil}},
        without(:ei_export_in_force),
        %Deployment{}
      )
    end
  end

  test "a promotion's decision names the assistant document it was asked for against" do
    assert_raise KeyError, ~r/key :assistant_in_force not found/, fn ->
      Deployments.decide_promoted(
        nil,
        nil,
        %Ehos.Environments.Environment{},
        @image,
        %{manifest: %{application: "ledger", runtime: nil}},
        without(:assistant_in_force),
        %Deployment{}
      )
    end
  end

  test "a promotion's decision names the version in force it was asked for against" do
    assert_raise KeyError, ~r/key :in_force not found/, fn ->
      Deployments.decide_promoted(
        nil,
        nil,
        %Ehos.Environments.Environment{},
        @image,
        %{manifest: %{application: "ledger", runtime: nil}},
        without(:in_force),
        %Deployment{}
      )
    end
  end

  describe "a deployment allowed" do
    test "keeps the manifest, puts it in force, binds its database and writes both objects", c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()

      assert {:ok, %Deployment{} = deployment} = deploy(c.admin, c.target, v2())

      assert deployment.state == :activating
      assert deployment.image == @image
      assert deployment.image_digest == "sha256:" <> String.duplicate("a", 64)
      assert deployment.names == ["ledger"]

      application = Applications.get_application_by_name("ledger")
      in_force = Applications.version_in_force(application, c.target)
      assert in_force.id == deployment.manifest_version_id
      assert in_force.digest == deployment.manifest_digest
      assert in_force.authority_digest == deployment.authority_digest

      # D-54: the application's own binding, with its schema, used from now on.
      schema = "ehos_ledger_#{String.replace(c.target.name, "-", "_")}"

      assert %Binding{resource_id: resource_id, used_at: %DateTime{}} =
               Repo.get_by(Binding,
                 application_id: application.id,
                 environment_id: c.target.id
               )

      assert resource_id == c.resource.id

      assert_received {:application, "ledger"}
      assert_received {:deployment, written, [:pending]}

      # D-65: the spec carries the deployment's id, and is kept on its row as it was written.
      assert written == deployment.spec

      assert written == %{
               "application" => "ledger",
               "environment" => c.target.name,
               "deployment" => deployment.id,
               "image" => @image,
               "serves" => [%{"name" => "web", "port" => 4000, "public" => true}],
               "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"},
               "migrate" => ["/app/bin/migrate"],
               # D-196: where the register says the data is, which the operator acts at alone.
               "data" => %{
                 "resource" => c.resource.name,
                 "schema" => schema,
                 "location" => %{"provider" => "cloudnativepg"}
               }
             }

      assert [event] = events(:allowed)
      assert event.details["deployment_id"] == deployment.id
      assert event.details["image"] == @image
      assert event.details["digest"] == deployment.manifest_digest
      assert event.details["activation"]["authority"] == "unchanged"
    end

    test "needs only ehos.application.deploy when the manifest changes no one's authority", c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()

      # The v2 offers what the v1 in force offers, so its authority digest is the same (D-52).
      assert {:ok, %Deployment{}} = deploy(c.operator, c.target, v2())
    end

    # D-154: whatever was in force before, a version activated by hand included, the deployment
    # puts its own in force, so the roles in force are those of the code that runs.
    test "puts in force the version it carries, whatever was in force before", c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()
      {:ok, grown, :created} = Applications.submit_manifest(c.admin, Jason.encode!(grown()))
      _event = activated_by_hand(c.admin, grown, c.target)
      assert Applications.version_in_force(application(c), c.target).id == grown.id

      assert {:ok, deployment} = deploy(c.admin, c.target, v2())
      refute deployment.manifest_digest == grown.digest

      assert Applications.version_in_force(application(c), c.target).digest ==
               deployment.manifest_digest

      assert {:ok, again} = deploy(c.admin, c.target, grown())
      assert again.manifest_digest == grown.digest
      assert Applications.version_in_force(application(c), c.target).id == grown.id

      # D-32: the record of the deployment keeps what putting its version in force changed.
      [event] = for e <- events(:allowed), e.details["deployment_id"] == again.id, do: e
      assert event.details["activation"]["authority"] == "changed"
      assert event.details["activation"]["replaced"] == deployment.manifest_digest

      assert event.details["activation"]["diff"]["roles_grown"] == %{
               "ledger.clerk" => ["ledger.flag_entry"]
             }

      assert event.details["activation"]["redescribed"] == []
    end

    test "of an application EHOS does not know yet creates it, for someone who may at the whole platform",
         c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()
      other = rename_manifest_v2(v2(), "payroll5")

      assert {:ok, %Deployment{names: ["payroll5"]}} = deploy(c.admin, c.target, other)
      assert Applications.get_application_by_name("payroll5")
      assert_received {:application, "payroll5"}
    end

    test "a second time keeps the binding the first made, and records a new deployment", c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()

      {:ok, first} = deploy(c.admin, c.target, v2())
      {:ok, second} = deploy(c.admin, c.target, v2(), String.replace(@image, "aaaa", "bbbb"))

      refute first.id == second.id
      assert Repo.aggregate(Binding, :count) == 2
    end

    test "takes an image from a registry with a port and a path, which the database stores", c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()
      image = "k3d-ehos-registry.localhost:5111/team/ledger@sha256:" <> String.duplicate("b", 64)

      assert {:ok, %Deployment{image: ^image}} = deploy(c.admin, c.target, v2(), image)
    end

    test "whose write timed out but landed is confirmed by reading the object back", c do
      mock_apply_application(:ok)
      mock_apply_deployment_timing_out_written()
      mock_deployment_spec_written()

      assert {:ok, %Deployment{}} = deploy(c.admin, c.target, v2())
    end
  end

  describe "a deployment refused" do
    # D-105: production is reached only by promoting a candidate, the first time included.
    @tag evidence: "D-105"
    test "straight to a production environment, before the document is read, and recorded", c do
      production = environment_fixture(%{type: "production"})
      default_binding_fixture(production, resource_fixture(serves: :production))

      assert Deployments.deploy(c.admin, production, @image, "not even a manifest") ==
               {:error, :promotion_required}

      assert [%Event{reason: "promotion_required", details: %{"environment" => name}}] =
               Repo.all(
                 from e in Event,
                   where: e.action == "deployment.deploy" and e.outcome == :refused
               )

      assert name == production.name
      refute Repo.exists?(from d in Deployment, where: d.environment_id == ^production.id)
    end

    @tag evidence: "D-98"
    test "to an ephemeral environment of another application, before anything is bound", c do
      other = Repo.insert!(%Ehos.Applications.Application{name: "other1"})
      template = Repo.insert!(%Ehos.Environments.Template{name: "plain"})

      theirs =
        Repo.insert!(%Ehos.Environments.Environment{
          name: "other-pr-1",
          type: :ephemeral,
          application_id: other.id,
          template_id: template.id,
          created_by_id: c.admin.person.id,
          expires_at: DateTime.add(DateTime.utc_now(:second), 3600)
        })

      assert deploy(c.admin, theirs, v2()) == {:error, :not_its_environment}
      assert deployments() == []

      assert [%{reason: "not_its_environment"}] = events(:refused)
      assert Deployments.summary(:not_its_environment) =~ "belongs to another application"

      # Its preview says so among what the environment refuses, as the deployment would.
      assert {:ok, %{refusals: refusals}} =
               Deployments.preview(c.admin, theirs, Jason.encode!(v2()))

      assert "other-pr-1 is an ephemeral environment of another application" in refusals

      # And no version of another application is put in force there.
      assert Applications.version_in_force(c.v1.application, theirs) == nil
    end

    test "for someone who deploys nowhere near the environment, before the document is read", c do
      for scope <- [Scope.for_person(person_fixture()), nil] do
        assert Deployments.deploy(scope, c.target, @image, "not a manifest") ==
                 {:error, :forbidden}
      end

      assert [_, _] = events(:refused)
      assert deployments() == []
    end

    test "for an image not pinned by digest, or a document that is no ehos.manifest/v2", c do
      assert deploy(c.admin, c.target, v2(), "ghcr.io/empoweredhouse/ledger:1") ==
               {:error, :invalid_image}

      # A space PostgreSQL's locale knows and a byte-wise pattern does not, and a registry's name
      # no reference grammar has: refused before anything is decided, never by the database after.
      for image <- [
            "ghcr.io/empoweredhouse/led\u2003ger@sha256:" <> String.duplicate("a", 64),
            "GHCR.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64),
            "ledger@sha256:" <> String.duplicate("a", 64),
            # PCRE's $ matches before a final newline; PostgreSQL's does not.
            "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64) <> "\n",
            "ghcr.io/" <> String.duplicate("a", 200) <> "@sha256:" <> String.duplicate("a", 64)
          ] do
        assert deploy(c.admin, c.target, v2(), image) == {:error, :invalid_image}, image
      end

      assert {:error, [reason]} =
               Deployments.deploy(c.admin, c.target, @image, File.read!(@v1))

      assert reason =~ "needs an ehos.manifest/v2"

      assert {:error, [_ | _]} = Deployments.deploy(c.admin, c.target, @image, "{")

      assert [invalid | _] = events(:refused)
      assert invalid.reason == "invalid_image"
      assert invalid.details["image"] == "ghcr.io/empoweredhouse/ledger:1"
    end

    @tag evidence: "D-237"
    test "for an image outside the prefixes an environment runs images from, with them", c do
      stub(Ehos.Installation.SettingsMock, :allowed_image_prefixes, fn ->
        ["ghcr.io/empoweredhouse/"]
      end)

      image = "ghcr.io/client-org/demo@sha256:" <> String.duplicate("a", 64)

      assert deploy(c.admin, c.target, v2(), image) == {:error, :image_not_allowed}

      assert [event] = events(:refused)
      assert event.reason == "image_not_allowed"

      assert Map.take(event.details, ["image", "environment", "allowed_prefixes"]) == %{
               "image" => image,
               "environment" => c.target.name,
               "allowed_prefixes" => ["ghcr.io/empoweredhouse/"]
             }

      assert deployments() == []

      assert Deployments.summary(:image_not_allowed) ==
               "the installation does not run images under the prefix of the image; an " <>
                 "operator adds a prefix with `ehosctl upgrade --allowed-image-prefix`"
    end

    @tag evidence: "D-237"
    test "of an image under a prefix the installation allows, as before", c do
      stub(Ehos.Installation.SettingsMock, :allowed_image_prefixes, fn ->
        ["ghcr.io/empoweredhouse/"]
      end)

      mock_apply_application_reported()
      mock_apply_deployment_reported()

      assert {:ok, %Deployment{image: @image}} = deploy(c.admin, c.target, v2())
    end

    test "for a deployer who may not register, when the manifest puts another authority in force",
         c do
      assert deploy(c.operator, c.target, grown()) == {:error, :forbidden}

      assert [event] = events(:refused)
      assert event.details["needs"] == "ehos.application.register"
      assert deployments() == []
    end

    # #780: `approver:` is a promotion's; from a caller of deploy/5 it changed whose right to
    # register was asked. No option deploy/5 does not document is taken, and the refusal names the
    # option, never its value, which may be a credential's.
    @tag evidence: "#780"
    test "for a caller naming an approver, or any option a deployment does not take", c do
      for {key, value} <- [approver: c.admin, carried_from: nil, inforce: "secret-value"] do
        error =
          assert_raise ArgumentError, fn ->
            Deployments.deploy(c.operator, c.target, @image, Jason.encode!(v2()), [
              {:credential_jti, "secret-jti"},
              {key, value}
            ])
          end

        assert error.message == "deploy/5 takes no [#{inspect(key)}]"
      end

      assert events(:refused) == []
      assert deployments() == []
    end

    @tag evidence: "FM-28"
    test "when a need cannot be bound, and nothing reaches the cluster", c do
      staging = environment_fixture()

      assert deploy(c.admin, staging, v2()) == {:error, :unbound}

      assert [event] = events(:refused)
      assert ["needs.database: " <> _] = event.details["needs"]
      assert deployments() == []
      refute Repo.get_by(Binding, environment_id: staging.id)
    end

    # D-170: the check of a database outside the installation, as the operator wrote it.
    @tag evidence: "FM-28"
    test "when its database outside the installation is not fit, with the check's reason", c do
      staging = environment_fixture()
      outside = resource_fixture(provider: "external", serves: :non_production)
      default_binding_fixture(staging, outside)

      for {state, said} <- [
            not_fit: "The certificate does not verify.",
            not_checked: "EHOS has not checked #{outside.name} yet."
          ] do
        mock_resource_object({:ok, ehos_resource_object(outside, state)})

        assert deploy(c.admin, staging, v2()) == {:error, :unbound}
        assert [event | _] = Enum.reverse(events(:refused))

        assert ["needs.database: " <> why] = event.details["needs"]
        assert why =~ "#{outside.name}, bound in #{staging.name}, is a database outside"
        assert why =~ said
      end

      assert deployments() == []
    end

    test "when the check of its database outside the installation cannot be read", c do
      staging = environment_fixture()
      outside = resource_fixture(provider: "external", serves: :non_production)
      default_binding_fixture(staging, outside)
      mock_resource_object({:error, :timeout})

      assert deploy(c.admin, staging, v2()) == {:error, :unbound}
      assert [event] = events(:refused)
      assert [why] = event.details["needs"]
      assert why =~ "EHOS cannot read the check"
    end

    test "when an entry's name is another application's there", c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()

      # ledger-api's web and ledger's api are both ledger-api (D-55).
      {:ok, _} = deploy(c.admin, c.target, rename_manifest_v2(v2(), "ledger-api"))

      with_api =
        update_in(v2(), ["serves"], &(&1 ++ [%{"name" => "api", "port" => 4002}]))

      assert deploy(c.admin, c.target, with_api) == {:error, :name_taken}

      assert [event] = events(:refused)
      assert event.details["names"] == ["ledger-api"]
      assert event.details["held_by"] == "ledger-api"
      assert event.details["application"] == "ledger"
    end

    test "whose objects the cluster refuses fails, with the cluster's answer, the decision kept",
         c do
      mock_apply_application(:ok)
      mock_apply_deployment({:error, {:invalid, "spec.image: no"}})

      assert {:error, {:cluster_refused, %Deployment{state: :failed, failure: failure} = failed}} =
               deploy(c.admin, c.target, v2())

      assert failure =~ "spec.image"
      assert [%Deployment{state: :failed}] = deployments()

      # D-53: the version stays in force, as an activation's does, and the binding is used.
      application = Applications.get_application_by_name("ledger")

      assert Applications.version_in_force(application, c.target).id ==
               failed.manifest_version_id

      assert %Binding{used_at: %DateTime{}} = Repo.get_by(Binding, application_id: application.id)

      assert [%Event{}] = events(:allowed)
      assert events(:refused) == []
    end

    test "keeps what the cluster answered within what its column holds, and no NUL", c do
      answer = String.duplicate("e\u0301", 1100) <> <<0>>

      mock_apply_application({:error, {:invalid, answer}})

      assert {:error, {:cluster_refused, %Deployment{failure: failure}}} =
               deploy(c.admin, c.target, v2())

      assert length(String.codepoints(failure)) == 1024
      refute String.contains?(failure, <<0>>)
    end

    test "decided before a later one of the application there is superseded, and not written",
         c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()
      {:ok, first} = deploy(c.admin, c.target, v2())

      # A deployment decided after this one's decision, before its objects are written.
      Repo.insert!(%{
        first
        | id: Ecto.UUID.generate(),
          inserted_at: DateTime.add(DateTime.utc_now(), 3600, :second)
      })

      flush_cluster()

      assert {:error, {:superseded, %Deployment{state: :superseded}}} =
               deploy(c.admin, c.target, v2(), String.replace(@image, "aaaa", "cccc"))

      refute_received {:deployment, _objects, _states}
    end

    test "whose write timed out and is not what the cluster holds fails", c do
      mock_apply_application(:ok)
      mock_apply_deployment({:error, :timeout})
      mock_deployment_spec({:error, :not_found})

      assert {:error, {:cluster_refused, %Deployment{state: :failed}}} =
               deploy(c.admin, c.target, v2())
    end

    test "in an environment removed since it was read", c do
      Repo.update!(Ecto.Changeset.change(c.target, removed_at: DateTime.utc_now(:second)))

      assert deploy(c.admin, c.target, v2()) == {:error, :not_found}
    end
  end

  describe "a deployment refused for its names or its data (D-54, D-55)" do
    test "when an entry's name would pass 63 characters", c do
      # 60 and "-api": 64 characters.
      long = String.duplicate("l", 60)

      with_api =
        v2()
        |> rename_manifest_v2(long)
        |> Map.delete("needs")
        |> update_in(["serves"], &(&1 ++ [%{"name" => "api", "port" => 4002}]))

      assert deploy(c.admin, c.target, with_api) == {:error, :name_too_long}
      assert [%Event{reason: "name_too_long"}] = events(:refused)
    end

    # a<n>-b in c<n> and a<n> in b-c<n> are both a<n>-b-c<n>: named for the test alone, so no
    # other module takes the same names (#768).
    defp colliding do
      n = System.unique_integer([:positive])

      %{
        a: "a#{n}",
        a_b: "a#{n}-b",
        b_c: environment_fixture(%{name: "b-c#{n}"}),
        c: environment_fixture(%{name: "c#{n}"})
      }
    end

    # With a database, their schema, a<n>_b_c<n>, is refused first; without one, only the object's
    # name is.
    test "when another application in another environment has its object's name", c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()
      %{a: a, a_b: a_b, b_c: b_c, c: c_env} = colliding()

      for environment <- [c_env, b_c],
          do: default_binding_fixture(environment, resource_fixture(serves: :non_production))

      {:ok, _} = deploy(c.admin, c_env, v2() |> rename_manifest_v2(a_b) |> Map.delete("needs"))

      assert deploy(c.admin, b_c, v2() |> rename_manifest_v2(a) |> Map.delete("needs")) ==
               {:error, :object_taken}

      assert [event] = events(:refused)
      assert event.details["object"] == a <> "-" <> b_c.name

      assert Map.take(event.details, ~w(application environment held_by held_in)) == %{
               "application" => a,
               "environment" => b_c.name,
               "held_by" => a_b,
               "held_in" => c_env.name
             }
    end

    test "held by another application whose latest deployment failed, since its objects stay",
         c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()
      {:ok, _} = deploy(c.admin, c.target, rename_manifest_v2(v2(), "ledger-api"))

      mock_apply_application({:error, {:invalid, "no"}})

      assert {:error, {:cluster_refused, _}} =
               deploy(
                 c.admin,
                 c.target,
                 rename_manifest_v2(v2(), "ledger-api"),
                 String.replace(@image, "aaaa", "dddd")
               )

      with_api = update_in(v2(), ["serves"], &(&1 ++ [%{"name" => "api", "port" => 4002}]))
      assert deploy(c.admin, c.target, with_api) == {:error, :name_taken}
    end

    test "but not by a pair whose only deployment failed", c do
      %{a: a, a_b: a_b, b_c: b_c, c: c_env} = colliding()

      mock_apply_application({:error, {:invalid, "no"}})

      assert {:error, {:cluster_refused, _}} =
               deploy(c.admin, c_env, v2() |> rename_manifest_v2(a_b) |> Map.delete("needs"))

      assert {:error, {:cluster_refused, _}} =
               deploy(c.admin, b_c, v2() |> rename_manifest_v2(a) |> Map.delete("needs"))
    end

    test "when a manifest drops the database the application used there", c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()
      {:ok, _} = deploy(c.admin, c.target, v2())

      assert deploy(c.admin, c.target, Map.delete(v2(), "needs")) == {:error, :database_kept}
    end

    test "is said by the preview before it is asked for", c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()
      {:ok, _} = deploy(c.admin, c.target, rename_manifest_v2(v2(), "ledger-api"))

      with_api = update_in(v2(), ["serves"], &(&1 ++ [%{"name" => "api", "port" => 4002}]))

      assert {:ok, preview} = Deployments.preview(c.admin, c.target, Jason.encode!(with_api))
      assert Enum.any?(preview.refusals, &(&1 =~ "ledger-api is ledger-api's"))
    end
  end

  describe "a deployment of an application that seeds itself (D-98)" do
    @describetag evidence: "D-98"

    defp seeding do
      v2()
      |> Map.merge(%{"schema" => "ehos.manifest/v4", "ehos_yaml" => "ehos.yaml/v4"})
      |> put_in(["needs", "database", "seed"], ["/app/bin/seed"])
    end

    # An ephemeral environment of ledger's, made from a template with `attrs` as a deployer makes
    # one, bound to a non-production resource.
    defp ephemeral(c, name, attrs) do
      {:ok, template} = Templates.create(c.admin, Map.put(attrs, "name", name))

      {:ok, _} =
        Ehos.Resources.bind_template(
          c.admin,
          template,
          resource_fixture(serves: :non_production)
        )

      mock_environment_status_not_found()
      mock_apply_environment_ok()

      {:ok, environment} =
        Ehos.EnvironmentLifecycle.create_ephemeral(c.admin, %{
          "name" => "ledger-#{name}",
          "application" => "ledger",
          "template" => name
        })

      environment
    end

    test "is seeded in an ephemeral environment, with its template's profile, copied when it was made",
         c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()
      environment = ephemeral(c, "demo", %{"seed_profile" => "demo"})
      assert environment.seed_profile == "demo"

      # A later change to the template seeds nothing differently.
      template = Templates.get_template_by_name("demo")

      {:ok, _} =
        Templates.update(c.admin, template, %{"seed_profile" => "other"})

      assert {:ok, deployment} = deploy(c.admin, environment, seeding())
      assert_received {:deployment, written, _states}
      assert written["migrate"] == ["/app/bin/migrate"]
      assert written["seed"] == %{"command" => ["/app/bin/seed"], "profile" => "demo"}
      assert deployment.spec["seed"] == written["seed"]
    end

    test "is seeded with no profile when its template names none", c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()
      environment = ephemeral(c, "plain", %{})

      assert {:ok, _deployment} = deploy(c.admin, environment, seeding())
      assert_received {:deployment, written, _states}
      assert written["seed"] == %{"command" => ["/app/bin/seed"]}
    end

    # D-105: production's deployment is decided only from an approved promotion, by the decision
    # Ehos.Promotions makes through decide_promoted/7.
    test "is never seeded in production, whatever its manifest says", c do
      target = environment_fixture(%{type: "production"})
      default_binding_fixture(target, resource_fixture(serves: :production))
      {:ok, parsed} = Manifest.parse(Jason.encode!(seeding()))

      assert {:ok, {:ok, deployment, _entry}} =
               Repo.transact(fn ->
                 # A candidate that carried no graph document.
                 candidate = %Ehos.Deployments.Deployment{id: Ecto.UUID.generate()}

                 {:ok,
                  Deployments.decide_promoted(
                    c.admin,
                    c.admin,
                    target,
                    @image,
                    parsed,
                    [
                      in_force: nil,
                      assistant_in_force: nil,
                      ei_export_in_force: nil,
                      in_force_deployment: nil
                    ],
                    candidate
                  )}
               end)

      assert deployment.spec["migrate"] == ["/app/bin/migrate"]
      refute Map.has_key?(deployment.spec, "seed")
    end
  end

  describe "a deployment that asks to read the people (D-81)" do
    @describetag evidence: "D-81"

    defp reading do
      v2()
      |> Map.merge(%{"schema" => "ehos.manifest/v3", "ehos_yaml" => "ehos.yaml/v3"})
      |> put_in(["needs", "people"], "read")
    end

    test "is shown in the preview as added, then as kept, and carried in the spec", c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()

      {:ok, preview} = Deployments.preview(c.admin, c.target, Jason.encode!(reading()))

      assert preview.people ==
               %{list: :company, capabilities: nil, added: [:list], adds: true}

      assert preview.authority == "unchanged"

      assert {:ok, _deployment} = deploy(c.admin, c.target, reading())
      assert_received {:deployment, %{"people" => "read"}, _states}

      {:ok, again} = Deployments.preview(c.admin, c.target, Jason.encode!(reading()))
      assert again.people == %{list: :company, capabilities: nil, added: [], adds: false}

      # Dropping it is said too: the authority digest does not show it.
      {:ok, without} = Deployments.preview(c.admin, c.target, Jason.encode!(v2()))
      assert without.people == %{removes: true}
    end

    defp in_parts(people) do
      v2()
      |> Map.merge(%{"schema" => "ehos.manifest/v11", "ehos_yaml" => "ehos.yaml/v9"})
      |> put_in(["needs", "people"], people)
    end

    @tag evidence: "D-259"
    test "in parts is previewed with both, a wider list and the check as additions", c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()

      asked = in_parts(%{"list" => "application"})
      {:ok, first} = Deployments.preview(c.admin, c.target, Jason.encode!(asked))
      assert first.refusals == []
      assert first.people == %{list: :application, capabilities: nil, added: [:list], adds: true}

      {:ok, _deployment} = deploy(c.admin, c.target, asked)

      assert_received {:deployment,
                       %{"people" => "read", "peopleAccess" => %{"list" => "application"}},
                       _states}

      for {people, shown} <- [
            {%{"list" => "application"},
             %{list: :application, capabilities: nil, added: [], adds: false}},
            {%{"list" => "application", "capabilities" => "check"},
             %{list: :application, capabilities: :check, added: [:capabilities], adds: true}},
            {%{"list" => "company"},
             %{list: :company, capabilities: nil, added: [:list], adds: true}},
            {%{"list" => "company", "capabilities" => "check"},
             %{list: :company, capabilities: :check, added: [:list, :capabilities], adds: true}}
          ] do
        {:ok, preview} = Deployments.preview(c.admin, c.target, Jason.encode!(in_parts(people)))
        assert preview.people == shown
      end

      {:ok, without} = Deployments.preview(c.admin, c.target, Jason.encode!(v2()))
      assert without.people == %{removes: true}
    end

    # `people: read` asks for the whole company, so only what is wider than that is an addition.
    @tag evidence: "D-259"
    test "in parts over one that asks people: read is previewed as adding only the check", c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()

      {:ok, _deployment} = deploy(c.admin, c.target, reading())
      assert_received {:deployment, %{"people" => "read"} = spec, _states}
      refute Map.has_key?(spec, "peopleAccess")

      for {people, shown} <- [
            {%{"list" => "company", "capabilities" => "check"},
             %{list: :company, capabilities: :check, added: [:capabilities], adds: true}},
            {%{"list" => "company"},
             %{list: :company, capabilities: nil, added: [], adds: false}},
            {%{"list" => "application"},
             %{list: :application, capabilities: nil, added: [], adds: false}}
          ] do
        {:ok, preview} = Deployments.preview(c.admin, c.target, Jason.encode!(in_parts(people)))
        assert preview.people == shown
      end
    end

    @tag evidence: "D-259"
    test "as people: read over one that asks in parts adds only a wider list", c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()

      {:ok, _deployment} = deploy(c.admin, c.target, in_parts(%{"list" => "application"}))
      {:ok, wider} = Deployments.preview(c.admin, c.target, Jason.encode!(reading()))
      assert wider.people == %{list: :company, capabilities: nil, added: [:list], adds: true}

      {:ok, _deployment} = deploy(c.admin, c.target, in_parts(%{"list" => "company"}))
      {:ok, same} = Deployments.preview(c.admin, c.target, Jason.encode!(reading()))
      assert same.people == %{list: :company, capabilities: nil, added: [], adds: false}
    end
  end

  describe "a deployment that names hosts outside the installation (D-135)" do
    @describetag evidence: "D-135"

    # v2's offers in an ehos.manifest/v6 that names the hosts.
    defp reaching(hosts) do
      v2()
      |> Map.merge(%{"schema" => "ehos.manifest/v6", "ehos_yaml" => "ehos.yaml/v5"})
      |> put_in(["needs", "egress"], hosts)
    end

    @hosts [
      %{"host" => "test.registry.example.org", "port" => 8443},
      %{"host" => "registry.example.org"}
    ]

    test "is previewed with its hosts, and needs ehos.application.register to add one", c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()
      {:ok, _} = deploy(c.admin, c.target, v2())

      {:ok, preview} = Deployments.preview(c.operator, c.target, Jason.encode!(reaching(@hosts)))

      assert preview.egress == [
               %{host: "registry.example.org", port: 443, mail_relay: false},
               %{host: "test.registry.example.org", port: 8443, mail_relay: false}
             ]

      assert preview.diff.egress_added == [
               "registry.example.org:443",
               "test.registry.example.org:8443"
             ]

      assert preview.register == %{needed: true, held: false}
      assert [refusal] = preview.refusals
      assert refusal =~ "ehos.application.register"

      assert deploy(c.operator, c.target, reaching(@hosts)) == {:error, :forbidden}
      assert [refused] = events(:refused)
      assert refused.details["needs"] == "ehos.application.register"

      # The refusal names the hosts it would have let the workload reach.
      assert refused.details["egress"] == [
               "registry.example.org:443",
               "test.registry.example.org:8443"
             ]
    end

    test "is recorded with its hosts, and its EhosDeployment carries them, sorted", c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()

      assert {:ok, deployment} = deploy(c.admin, c.target, reaching(@hosts))

      assert_received {:deployment, written, [:pending]}

      assert written["egress"] == [
               %{"host" => "registry.example.org", "port" => 443},
               %{"host" => "test.registry.example.org", "port" => 8443}
             ]

      assert deployment.spec["egress"] == written["egress"]

      assert [event] = events(:allowed)

      assert event.details["egress"] == [
               "registry.example.org:443",
               "test.registry.example.org:8443"
             ]
    end

    test "names no host, and records none, when the manifest names none", c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()

      assert {:ok, deployment} = deploy(c.admin, c.target, reaching([]))
      refute Map.has_key?(deployment.spec, "egress")
      assert [event] = events(:allowed)
      refute Map.has_key?(event.details, "egress")
    end
  end

  describe "a deployment that publishes and subscribes to events (D-41)" do
    @describetag evidence: "D-41"

    @recorded %{
      "name" => "ledger.entry_recorded.v1",
      "fields" => [
        %{"name" => "entry_id", "type" => "id"},
        %{"name" => "amount", "type" => "decimal"}
      ],
      "idempotent_on" => ["entry_id"]
    }
    @issued %{
      "name" => "billing.invoice_issued.v1",
      "consumers" => ["ledger.books:inbox:invoice_issued", "ledger.audit:inbox:issued_invoice"]
    }

    # v2's offers in an ehos.manifest/v10 that publishes an entry recorded and takes billing's
    # invoices issued, in two of its contracts.
    defp eventful do
      v2()
      |> Map.put("schema", "ehos.manifest/v10")
      |> put_in(["offers", "publishes"], [@recorded])
      |> put_in(["needs", "subscribes"], [@issued])
    end

    test "is previewed with its events, and needs ehos.application.register to add one", c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()
      {:ok, _} = deploy(c.admin, c.target, v2())

      {:ok, preview} = Deployments.preview(c.operator, c.target, Jason.encode!(eventful()))

      assert Map.take(preview.diff, [
               :publications_added,
               :publications_removed,
               :publications_changed,
               :subscriptions_added,
               :subscriptions_removed
             ]) == %{
               publications_added: ["ledger.entry_recorded.v1"],
               publications_removed: [],
               publications_changed: [],
               subscriptions_added: ["billing.invoice_issued.v1"],
               subscriptions_removed: []
             }

      assert preview.described.publications_added == [
               %{
                 name: "ledger.entry_recorded.v1",
                 fields: ["amount: decimal", "entry_id: id"],
                 idempotent_on: ["entry_id"]
               }
             ]

      assert preview.register == %{needed: true, held: false}
      assert deploy(c.operator, c.target, eventful()) == {:error, :forbidden}
      assert [refused] = events(:refused)
      assert refused.details["needs"] == "ehos.application.register"
      assert refused.details["publishes"] == ["ledger.entry_recorded.v1"]
      assert refused.details["subscribes"] == ["billing.invoice_issued.v1"]
    end

    test "once approved, its EhosDeployment carries its events and the API reads them in force",
         c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()

      assert {:ok, deployment} = deploy(c.admin, c.target, eventful())
      assert_received {:deployment, written, [:pending]}

      # D-226: and each engine consumer its grant's time, which Ehos.Deployments.GrantTimesTest holds.
      [%{"granted" => granted} = subscription] = written["subscribes"]
      assert Enum.map(granted, & &1["consumer"]) == subscription["consumers"]
      written = %{written | "subscribes" => [Map.delete(subscription, "granted")]}

      assert Map.take(written, ["publishes", "subscribes"]) == %{
               "publishes" => [
                 %{"name" => "ledger.entry_recorded.v1", "fields" => ["amount", "entry_id"]}
               ],
               "subscribes" => [
                 %{
                   "name" => "billing.invoice_issued.v1",
                   "consumers" => [
                     "ledger.audit:inbox:issued_invoice",
                     "ledger.books:inbox:invoice_issued"
                   ]
                 }
               ]
             }

      assert deployment.spec["publishes"] == written["publishes"]
      assert [allowed] = events(:allowed)
      assert allowed.details["publishes"] == ["ledger.entry_recorded.v1"]
      assert allowed.details["subscribes"] == ["billing.invoice_issued.v1"]

      assert {:ok, _environment, [in_force]} = Deployments.events_in_force(c.admin, c.target.name)

      assert Map.delete(in_force, :application_id) == %{
               application: "ledger",
               publishes: [
                 %{
                   name: "ledger.entry_recorded.v1",
                   fields: ["amount: decimal", "entry_id: id"],
                   idempotent_on: ["entry_id"]
                 }
               ],
               subscribes: ["billing.invoice_issued.v1"]
             }
    end

    test "a version that drops them drops them from its EhosDeployment and from what is in force",
         c do
      mock_apply_application_reported()
      mock_apply_deployment_reported()
      {:ok, _} = deploy(c.admin, c.target, eventful())
      flush_cluster()

      assert {:ok, deployment} = deploy(c.admin, c.target, v2())
      assert_received {:deployment, written, _statuses}
      refute Map.has_key?(written, "publishes")
      refute Map.has_key?(written, "subscribes")
      refute Map.has_key?(deployment.spec, "publishes")
      assert Deployments.events_in_force(c.admin, c.target.name) == {:ok, c.target, []}
    end
  end

  defp mock_resource_object(answer),
    do: expect(Ehos.Resources.ClusterMock, :resource_object, fn _name -> answer end)

  defp mock_apply_application(answer),
    do: stub(ClusterMock, :apply_application, fn _name -> answer end)

  defp mock_apply_deployment(answer),
    do: stub(ClusterMock, :apply_deployment, fn _deployment -> answer end)

  defp mock_deployment_spec(answer),
    do: stub(ClusterMock, :deployment_spec, fn _name -> answer end)

  # Each write says what it was given, and that it was written once the decision committed it
  # pending, with no lock held.
  defp mock_apply_deployment_reported do
    test = self()

    stub(ClusterMock, :apply_deployment, fn deployment ->
      send(test, {:deployment, deployment, Enum.map(Repo.all(Deployment), & &1.state)})
      :ok
    end)
  end

  defp mock_apply_application_reported do
    test = self()

    stub(ClusterMock, :apply_application, fn name ->
      send(test, {:application, name})
      :ok
    end)
  end

  # A write times out, though the object it wrote is there: it is told to the test, as the
  # spec read back.
  defp mock_apply_deployment_timing_out_written do
    test = self()

    stub(ClusterMock, :apply_deployment, fn deployment ->
      send(test, {:deployment, deployment})
      {:error, :timeout}
    end)
  end

  defp mock_deployment_spec_written do
    stub(ClusterMock, :deployment_spec, fn _name ->
      receive do
        {:deployment, spec} -> {:ok, spec}
      end
    end)
  end
end
