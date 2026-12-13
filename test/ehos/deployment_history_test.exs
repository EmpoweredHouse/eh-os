defmodule Ehos.DeploymentHistoryTest do
  # What the console shows of an application's deployments: the one in force, its addresses, and
  # the deployments and refusals before it, each with why (D-53, FM-21); and the decision refusing
  # a deployment whose preview no longer holds.
  use Ehos.DataCase, async: true, group: :ledger_application

  import Ecto.Query, only: [from: 2]
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Ehos.ClusterMocks
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.{ClusterMock, Deployment, ServedDomains}

  @moduletag evidence: "D-52"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @other_image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")

    %{
      admin: Scope.for_person(administrator),
      operator: Scope.for_person(operator),
      target: target
    }
  end

  defp v2, do: @v2 |> File.read!() |> Jason.decode!()

  defp deploy(scope, environment, document, image \\ @image, opts \\ []),
    do: Deployments.deploy(scope, environment, image, Jason.encode!(document), opts)

  defp ledger, do: Applications.get_application_by_name("ledger")

  defp domain, do: URI.parse(Ehos.Credentials.issuer()).host

  # What the deployments' poller keeps of the operator's status.
  defp reported!(application_id, environment_id, reported) do
    {1, _rows} =
      Repo.update_all(
        from(s in ServedDomains,
          where: s.application_id == ^application_id and s.environment_id == ^environment_id
        ),
        set: [reported: reported]
      )
  end

  # D-100: a teardown withdraws a pending deployment without its object's lock, so it may do so
  # while the deployment's writer is writing the object.
  describe "a deployment withdrawn while its object is written" do
    @describetag evidence: "D-100"

    for {why, written} <- [{"taken", :ok}, {"refused", {:error, {:invalid, "no"}}}] do
      test "answers the withdrawn deployment when the cluster has #{why} it", c do
        mock_apply_application_ok()
        mock_apply_deployment_withdrawing(unquote(Macro.escape(written)))

        :ok = Deployments.subscribe({:environment, c.target.id})

        assert {:ok, %Deployment{state: :withdrawn}} = deploy(c.admin, c.target, v2())

        # The teardown moved it, not this call: nothing is broadcast as this call's move.
        refute_received {Deployments, :moved, %Deployment{state: :withdrawn}}
      end
    end
  end

  describe "an application's deployments in an environment" do
    test "show the one in force, its address, and those before it with why, newest first", c do
      mock_apply_application_ok()
      mock_apply_deployment_ok()
      # The first needs ehos.application.register too, since it puts an authority in force.
      {:ok, first} = deploy(c.admin, c.target, v2())

      mock_apply_deployment({:error, {:invalid, "spec.image: no"}})
      {:error, {:cluster_refused, failed}} = deploy(c.operator, c.target, v2(), @other_image)

      # A manifest that needs no database, where ledger used one, is refused (D-54).
      assert deploy(c.operator, c.target, Map.delete(v2(), "needs")) ==
               {:error, :database_kept}

      assert {:ok, history} = Deployments.history(c.operator, ledger(), c.target)

      assert %{kind: :deployment, deployment: %Deployment{id: id}, by: by} = history.in_force
      assert by == c.admin.person.email

      assert id == first.id
      assert history.addresses == ["https://ledger.#{c.target.name}.#{domain()}"]

      assert [refused, %{kind: :deployment, deployment: %Deployment{} = listed}] = history.before
      assert listed.id == failed.id
      assert listed.failure =~ "spec.image"

      assert %{kind: :refused, by: by, image: @image} = refused
      assert by == c.operator.person.email
      assert refused.why == "ledger used a database in #{c.target.name}, which stays bound"
      assert refused.digest =~ "sha256:"
    end

    # D-155 (#2029): a person opens the entry where it answers, which a mapped domain changes.
    @tag evidence: "D-155"
    test "show an entry's mapped domain once it serves, and it alone once switched where the " <>
           "canonical address does not serve",
         c do
      mock_apply_application_ok()
      mock_apply_deployment_ok()
      {:ok, _deployment} = deploy(c.admin, c.target, v2())
      canonical = "https://ledger.#{c.target.name}.#{domain()}"
      mapped = "https://ledger.client.example"
      web = %{"entry" => "web", "name" => "ledger.client.example"}
      ready = %{"ready" => "True"}

      for {switched, report, addresses} <- [
            {false, %{"certificate" => %{"ready" => "False"}, "canonical" => "Served"},
             [canonical]},
            {false, %{"certificate" => ready, "canonical" => "Served"}, [canonical, mapped]},
            {true, %{"certificate" => ready, "canonical" => "Served"}, [canonical, mapped]},
            {true, %{"certificate" => ready, "canonical" => "Withdrawn"}, [mapped]},
            # A removal brings the canonical address back, not yet certified again.
            {true, %{"certificate" => ready, "canonical" => "Issuing"}, [mapped]},
            # The operator's report alone never hides the canonical address.
            {false, %{"certificate" => ready, "canonical" => "Withdrawn"}, [canonical, mapped]},
            # A domain is shown only with its certificate ready, and not expired.
            {true, %{"certificate" => %{"ready" => "False"}, "canonical" => "Withdrawn"},
             [canonical]},
            {true,
             %{
               "certificate" => %{"ready" => "True", "notAfter" => "2000-01-01T00:00:00Z"},
               "canonical" => "Withdrawn"
             }, [canonical]},
            {true,
             %{
               "certificate" => %{"ready" => "True", "notAfter" => "2999-01-01T00:00:00Z"},
               "canonical" => "Withdrawn"
             }, [mapped]}
          ] do
        :ok =
          Deployments.serve_domains(ledger().id, c.target.id, [
            Map.merge(web, %{"switched" => switched, "removing" => false, "lost" => false})
          ])

        reported!(ledger().id, c.target.id, [Map.merge(web, report)])

        assert {:ok, history} = Deployments.history(c.operator, ledger(), c.target)
        assert history.addresses == addresses
      end

      # A lost domain, whose DNS no longer agrees, may lead outside the installation.
      :ok =
        Deployments.serve_domains(ledger().id, c.target.id, [
          Map.merge(web, %{"switched" => true, "removing" => false, "lost" => true})
        ])

      reported!(ledger().id, c.target.id, [
        Map.merge(web, %{"certificate" => ready, "canonical" => "Withdrawn"})
      ])

      assert {:ok, history} = Deployments.history(c.operator, ledger(), c.target)
      assert history.addresses == [canonical]

      # A row written before EHOS wrote "lost" says nothing until the next DNS check serves it.
      :ok =
        Deployments.serve_domains(ledger().id, c.target.id, [
          Map.merge(web, %{"switched" => true, "removing" => false})
        ])

      reported!(ledger().id, c.target.id, [
        Map.merge(web, %{"certificate" => ready, "canonical" => "Withdrawn"})
      ])

      assert {:ok, history} = Deployments.history(c.operator, ledger(), c.target)
      assert history.addresses == [canonical]
    end

    @tag evidence: "D-99"
    test "name for each deployment the one decided next, and what it changed: the image, the " <>
           "manifest, or only the versions of secrets",
         c do
      mock_apply_application_ok()
      mock_apply_deployment_ok()
      {:ok, first} = deploy(c.admin, c.target, v2())
      {:ok, second} = deploy(c.admin, c.target, v2(), @other_image)
      {:ok, third} = deploy(c.admin, c.target, v2(), @other_image)
      {:ok, fourth} = deploy(c.admin, c.target, v2(), @other_image)

      # As setting a secret's value rolls a deployment (D-99): the same image and manifest, the
      # secret at its next version.
      for {deployment, version} <- [{first, 1}, {second, 1}, {third, 2}, {fourth, 2}] do
        secrets = [
          %{"name" => "api-key", "path" => "environments/x/api-key", "version" => version}
        ]

        Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id),
          set: [spec: %{"secrets" => secrets}]
        )
      end

      assert {:ok, history} = Deployments.history(c.admin, ledger(), c.target)
      assert history.in_force.deployment.id == fourth.id
      refute Map.has_key?(history.in_force, :next)

      assert [
               %{deployment: %{id: third_id}, next: to_fourth},
               %{deployment: %{id: second_id}, next: to_third},
               %{deployment: %{id: first_id}, next: to_second}
             ] = history.before

      assert {first_id, second_id, third_id} == {first.id, second.id, third.id}
      assert %{id: id, changes: [:image]} = to_second
      assert id == second.id
      assert %{id: id, changes: [{:secrets, ["api-key"]}]} = to_third
      assert id == third.id
      # Deployed again as it was: nothing changed.
      assert %{id: id, changes: []} = to_fourth
      assert id == fourth.id

      # Read with fewer before it, the newest of those still names the one in force, read too.
      assert {:ok, %{before: [%{next: %{id: ^id}}]}} =
               Deployments.history(c.admin, ledger(), c.target, limit: 1)
    end

    test "name for one superseded the deployment that took its place, past one that failed", c do
      mock_apply_application_ok()
      mock_apply_deployment_ok()
      {:ok, first} = deploy(c.admin, c.target, v2())
      mock_apply_deployment({:error, {:invalid, "spec.image: no"}})
      {:error, {:cluster_refused, failed}} = deploy(c.admin, c.target, v2(), @other_image)
      mock_apply_application_ok()
      mock_apply_deployment_ok()
      {:ok, last} = deploy(c.admin, c.target, v2(), @other_image)
      Repo.update_all(from(d in Deployment, where: d.id == ^first.id), set: [state: :superseded])

      assert {:ok, %{before: [to_last, to_failed]}} =
               Deployments.history(c.admin, ledger(), c.target)

      # The failed one was followed by the last; the first was replaced by the last, not by it.
      assert {to_last.deployment.id, to_last.next.id} == {failed.id, last.id}
      assert {to_failed.deployment.id, to_failed.next.id} == {first.id, last.id}
      assert to_failed.next.changes == [:image]
    end

    @tag evidence: "D-99"
    test "name the secrets a deployment changed only to someone who may list them", c do
      mock_apply_application_ok()
      mock_apply_deployment_ok()
      {:ok, first} = deploy(c.admin, c.target, v2())
      {:ok, second} = deploy(c.admin, c.target, v2())

      for {deployment, version} <- [{first, 1}, {second, 2}] do
        Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id),
          set: [spec: %{"secrets" => [%{"name" => "api-key", "version" => version}]}]
        )
      end

      registrar = person_fixture()
      bind_role(registrar, "ehos.registrar", {:application, ledger().id})

      assert {:ok, %{before: [%{next: %{changes: [{:secrets, ["api-key"]}]}}]}} =
               Deployments.history(c.admin, ledger(), c.target)

      assert {:ok, %{before: [%{next: %{changes: [{:secrets, []}]}}]}} =
               Deployments.history(Scope.for_person(registrar), ledger(), c.target)
    end

    test "order a deployment and a refusal by the database's clock, which records both" do
      # The application's clock can run milliseconds apart from the database's. A refusal's time
      # is the database's (Ehos.Audit.Event), so a deployment's is too: the application never sets
      # it, and the database writes it, by the same clock.
      refute :inserted_at in Deployment.__schema__(:autogenerate_fields)
      assert :inserted_at in Deployment.__schema__(:read_after_writes)

      # In UTC whatever the session's time zone, as each column holds UTC without a zone.
      for {table, column, default} <- [
            {"deployments", "inserted_at", "timezone('UTC'::text, clock_timestamp())"},
            {"audit_events", "occurred_at", "timezone('UTC'::text, clock_timestamp())"},
            {"sign_in_revoked_families", "revoked_at", "timezone('UTC'::text, now())"}
          ] do
        assert %{rows: [[^default]]} =
                 Repo.query!(
                   """
                   SELECT column_default FROM information_schema.columns
                   WHERE table_schema = current_schema() AND table_name = $1 AND column_name = $2
                   """,
                   [table, column]
                 )
      end
    end

    test "list a refusal decided before the application existed, by the names it recorded", c do
      staging = environment_fixture()
      assert deploy(c.admin, staging, v2()) == {:error, :unbound}

      mock_apply_application_ok()
      mock_apply_deployment_ok()
      default_binding_fixture(staging, resource_fixture(serves: :non_production))
      {:ok, _} = deploy(c.admin, staging, v2())

      assert {:ok, %{before: [refused]}} = Deployments.history(c.admin, ledger(), staging)
      assert %Event{application_id: nil} = Repo.get!(Event, refused.id)
      assert refused.why =~ "needs.database: #{staging.name} has no resource bound"
    end

    test "say whose a name is that refused one", c do
      mock_apply_application_ok()
      mock_apply_deployment_ok()
      {:ok, _} = deploy(c.admin, c.target, v2())
      {:ok, _} = deploy(c.admin, c.target, rename_manifest_v2(v2(), "ledger-api"))

      with_api = update_in(v2(), ["serves"], &(&1 ++ [%{"name" => "api", "port" => 4002}]))
      assert deploy(c.admin, c.target, with_api) == {:error, :name_taken}

      # Recorded as ledger's refusal, not ledger-api's, whose name it is.
      assert {:ok, %{in_force: %{}, before: [refused]}} =
               Deployments.history(c.admin, ledger(), c.target)

      assert refused.why == "ledger-api is ledger-api's in #{c.target.name}"

      assert {:ok, %{before: []}} =
               Deployments.history(
                 c.admin,
                 Applications.get_application_by_name("ledger-api"),
                 c.target
               )
    end

    # #1284: as the preview says it, not by its code.
    test "say that an environment refused is another application's ephemeral one", c do
      mock_apply_application_ok()
      mock_apply_deployment_ok()
      {:ok, _} = deploy(c.admin, c.target, v2())

      other = Repo.insert!(%Applications.Application{name: "other1"})

      theirs =
        Repo.insert!(%Ehos.Environments.Environment{
          name: "other-pr-1",
          type: :ephemeral,
          application_id: other.id,
          template_id: Repo.insert!(%Ehos.Environments.Template{name: "plain"}).id,
          created_by_id: c.admin.person.id,
          expires_at: DateTime.add(DateTime.utc_now(:second), 3600)
        })

      assert deploy(c.admin, theirs, v2()) == {:error, :not_its_environment}

      assert {:ok, %{before: [refused]}} = Deployments.history(c.admin, ledger(), theirs)
      assert refused.why == "other-pr-1 is an ephemeral environment of another application"
    end

    test "leave out the refusals of an environment of that name removed before", c do
      mock_apply_application_ok()
      mock_apply_deployment_ok()
      {:ok, _} = deploy(c.admin, c.target, v2())

      Repo.insert!(%Event{
        occurred_at: %{DateTime.add(c.target.inserted_at, -60) | microsecond: {0, 6}},
        via: :console,
        action: "deployment.deploy",
        outcome: :refused,
        reason: "unbound",
        details: %{"application" => "ledger", "environment" => c.target.name, "needs" => []}
      })

      assert {:ok, %{before: []}} = Deployments.history(c.admin, ledger(), c.target)
    end

    test "are for those who may deploy it or register it there, and no one else", c do
      mock_apply_application_ok()
      mock_apply_deployment_ok()
      {:ok, _} = deploy(c.admin, c.target, v2())
      application = ledger()
      staging = environment_fixture()

      registrar = person_fixture()
      bind_role(registrar, "ehos.application_administrator", {:application, application.id})

      elsewhere = person_fixture()

      bind_role(
        elsewhere,
        "ehos.application_administrator",
        {:application, application.id, staging.id}
      )

      for scope <- [c.operator, Scope.for_person(registrar)] do
        assert {:ok, _} = Deployments.history(scope, application, c.target)
        assert Deployments.reads_history?(scope, application, c.target)
      end

      for scope <- [Scope.for_person(elsewhere), Scope.for_person(person_fixture()), nil] do
        assert Deployments.history(scope, application, c.target) == {:error, :forbidden}
        refute Deployments.reads_history?(scope, application, c.target)
      end

      assert Deployments.visible_environments(Scope.for_person(elsewhere), application) == [
               staging
             ]

      assert Deployments.visible_environments(nil, application) == []
    end
  end

  describe "the environments a person may deploy to" do
    test "are every one their ehos.application.deploy reaches", c do
      staging = environment_fixture()
      application = Applications.get_application_by_name("ledger")
      assert application == nil

      mock_apply_application_ok()
      mock_apply_deployment_ok()
      {:ok, _} = deploy(c.admin, c.target, v2())

      one = person_fixture()
      bind_role(one, "ehos.application_administrator", {:application, ledger().id, staging.id})

      assert Enum.map(Deployments.environments(c.operator), & &1.id) ==
               Enum.map(Enum.sort_by([c.target, staging], & &1.name), & &1.id)

      assert Deployments.environments(Scope.for_person(one)) == [staging]
      assert Deployments.environments(Scope.for_person(person_fixture())) == []
    end
  end

  describe "what is deployed in an environment" do
    test "shows each application's deployment in force to those who may see it", c do
      mock_apply_application_ok()
      mock_apply_deployment_ok()
      {:ok, ledger_deployment} = deploy(c.admin, c.target, v2())

      {:ok, _} =
        deploy(c.admin, c.target, v2() |> Map.delete("needs") |> rename_manifest_v2("other2"))

      mock_apply_deployment({:error, {:invalid, "no"}})
      {:error, {:cluster_refused, _}} = deploy(c.admin, c.target, v2(), @other_image)

      only_ledger = person_fixture()

      bind_role(
        only_ledger,
        "ehos.application_administrator",
        {:application, ledger().id, c.target.id}
      )

      assert [%{application: %{name: "ledger"}, deployment: %{id: id}}, %{application: other}] =
               Deployments.deployed(c.operator, c.target)

      # The deployment that failed left the one before it in force.
      assert id == ledger_deployment.id
      assert other.name == "other2"

      assert [%{application: %{name: "ledger"}}] =
               Deployments.deployed(Scope.for_person(only_ledger), c.target)

      assert Deployments.deployed(Scope.for_person(person_fixture()), c.target) == []
    end
  end

  describe "a deployment confirmed from a preview" do
    test "is refused, and recorded, when the version in force changed after it", c do
      mock_apply_application_ok()
      mock_apply_deployment_ok()
      {:ok, preview} = Deployments.preview(c.admin, c.target, Jason.encode!(v2()))
      assert preview.in_force == nil

      {:ok, _} = deploy(c.admin, c.target, v2())
      changed = put_in(v2(), ["health", "ready"], "/ready")

      assert deploy(c.admin, c.target, changed, @image, in_force: preview.in_force) ==
               {:error, :changed}

      assert [%Event{reason: "changed"} = event] =
               Repo.all(from e in Event, where: e.outcome == :refused)

      assert event.details["previewed"] == nil
      assert event.details["in_force"] =~ "sha256:"

      assert {:ok, %{before: [%{kind: :refused, why: why} | _]}} =
               Deployments.history(c.admin, ledger(), c.target)

      assert why == "the version in force in #{c.target.name} changed after the preview"

      # As shown, it is deployed.
      {:ok, again} = Deployments.preview(c.admin, c.target, Jason.encode!(changed))

      assert {:ok, %Deployment{}} =
               deploy(c.admin, c.target, changed, @image, in_force: again.in_force)
    end
  end

  describe "a deployment confirmed from a preview, by someone who may only deploy" do
    test "is refused as changed, not as forbidden, when another authority came into force", c do
      mock_apply_application_ok()
      mock_apply_deployment_ok()
      {:ok, _} = deploy(c.admin, c.target, v2())

      {:ok, preview} = Deployments.preview(c.operator, c.target, Jason.encode!(v2()))
      assert preview.authority == "unchanged" and preview.refusals == []

      grown =
        put_in(v2(), ["offers", "roles", Access.at(0), "capabilities"], [
          "ledger.flag_entry",
          "ledger.record_entry"
        ])

      {:ok, _} = deploy(c.admin, c.target, grown)

      assert deploy(c.operator, c.target, v2(), @other_image, in_force: preview.in_force) ==
               {:error, :changed}
    end
  end

  describe "an application's deployments read by name, for EHOS's API (#413)" do
    # An agent acts with its own bindings, never its owner's, however wide those are (D-47).
    test "judge an agent by its own bindings, and record its refusal as its own", c do
      mock_apply_application_ok()
      mock_apply_deployment_ok()
      {:ok, _} = deploy(c.admin, c.target, v2())
      {:ok, agent} = Ehos.Agents.create_agent(c.admin, "watcher")
      as_agent = %Scope{person: agent, via: :api}

      assert Deployments.history_named(as_agent, "ledger", c.target.name) ==
               {:error, :forbidden}

      assert [%Event{actor_id: actor_id, reason: "missing_capability"}] =
               Repo.all(from e in Event, where: e.action == "deployment.read")

      assert actor_id == agent.id

      bind_role(agent, "ehos.platform_operator", {:application, ledger().id, c.target.id})

      assert {:ok, %{in_force: %{deployment: %Deployment{}}}} =
               Deployments.history_named(as_agent, "ledger", c.target.name)
    end
  end

  defp mock_apply_deployment(answer),
    do: stub(ClusterMock, :apply_deployment, fn _deployment -> answer end)

  # A teardown withdraws the deployment while its object is written, which then answers `answer`.
  defp mock_apply_deployment_withdrawing(answer) do
    stub(ClusterMock, :apply_deployment, fn %{"deployment" => id} ->
      {1, _} =
        Repo.update_all(from(d in Deployment, where: d.id == ^id), set: [state: :withdrawn])

      answer
    end)
  end
end
