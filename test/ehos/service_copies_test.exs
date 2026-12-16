defmodule Ehos.ServiceCopiesTest do
  # D-188, rules 3 and 4 (#1766): a deployment of an application to an ephemeral environment made
  # from an environment template puts each utility service the template names for it, and the
  # version asks for, in force there as the build in force in the entry's production environment,
  # with the service agreement that lets the application call it. A copy that cannot be made
  # refuses the application's deployment, naming the service. Not async: `Ehos.ServiceCopiesFixtures`
  # makes ephemeral environments.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.OpenBao
  import Ehos.ServiceCopiesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.ManifestVersion
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.DeploymentIdentities
  alias Ehos.DeploymentIdentities.DeploymentIdentity
  alias Ehos.Deployments
  alias Ehos.Deployments.{ClusterMock, Deployment, Refusal}
  alias Ehos.EnvironmentLifecycle
  alias Ehos.Environments.Environment
  alias Ehos.Services.{Agreement, Agreements}
  alias Ehos.TemplateEntries

  @moduletag evidence: "D-188"

  @image "ghcr.io/acme/office@sha256:" <> String.duplicate("b", 64)
  @hosts [%{"host" => "api.office.example.org", "port" => 443}]

  setup do
    stub_openbao()
    # A withdrawn copy's object is read before it is deleted; none is in these tests' cluster.
    stub(ClusterMock, :deployment_spec, fn _name -> {:error, :not_found} end)
    c = service_copies()
    service = service_in_production(c)
    caller = caller(c)

    deployer = person_fixture()
    bind_role(deployer, "ehos.application_administrator", {:application, service.id})

    owner = person_fixture()
    bind_role(owner, "ehos.process_owner", {:application, caller.id})

    Map.merge(c, %{
      service_app: service,
      caller_app: caller,
      deployer: Scope.for_person(deployer),
      owner: Scope.for_person(owner),
      preview: preview(c, c.caller)
    })
  end

  defp entry_set(c) do
    {:ok, _listed} =
      TemplateEntries.set_service_entry(
        c.deployer,
        c.caller,
        c.template.name,
        c.service,
        c.production.name
      )

    :ok
  end

  defp deploy(c, scope \\ nil, services \\ nil),
    do:
      Deployments.deploy(
        scope || c.admin,
        c.preview,
        @image,
        caller_manifest(c.caller, services || [c.service]),
        credential(scope || c.admin, "acme/office")
      )

  # D-237: a pipeline's deployment names the credential its exchange issued, whose repository
  # GitHub's token named, as Ehos.DeploymentIdentities.Exchange records it; a person's names none.
  defp credential(%Scope{deployment_identity: %{id: identity}}, repository) do
    jti = Ecto.UUID.generate()

    Repo.insert!(%Event{
      via: :api,
      action: "deployment_identity.exchange",
      outcome: :allowed,
      subject_id: identity,
      details: %{"credential_jti" => jti, "repository" => repository}
    })

    [credential_jti: jti]
  end

  defp credential(_person, _repository), do: []

  defp in_force(application, environment) do
    Repo.all(
      from d in Deployment,
        where:
          d.application_id == ^application.id and d.environment_id == ^environment.id and
            d.state in ^Deployment.in_force(),
        order_by: [desc: d.inserted_at]
    )
  end

  defp copies(c), do: in_force(c.service_app, c.preview)
  defp in_production(c), do: hd(in_force(c.service_app, c.production))

  defp agreement(c),
    do:
      Repo.get_by(Agreement,
        service_id: c.service_app.id,
        application_id: c.caller_app.id,
        environment_id: c.preview.id
      )

  defp deploy_events(outcome),
    do:
      Repo.all(
        from e in Event,
          where: e.action == "deployment.deploy" and e.outcome == ^outcome,
          order_by: e.occurred_at
      )

  describe "a deployment to a preview made from the template" do
    setup c do
      :ok = entry_set(c)
      :ok
    end

    test "puts the build in force in the source there, made by the entry's setter, with its origin",
         c do
      assert {:ok, %Deployment{}} = deploy(c)

      production = in_production(c)
      assert [copy] = copies(c)

      assert %{
               image_digest: copy.image_digest,
               manifest_version_id: copy.manifest_version_id,
               from_template_id: copy.from_template_id,
               deployed_by_id: copy.deployed_by_id
             } == %{
               image_digest: production.image_digest,
               manifest_version_id: production.manifest_version_id,
               from_template_id: c.template.id,
               deployed_by_id: c.deployer.person.id
             }

      assert %{id: version_id} =
               Applications.version_in_force(c.service_app, c.preview)

      assert version_id == production.manifest_version_id

      # The record of the application's deployment names the copy, what it was made from and by
      # whose entry; the copy is written to the cluster with it.
      assert [%{details: details}] = Enum.take(deploy_events(:allowed), -1)

      assert Map.take(details, ["copies", "agreements_withdrawn"]) == %{
               "copies" => [
                 %{
                   "service" => c.service,
                   "deployment_id" => copy.id,
                   "from_deployment_id" => production.id,
                   "set_by" => c.deployer.person.id
                 }
               ],
               "agreements_withdrawn" => []
             }

      assert Repo.reload!(copy).state != :pending
    end

    test "gives the service agreement, with the template as its origin, and the copy's address",
         c do
      assert {:ok, %Deployment{}} = deploy(c)

      assert %Agreement{
               agreed_by_id: agreed_by,
               from_template_id: from_template,
               withdrawn_at: nil
             } = agreement(c)

      assert {agreed_by, from_template} == {c.deployer.person.id, c.template.id}

      assert holding(c) == [
               %{
                 service_id: c.service_app.id,
                 service: c.service,
                 application_id: c.caller_app.id,
                 application: c.caller,
                 environment_id: c.preview.id,
                 address: %{entry: "http", port: 8080}
               }
             ]
    end

    test "withdraws the agreement once the entry is passed over, and gives it again after", c do
      assert {:ok, _deployed} = deploy(c)
      Repo.delete_all(where(RoleBinding, principal_id: ^c.deployer.person.id))

      assert {:ok, _deployed} = deploy(c)
      assert %Agreement{withdrawn_at: %DateTime{}} = agreement(c)
      assert holding(c) == []
      assert copies(c) == []

      # The record of that deployment names the entry skipped and why, the copy and the agreement
      # it withdrew.
      assert [%{details: details}] = Enum.take(deploy_events(:allowed), -1)
      assert [%Deployment{id: withdrawn_copy, state: :withdrawn}] = withdrawn_copies(c)

      assert Map.take(details, ["copies_skipped", "copies_withdrawn", "agreements_withdrawn"]) ==
               %{
                 "copies_skipped" => [%{"service" => c.service, "reason" => "setter_lost"}],
                 "copies_withdrawn" => [withdrawn_copy],
                 "agreements_withdrawn" => [c.service_app.id]
               }

      bind_role(
        c.deployer.person,
        "ehos.application_administrator",
        {:application, c.service_app.id}
      )

      assert {:ok, _deployed} = deploy(c)
      assert %Agreement{withdrawn_at: nil} = agreement(c)
      assert [%{service: _}] = holding(c)
    end

    test "copies a pipeline's deployment too, with the setter as who agreed", c do
      assert {:ok, %Deployment{}} = deploy(c, pipeline(c))

      assert [%Deployment{deployed_by_id: by}] = copies(c)
      assert %Agreement{agreed_by_id: ^by} = agreement(c)
      assert by == c.deployer.person.id
    end

    test "does not copy again a build already there, and copies a newer one at the next deployment",
         c do
      assert {:ok, _deployed} = deploy(c)
      assert {:ok, _deployed} = deploy(c)
      assert [first] = copies(c)
      assert Repo.aggregate(where(Deployment, application_id: ^c.service_app.id), :count) == 3

      # A promotion of the service in production reaches the preview at the next deployment.
      newer = service_in_production(c, [], %{"compute" => %{"memory" => "256Mi"}})
      assert {:ok, _deployed} = deploy(c)
      assert [latest | _older] = copies(c)
      assert latest.manifest_version_id == in_production(c).manifest_version_id
      assert latest.manifest_version_id != first.manifest_version_id
      assert newer.id == c.service_app.id
    end

    test "a person still cannot deploy the service into the application's preview by hand", c do
      assert Deployments.deploy(c.admin, c.preview, @image, service_manifest(c.service, [])) ==
               {:error, :not_its_environment}
    end
  end

  describe "an entry is passed over" do
    test "when the version deployed does not ask for the service", c do
      :ok = entry_set(c)

      assert {:ok, %Deployment{}} = deploy(c, nil, [])
      assert {copies(c), agreement(c)} == {[], nil}
      assert skipped() == nil
    end

    test "when its setter no longer may deploy the service", c do
      :ok = entry_set(c)
      Repo.delete_all(where(RoleBinding, principal_id: ^c.deployer.person.id))

      assert {:ok, %Deployment{}} = deploy(c)
      assert {copies(c), agreement(c)} == {[], nil}
    end

    test "when the service names a host the application's side did not agree to", c do
      _hosts = service_in_production(c, @hosts)
      :ok = entry_set(c)

      assert {:ok, %Deployment{}} = deploy(c)
      assert {copies(c), agreement(c)} == {[], nil}

      {:ok, _listed} = agree(c)

      assert {:ok, %Deployment{}} = deploy(c)
      assert [%Deployment{}] = copies(c)

      assert %Agreement{application_hosts: ["api.office.example.org:443"]} = agreement(c)
      assert [%{service: _}] = holding(c)
    end

    test "never when a promotion drops a host the application's side agreed to", c do
      both = @hosts ++ [%{"host" => "files.office.example.org", "port" => 443}]
      _both = service_in_production(c, both)
      :ok = entry_set(c)
      {:ok, _listed} = agree(c, ["api.office.example.org:443", "files.office.example.org:443"])

      _fewer = service_in_production(c, @hosts)
      assert {:ok, _deployed} = deploy(c)

      assert [%Deployment{manifest_version_id: copied}] = copies(c)
      assert copied == in_production(c).manifest_version_id

      assert %Agreement{withdrawn_at: nil, application_hosts: ["api.office.example.org:443"]} =
               agreement(c)

      assert [%{service: _}] = holding(c)
    end

    test "until the application's side agrees again to the hosts a promotion added", c do
      _hosts = service_in_production(c, @hosts)
      :ok = entry_set(c)
      {:ok, _listed} = agree(c)
      assert {:ok, _deployed} = deploy(c)

      more = @hosts ++ [%{"host" => "files.office.example.org", "port" => 443}]
      _more = service_in_production(c, more)
      assert {:ok, _deployed} = deploy(c)
      assert copies(c) == []
      assert %Agreement{withdrawn_at: %DateTime{}} = agreement(c)

      assert [%{details: %{"copies_skipped" => skipped}}] = Enum.take(deploy_events(:allowed), -1)
      assert skipped == [%{"service" => c.service, "reason" => "hosts_not_agreed"}]

      {:ok, _listed} =
        agree(c, ["api.office.example.org:443", "files.office.example.org:443"])

      assert {:ok, _deployed} = deploy(c)

      assert %Agreement{
               withdrawn_at: nil,
               application_hosts: ["api.office.example.org:443", "files.office.example.org:443"]
             } = agreement(c)

      assert [%{service: _}] = holding(c)
    end

    test "when whoever agreed to its hosts for the application no longer may", c do
      _hosts = service_in_production(c, @hosts)
      :ok = entry_set(c)
      {:ok, _listed} = agree(c)
      Repo.delete_all(where(RoleBinding, principal_id: ^c.owner.person.id))

      assert {:ok, %Deployment{}} = deploy(c)
      assert {copies(c), agreement(c)} == {[], nil}
      assert skipped() == [%{"service" => c.service, "reason" => "application_side_lost"}]
    end

    test "when the source has no deployment of the service active", c do
      :ok = entry_set(c)
      {1, _} = Repo.update_all(where(Deployment, id: ^in_production(c).id), set: [state: :failed])

      assert {:ok, %Deployment{}} = deploy(c)
      assert {copies(c), agreement(c)} == {[], nil}
      assert skipped() == [%{"service" => c.service, "reason" => "no_source"}]
    end

    test "when the source's version no longer reads as a manifest", c do
      :ok = entry_set(c)

      {1, _} =
        Repo.update_all(where(ManifestVersion, id: ^in_production(c).manifest_version_id),
          set: [canonical: "not a manifest"]
        )

      assert {:ok, %Deployment{}} = deploy(c)
      assert {copies(c), agreement(c)} == {[], nil}
      assert skipped() == [%{"service" => c.service, "reason" => "unreadable"}]
    end

    test "when the environment was made without its template's entries", c do
      :ok = entry_set(c)

      {:ok, bare} =
        EnvironmentLifecycle.create_ephemeral(c.admin, %{
          "name" => "bare-#{System.unique_integer([:positive])}",
          "application" => c.caller,
          "template" => c.template.name,
          "template_entries" => false
        })

      assert {:ok, %Deployment{}} =
               Deployments.deploy(c.admin, bare, @image, caller_manifest(c.caller, [c.service]))

      assert in_force(c.service_app, bare) == []
    end
  end

  describe "a copy that cannot be made refuses the application's deployment" do
    test "when one of its names is one of the application's, naming both", c do
      # The service `<caller>-pdf` serves `http`, as `<caller>-pdf-http`; the caller serves an entry
      # `pdf-http`, which has the same name. Neither is in force for the other's check to see.
      clash = %{c | service: c.caller <> "-pdf"}
      clashing = service_in_production(clash)

      bind_role(c.deployer.person, "ehos.application_administrator", {:application, clashing.id})

      {:ok, _listed} =
        TemplateEntries.set_service_entry(
          c.deployer,
          c.caller,
          c.template.name,
          clash.service,
          c.production.name
        )

      document =
        c.caller
        |> caller_manifest([clash.service])
        |> Jason.decode!()
        |> Map.update!("serves", &(&1 ++ [%{"name" => "pdf-http", "port" => 4002}]))
        |> Jason.encode!()

      assert Deployments.deploy(c.admin, c.preview, @image, document) == {:error, :name_taken}

      assert [%{details: details}] = deploy_events(:refused)

      assert Map.take(details, ["names", "held_by", "service"]) == %{
               "names" => [c.caller <> "-pdf-http"],
               "held_by" => c.caller,
               "service" => clash.service
             }

      assert in_force(clashing, c.preview) == []
    end

    test "when the preview has no room for both, naming the service", c do
      :ok = entry_set(c)

      c.preview
      |> Ecto.Changeset.change(quota: %{"requests.memory" => "1Gi"})
      |> Repo.update!()

      document =
        c.caller
        |> caller_manifest([c.service])
        |> Jason.decode!()
        |> put_in(["needs", "compute"], %{"memory" => "512Mi"})
        |> Jason.encode!()

      assert Deployments.deploy(c.admin, Repo.reload!(c.preview), @image, document) ==
               {:error, :no_room}

      assert [%{details: %{"services" => [service], "room" => [reason | _]}}] =
               deploy_events(:refused)

      assert service == c.service
      assert reason =~ "with this one and its copies of #{c.service}"
      assert copies(c) == []
    end

    test "when a secret of the service has no value there, naming the service", c do
      # The service's own preview and production have their values, the template no default.
      own =
        Repo.one!(
          from e in Environment,
            where: e.application_id == ^c.service_app.id and is_nil(e.removed_at)
        )

      for environment <- [own, c.production] do
        {:ok, _secret} =
          Deployments.set_secret(
            c.admin,
            c.service,
            {:environment, environment.name},
            "api_key",
            "s3cret"
          )
      end

      _secret = service_in_production(c, [], %{"secrets" => [%{"name" => "api_key"}]})
      :ok = entry_set(c)

      assert deploy(c) == {:error, :secret_unresolved}

      assert [%{details: %{"service" => service, "secrets" => ["api_key"]}}] =
               deploy_events(:refused)

      assert service == c.service
      assert copies(c) == []

      # The template's default for the service, never production's, gives it a value.
      {:ok, _secret} =
        Deployments.set_secret(
          c.admin,
          c.service,
          {:template, c.template.name},
          "api_key",
          "s3cret"
        )

      assert {:ok, %Deployment{}} = deploy(c)
      assert [%Deployment{}] = copies(c)
    end
  end

  describe "a copy the template no longer gives" do
    setup c do
      :ok = entry_set(c)
      {:ok, _deployed} = deploy(c)
      [copy] = copies(c)
      %{copy: copy}
    end

    test "is withdrawn when the application's side removes its entry, before the quota counts it",
         c do
      {:ok, _removed} =
        TemplateEntries.remove_service_entry(c.owner, c.caller, c.template.name, c.service)

      # Room for the application's new version alone, once the copy's is free.
      c.preview
      |> Ecto.Changeset.change(quota: %{"requests.memory" => "1Gi"})
      |> Repo.update!()

      document =
        c.caller
        |> caller_manifest([c.service])
        |> Jason.decode!()
        |> put_in(["needs", "compute"], %{"memory" => "512Mi"})
        |> Jason.encode!()

      expect(ClusterMock, :deployment_spec, fn name ->
        assert name == c.copy.object
        {:ok, %{"deployment" => c.copy.id}}
      end)

      expect(ClusterMock, :delete_deployment, fn name ->
        assert name == c.copy.object
        :ok
      end)

      assert {:ok, %Deployment{}} =
               Deployments.deploy(c.admin, Repo.reload!(c.preview), @image, document)

      assert {Repo.reload!(c.copy).state, copies(c)} == {:withdrawn, []}
      assert Applications.version_in_force(c.service_app, c.preview) == nil
      assert %Agreement{withdrawn_at: %DateTime{}} = agreement(c)

      assert [%{details: %{"copies_withdrawn" => [withdrawn]} = details}] =
               Enum.take(deploy_events(:allowed), -1)

      assert {withdrawn, Map.has_key?(details, "copies_skipped")} == {c.copy.id, false}
    end

    test "is withdrawn when the version deployed stops asking for its service, with nothing skipped",
         c do
      stub(ClusterMock, :deployment_spec, fn _name -> {:error, :not_found} end)

      assert {:ok, %Deployment{}} = deploy(c, nil, [])

      assert Repo.reload!(c.copy).state == :withdrawn
      assert %Agreement{withdrawn_at: %DateTime{}} = agreement(c)

      assert [%{details: details}] = Enum.take(deploy_events(:allowed), -1)

      assert Map.take(details, ["copies_withdrawn", "copies_skipped"]) == %{
               "copies_withdrawn" => [c.copy.id]
             }
    end

    test "has its object deleted by the poller's pass when the deployment could not", c do
      stub(ClusterMock, :deployment_spec, fn _name -> {:error, :unreachable} end)
      assert {:ok, %Deployment{}} = deploy(c, nil, [])
      assert Repo.reload!(c.copy).state == :withdrawn

      expect(ClusterMock, :deployment_spec, fn _name -> {:ok, %{"deployment" => c.copy.id}} end)

      expect(ClusterMock, :delete_deployment, fn name ->
        assert name == c.copy.object
        :ok
      end)

      objects = %{c.copy.object => %{"spec" => %{"deployment" => c.copy.id}}}
      assert %{objects: [deleted]} = Deployments.settle_teardowns(objects)
      assert deleted == c.copy.object
    end

    test "keeps the object a newer copy of its service holds", c do
      stub(ClusterMock, :deployment_spec, fn _name -> {:error, :not_found} end)
      assert {:ok, %Deployment{}} = deploy(c, nil, [])
      assert {:ok, %Deployment{}} = deploy(c)
      assert [%Deployment{object: object} = newer] = copies(c)
      assert {object, newer.id != c.copy.id} == {c.copy.object, true}

      # The newer copy is decided and its object not written yet: the object, and a listing made
      # before, still name the one withdrawn.
      stub(ClusterMock, :deployment_spec, fn _name -> {:ok, %{"deployment" => c.copy.id}} end)
      expect(ClusterMock, :delete_deployment, 0, fn _name -> :ok end)
      objects = %{object => %{"spec" => %{"deployment" => c.copy.id}}}
      assert Deployments.settle_teardowns(objects) == %{objects: [], bindings: 0}
    end

    test "goes with its agreement when the preview is removed", c do
      stub(Ehos.Environments.ClusterMock, :delete_environment, fn _name -> :ok end)
      stub(ClusterMock, :deployment_objects, fn -> {:ok, %{}} end)

      assert {:ok, _removed} = EnvironmentLifecycle.remove(c.admin, c.preview, c.preview.name)

      assert {Repo.reload!(c.copy).state, agreement(c)} == {:withdrawn, nil}
    end
  end

  describe "a copy afterwards" do
    test "keeps its origin when a secret of the service rotates it", c do
      own =
        Repo.one!(
          from e in Environment,
            where: e.application_id == ^c.service_app.id and is_nil(e.removed_at)
        )

      for environment <- [own, c.production] do
        {:ok, _secret} =
          Deployments.set_secret(
            c.admin,
            c.service,
            {:environment, environment.name},
            "api_key",
            "a"
          )
      end

      _secret = service_in_production(c, [], %{"secrets" => [%{"name" => "api_key"}]})
      :ok = entry_set(c)

      {:ok, _secret} =
        Deployments.set_secret(c.admin, c.service, {:template, c.template.name}, "api_key", "a")

      assert {:ok, _deployed} = deploy(c)
      assert [copy] = copies(c)

      {:ok, _secret} =
        Deployments.set_secret(c.admin, c.service, {:template, c.template.name}, "api_key", "b")

      assert [rotated | _copy] = copies(c)
      assert rotated.id != copy.id

      assert {rotated.from_template_id, rotated.deployed_by_id} ==
               {c.template.id, c.deployer.person.id}
    end
  end

  test "a refusal for a copy's secret names the service" do
    assert Refusal.sentence(
             "secret_unresolved",
             %{"secrets" => ["api_key"], "service" => "invoice-pdf"},
             %{"application" => "office", "environment" => "try-1"}
           ) ==
             "the utility service invoice-pdf, which try-1 gets a copy of, has no value there for " <>
               "api_key"
  end

  defp agree(c, hosts \\ ["api.office.example.org:443"]),
    do: TemplateEntries.agree_service_entry(c.owner, c.caller, c.template.name, c.service, hosts)

  # The entries the last deployment allowed skipped, as its record names them.
  defp skipped do
    [%{details: details}] = Enum.take(deploy_events(:allowed), -1)
    Map.get(details, "copies_skipped")
  end

  defp withdrawn_copies(c),
    do:
      Repo.all(
        from d in Deployment,
          where:
            d.application_id == ^c.service_app.id and d.environment_id == ^c.preview.id and
              d.state == :withdrawn
      )

  defp holding(c),
    do:
      Enum.filter(
        Agreements.holding(),
        &(&1.environment_id == c.preview.id and &1.application_id == c.caller_app.id)
      )

  # A pipeline of the caller, acting for the administrator.
  defp pipeline(c) do
    {:ok, trust} =
      DeploymentIdentities.trust(c.admin, c.caller, %{
        "repository" => "acme/office",
        "repository_owner_id" => 101,
        "repository_id" => System.unique_integer([:positive]),
        "refs" => ["refs/pull/*/merge"]
      })

    identity = %{
      Repo.get!(DeploymentIdentity, trust.id)
      | on_behalf_of: c.admin.person
    }

    Scope.deployment_identity(identity, c.admin.person)
  end
end
