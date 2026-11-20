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

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Services.{Agreement, Agreements}
  alias Ehos.TemplateEntries

  @moduletag evidence: "D-188"

  @image "ghcr.io/acme/office@sha256:" <> String.duplicate("b", 64)
  @hosts [%{"host" => "api.office.example.org", "port" => 443}]

  setup do
    stub_openbao()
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
        caller_manifest(c.caller, services || [c.service])
      )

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

      # The record of the application's deployment names the copy.
      assert [%{details: %{"copies" => [service]}}] = Enum.take(deploy_events(:allowed), -1)
      assert service == c.service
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

      assert [%{address: %{entry: "http", port: 8080}}] =
               Enum.filter(
                 Agreements.holding(),
                 &(&1.environment_id == c.preview.id and &1.application_id == c.caller_app.id)
               )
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
    end

    test "when its setter no longer may deploy the service", c do
      :ok = entry_set(c)
      Repo.delete_all(where(Ehos.Authority.RoleBinding, principal_id: ^c.deployer.person.id))

      assert {:ok, %Deployment{}} = deploy(c)
      assert {copies(c), agreement(c)} == {[], nil}
    end

    test "when the service names a host the application's side did not agree to", c do
      _hosts = service_in_production(c, @hosts)
      :ok = entry_set(c)

      assert {:ok, %Deployment{}} = deploy(c)
      assert {copies(c), agreement(c)} == {[], nil}

      {:ok, _listed} =
        TemplateEntries.agree_service_entry(c.owner, c.caller, c.template.name, c.service, [
          "api.office.example.org:443"
        ])

      assert {:ok, %Deployment{}} = deploy(c)
      assert [%Deployment{}] = copies(c)

      assert %Agreement{application_hosts: ["api.office.example.org:443"]} = agreement(c)
    end

    test "when the environment was made without its template's entries", c do
      :ok = entry_set(c)

      {:ok, bare} =
        Ehos.EnvironmentLifecycle.create_ephemeral(c.admin, %{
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
          from e in Ehos.Environments.Environment,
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

  # A pipeline of the caller, acting for the administrator.
  defp pipeline(c) do
    {:ok, trust} =
      Ehos.DeploymentIdentities.trust(c.admin, c.caller, %{
        "repository" => "acme/office",
        "repository_owner_id" => 101,
        "repository_id" => System.unique_integer([:positive]),
        "refs" => ["refs/pull/*/merge"]
      })

    identity = %{
      Repo.get!(Ehos.DeploymentIdentities.DeploymentIdentity, trust.id)
      | on_behalf_of: c.admin.person
    }

    Scope.deployment_identity(identity, c.admin.person)
  end
end
