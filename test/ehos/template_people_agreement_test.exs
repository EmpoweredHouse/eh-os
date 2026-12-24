defmodule Ehos.TemplatePeopleAgreementTest do
  # D-161, rules 6 and 7: when a person puts in force, in an ephemeral environment made from a
  # template, a version that asks to read the people, the environment gets the template's standing
  # agreement for its application, unless its setter lost ehos.people.manage or an agreement of the
  # application there was withdrawn; it permits a read only while a person's deployment is active.
  use Ehos.DataCase, async: true, group: :ledger_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.DeploymentIdentities
  alias Ehos.DeploymentIdentities.DeploymentIdentity
  alias Ehos.Deployments
  alias Ehos.Deployments.ClusterMock
  alias Ehos.Deployments.Deployment
  alias Ehos.EnvironmentLifecycle
  alias Ehos.Environments
  alias Ehos.Environments.Templates
  alias Ehos.People.{Agreement, Agreements, Parts}
  alias Ehos.RoleBindings
  alias Ehos.TemplateEntries
  alias Ehos.Workloads

  @moduletag evidence: "D-161"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @later "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    {:ok, version, _outcome} = Applications.submit_manifest(admin, manifest(true))

    {:ok, template} =
      Templates.create(admin, %{"name" => "previews-#{System.unique_integer([:positive])}"})

    {:ok, _} =
      Ehos.Resources.bind_template(admin, template, resource_fixture(serves: :non_production))

    # A people manager, who sets the template's standing agreement.
    setter = person_fixture()
    bind_role(setter, "ehos.administrator")

    {:ok, _standing} =
      TemplateEntries.agree_people(Scope.for_person(setter), "ledger", template.name)

    Environments.ClusterMock
    |> stub(:environment_status, fn _name -> {:error, :not_found} end)
    |> stub(:apply_environment, fn _environment -> :ok end)

    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)

    %{
      admin: admin,
      application_id: version.application_id,
      template: template,
      setter: setter
    }
  end

  # An ehos.manifest/v3 of ledger, asking to read the people when `people?`.
  # What needs.people asks: true for `read`, false for nothing, or the parts of ehos.yaml/v9.
  defp manifest(%{} = parts) do
    true
    |> manifest()
    |> Jason.decode!()
    |> Map.merge(%{"schema" => "ehos.manifest/v11", "ehos_yaml" => "ehos.yaml/v9"})
    |> put_in(["needs", "people"], parts)
    |> Jason.encode!()
  end

  defp manifest(people?) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> Map.merge(%{"schema" => "ehos.manifest/v3", "ehos_yaml" => "ehos.yaml/v3"})
    |> then(&if(people?, do: put_in(&1, ["needs", "people"], "read"), else: &1))
    |> Jason.encode!()
  end

  defp ephemeral(c, attrs \\ %{}) do
    {:ok, environment} =
      EnvironmentLifecycle.create_ephemeral(
        c.admin,
        Map.merge(
          %{
            "name" => "try-#{System.unique_integer([:positive])}",
            "application" => "ledger",
            "template" => c.template.name
          },
          attrs
        )
      )

    environment
  end

  defp deploy(scope, environment, people, image \\ @image) do
    {:ok, deployment} =
      Deployments.deploy(
        scope,
        environment,
        image,
        manifest(people),
        credential(scope, "EmpoweredHouse/ledger")
      )

    deployment
  end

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

  # A pipeline of ledger, acting for the administrator.
  defp pipeline(c) do
    {:ok, trust} =
      DeploymentIdentities.trust(c.admin, "ledger", %{
        "repository" => "EmpoweredHouse/ledger",
        "repository_owner_id" => 101,
        "repository_id" => System.unique_integer([:positive]),
        "refs" => ["refs/pull/*/merge"]
      })

    identity = %{Repo.get!(DeploymentIdentity, trust.id) | on_behalf_of: c.admin.person}
    Scope.deployment_identity(identity, c.admin.person)
  end

  # The operator's status for a deployment, available and running its digest: the poller makes it
  # active, and the one before it superseded.
  defp activate(deployment) do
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
              %{"type" => "Progressing", "status" => "True", "reason" => "Done", "message" => "."}
            ]
          }
        }
      },
      pending_after: 30_000
    )
  end

  defp agreements(environment),
    do:
      Repo.all(
        from g in Agreement,
          where: g.environment_id == ^environment.id,
          select: {g.agreed_by_id, g.from_template_id, g.withdrawn_at}
      )

  defp given(environment),
    do:
      Repo.all(
        from e in Event,
          where: e.action == "people.agree_from_template" and e.environment_id == ^environment.id,
          select: {e.outcome, e.reason, e.actor_id, e.subject_id, e.details}
      )

  defp details(c, environment),
    do: %{
      "application" => "ledger",
      "environment" => environment.name,
      "template" => c.template.name,
      "template_id" => c.template.id,
      "set_by" => c.setter.id,
      "list" => "company",
      "capabilities" => nil
    }

  describe "a version that asks to read the people, put in force by a person" do
    test "gets the template's agreement, agreed by its setter, and reads once it is active", c do
      environment = ephemeral(c)
      deployment = deploy(c.admin, environment, true)

      assert agreements(environment) == [{c.setter.id, c.template.id, nil}]
      workload = Workloads.get(c.application_id, environment.id)

      assert given(environment) == [
               {:allowed, nil, c.admin.person.id, workload.id, details(c, environment)}
             ]

      refute Agreements.reading?(c.application_id, environment.id)
      activate(deployment)
      assert Agreements.reading?(c.application_id, environment.id)
    end

    test "gets nothing before a version asks, and nothing again later", c do
      environment = ephemeral(c)
      deploy(c.admin, environment, false)

      assert agreements(environment) == []
      assert given(environment) == []

      deploy(c.admin, environment, true)
      deploy(c.admin, environment, true, @later)

      assert agreements(environment) == [{c.setter.id, c.template.id, nil}]
      assert [{:allowed, nil, _actor, _workload, _details}] = given(environment)
    end

    test "gets nothing when the setter no longer manages people, and the refusal is recorded",
         c do
      [binding] =
        Repo.all(
          from b in RoleBinding,
            where: b.principal_id == ^c.setter.id and b.role == "ehos.administrator"
        )

      {:ok, _} = RoleBindings.unbind(c.admin, binding.id)
      environment = ephemeral(c)
      deploy(c.admin, environment, true)

      assert agreements(environment) == []

      assert given(environment) == [
               {:refused, "setter_lost_authority", c.admin.person.id, nil,
                details(c, environment)}
             ]
    end

    test "gets nothing in an environment made without its template's entries", c do
      environment = ephemeral(c, %{"template_entries" => false})
      deploy(c.admin, environment, true)

      assert agreements(environment) == []
      assert given(environment) == []
    end
  end

  # D-259: an environment gets both parts of the template's agreement, also when they are wider
  # than what its deployment asks, which bounds what holds.
  @tag evidence: "D-259"
  test "a version that asks in parts gets the parts of the template, held to what it asks", c do
    parts = %{"list" => "company", "capabilities" => "check"}
    {:ok, _} = TemplateEntries.agree_people(c.admin, "ledger", c.template.name, parts)

    environment = ephemeral(c)
    activate(deploy(c.admin, environment, %{"list" => "application"}))

    assert [%Agreement{list: :company, checks_capabilities: true, agreed_by_id: by}] =
             Repo.all(from g in Agreement, where: g.environment_id == ^environment.id)

    assert by == c.admin.person.id

    assert [{:allowed, nil, _actor, _workload, %{"list" => "company", "capabilities" => "check"}}] =
             given(environment)

    assert %Parts{list: :application, checks_capabilities: false} =
             Agreements.holding(c.application_id, environment.id)

    refute Agreements.reading?(c.application_id, environment.id)
  end

  describe "a pipeline" do
    test "putting the version in force gives nothing; a person's deployment then does", c do
      environment = ephemeral(c)
      deploy(pipeline(c), environment, true)

      assert agreements(environment) == []
      assert given(environment) == []

      deploy(c.admin, environment, true, @later)
      assert agreements(environment) == [{c.setter.id, c.template.id, nil}]
    end

    test "deployment active stops the reads through the template's agreement, until a person's is",
         c do
      environment = ephemeral(c)
      activate(deploy(c.admin, environment, true))
      assert Agreements.reading?(c.application_id, environment.id)

      activate(deploy(pipeline(c), environment, true, @later))
      refute Agreements.reading?(c.application_id, environment.id)

      activate(deploy(c.admin, environment, true))
      assert Agreements.reading?(c.application_id, environment.id)
    end

    test "deployment on its way stops the reads through the template's agreement already", c do
      environment = ephemeral(c)
      activate(deploy(c.admin, environment, true))

      # Its pods start as the same workload while the person's deployment is still the active one.
      _rolling = deploy(pipeline(c), environment, true, @later)
      refute Agreements.reading?(c.application_id, environment.id)
    end

    test "deployment that failed after the active one stops the reads until a person's is active",
         c do
      environment = ephemeral(c)
      activate(deploy(c.admin, environment, true))

      # The operator puts the active one back, and takes the failed one's pods down after.
      failed = deploy(pipeline(c), environment, true, @later)
      Repo.update_all(from(d in Deployment, where: d.id == ^failed.id), set: [state: :failed])
      refute Agreements.reading?(c.application_id, environment.id)

      activate(deploy(c.admin, environment, true))
      assert Agreements.reading?(c.application_id, environment.id)
    end

    test "deployment active leaves a people manager's own agreement reading", c do
      environment = ephemeral(c, %{"template_entries" => false})
      activate(deploy(c.admin, environment, true))
      {:ok, _} = Agreements.agree(c.admin, c.application_id, environment.id)

      activate(deploy(pipeline(c), environment, true, @later))
      assert Agreements.reading?(c.application_id, environment.id)
    end
  end

  describe "a people manager agreeing by hand" do
    test "over the template's agreement makes it their own, which a pipeline does not stop", c do
      environment = ephemeral(c)
      activate(deploy(c.admin, environment, true))

      {:ok, agreement} = Agreements.agree(c.admin, c.application_id, environment.id)
      assert {agreement.agreed_by_id, agreement.from_template_id} == {c.admin.person.id, nil}
      assert agreements(environment) == [{c.admin.person.id, nil, nil}]

      activate(deploy(pipeline(c), environment, true, @later))
      assert Agreements.reading?(c.application_id, environment.id)
    end

    # As an ehosctl older than the parts asks it.
    @tag evidence: "D-259"
    test "with no part named keeps the parts the template gave", c do
      narrower = %{"list" => "application"}
      {:ok, _} = TemplateEntries.agree_people(c.admin, "ledger", c.template.name, narrower)
      environment = ephemeral(c)
      activate(deploy(c.admin, environment, true))

      {:ok, agreement} = Agreements.agree(c.admin, c.application_id, environment.id)

      assert {agreement.from_template_id, agreement.list, agreement.checks_capabilities} ==
               {nil, :application, false}

      refute Agreements.reading?(c.application_id, environment.id)
    end

    @tag evidence: "D-259"
    test "with no part named is refused where the template gave more than is asked", c do
      environment = ephemeral(c)
      activate(deploy(c.admin, environment, %{"list" => "application"}))
      assert [{_by, template_id, _at}] = agreements(environment)

      assert Agreements.agree(c.admin, c.application_id, environment.id) ==
               {:error, :wider_than_asked}

      # Still the template's, so a pipeline's version that asks for everyone reads nobody by it.
      assert [{_by, ^template_id, _at}] = agreements(environment)
      assert template_id == c.template.id
    end
  end

  describe "after a withdrawal" do
    test "of the template's agreement, a later deployment by a person does not give it again",
         c do
      environment = ephemeral(c)
      deploy(c.admin, environment, true)
      {:ok, _} = Agreements.withdraw(c.admin, c.application_id, environment.id)

      deploy(c.admin, environment, true, @later)

      assert [{by, template_id, %DateTime{}}] = agreements(environment)
      assert {by, template_id} == {c.setter.id, c.template.id}
      assert [{:allowed, nil, _actor, _workload, _details}] = given(environment)
      refute Agreements.reading?(c.application_id, environment.id)
    end

    test "of one given by hand, a later deployment by a person does not give the template's", c do
      environment = ephemeral(c)
      deploy(pipeline(c), environment, true)
      {:ok, _} = Agreements.agree(c.admin, c.application_id, environment.id)
      {:ok, _} = Agreements.withdraw(c.admin, c.application_id, environment.id)

      deploy(c.admin, environment, true, @later)

      assert [{by, nil, %DateTime{}}] = agreements(environment)
      assert by == c.admin.person.id
      assert given(environment) == []
    end
  end
end
