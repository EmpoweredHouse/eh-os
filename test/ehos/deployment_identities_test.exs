defmodule Ehos.DeploymentIdentitiesTest do
  # An application's trusts of GitHub repositories, each its deployment identity (D-110, #530):
  # who may set, see and remove them, what a trust accepts, and what the audit record keeps.
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Authority.Principal
  alias Ehos.DeploymentIdentities
  alias Ehos.DeploymentIdentities.DeploymentIdentity
  alias Ehos.Principals
  alias Ehos.RoleBindings

  @moduletag evidence: "D-110"

  @trust %{
    "repository" => "EmpoweredHouse/ledger",
    "repository_owner_id" => 101,
    "repository_id" => 2002,
    "refs" => ["refs/pull/*/merge", "refs/heads/main"]
  }

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    application = Repo.get!(Application, version.application_id)

    %{
      admin: Scope.for_person(administrator),
      application: application,
      name: application.name
    }
  end

  defp person_with(roles, application) do
    person = person_fixture()
    for role <- roles, do: bind_role(person, role, {:application, application.id})
    Scope.for_person(person)
  end

  defp rows(action), do: Repo.all(from e in Event, where: e.action == ^action, order_by: e.id)

  describe "trusting a repository" do
    test "an application's administrator trusts a repository, which becomes a principal of its own",
         %{application: application, name: name} do
      scope = person_with(["ehos.application_administrator"], application)

      assert {:ok, %DeploymentIdentity{} = trust} =
               DeploymentIdentities.trust(scope, name, @trust)

      assert trust.application_id == application.id
      assert trust.repository_id == 2002
      assert trust.refs == ["refs/pull/*/merge", "refs/heads/main"]
      assert trust.environments == []
      refute trust.ref_protected
      assert trust.created_by_id == scope.person.id
      assert %Principal{kind: :deployment_identity} = Repo.get!(Principal, trust.id)

      assert [row] = rows("deployment_identity.trust")
      assert row.outcome == :allowed
      assert row.actor_id == scope.person.id
      assert row.subject_id == trust.id
      assert row.application_id == application.id
      assert row.details["repository"] == "EmpoweredHouse/ledger"
      assert row.details["repository_id"] == 2002
      assert row.details["refs"] == ["refs/pull/*/merge", "refs/heads/main"]
    end

    test "a developer who may only deploy cannot trust a repository, and the refusal is recorded",
         %{application: application, name: name} do
      scope = person_with(["ehos.platform_operator"], application)

      assert DeploymentIdentities.trust(scope, name, @trust) == {:error, :forbidden}
      assert Repo.aggregate(DeploymentIdentity, :count) == 0

      assert [row] = rows("deployment_identity.trust")
      assert row.outcome == :refused
      assert row.reason == "missing_capability"
      assert row.capability == "ehos.role_binding.manage"
    end

    test "both capabilities are needed at the application itself", %{
      application: application,
      name: name
    } do
      environment = environment_fixture(%{type: "production"})
      administrator_of_one_environment = person_fixture()

      bind_role(
        administrator_of_one_environment,
        "ehos.application_administrator",
        {:application, application.id, environment.id}
      )

      assert DeploymentIdentities.trust(
               Scope.for_person(administrator_of_one_environment),
               name,
               @trust
             ) == {:error, :forbidden}
    end

    test "nobody but a person sets a trust", %{name: name} do
      assert DeploymentIdentities.trust(Scope.release(), name, @trust) == {:error, :forbidden}
      assert DeploymentIdentities.trust(nil, name, @trust) == {:error, :forbidden}
    end

    test "an unknown application is told apart only to someone who could see it", %{admin: admin} do
      assert DeploymentIdentities.trust(admin, "nothing", @trust) == {:error, :not_found}

      stranger = Scope.for_person(person_fixture())
      assert DeploymentIdentities.trust(stranger, "nothing", @trust) == {:error, :forbidden}
    end

    test "a repository is trusted once per application while the trust holds", %{
      admin: admin,
      name: name
    } do
      assert {:ok, first} = DeploymentIdentities.trust(admin, name, @trust)

      assert {:error, %Ecto.Changeset{} = changeset} =
               DeploymentIdentities.trust(admin, name, %{@trust | "refs" => ["refs/heads/x"]})

      assert %{repository_id: ["is already trusted for this application"]} = errors_on(changeset)

      assert {:ok, _} = DeploymentIdentities.untrust(admin, name, first.id)
      assert {:ok, second} = DeploymentIdentities.trust(admin, name, @trust)
      assert second.id != first.id
    end

    test "a refused trust leaves no principal behind", %{admin: admin, name: name} do
      before = Repo.aggregate(Principal, :count)
      assert {:error, %Ecto.Changeset{}} = DeploymentIdentities.trust(admin, name, %{})
      assert Repo.aggregate(Principal, :count) == before
      assert [%Event{outcome: :refused, reason: "invalid"}] = rows("deployment_identity.trust")
    end

    test "what a trust names is held to GitHub's rules", %{admin: admin, name: name} do
      cases = [
        {%{"repository" => "not a repository"}, :repository},
        {%{"repository" => "owner/name/extra"}, :repository},
        {%{"repository_owner_id" => 0}, :repository_owner_id},
        {%{"repository_id" => -1}, :repository_id},
        {%{"refs" => []}, :refs},
        {%{"refs" => ["main"]}, :refs},
        {%{"refs" => ["refs/heads/a..b"]}, :refs},
        {%{"refs" => ["refs/heads/ma*n"]}, :refs},
        {%{"refs" => ["refs/heads/a b"]}, :refs},
        {%{"refs" => ["refs//heads"]}, :refs},
        {%{"refs" => Enum.map(1..21, &"refs/heads/#{&1}")}, :refs},
        {%{"environments" => ["pre\nview"]}, :environments},
        {%{"environments" => [String.duplicate("e", 256)]}, :environments},
        {%{"workflow" => "deploy.yml"}, :workflow},
        {%{"workflow" => ".github/workflows/../x.yml"}, :workflow},
        {%{"workflow" => ".github/workflows/#{String.duplicate("w", 300)}.yml"}, :workflow},
        {%{"refs" => [nil]}, :refs},
        {%{"refs" => [String.duplicate("\u0301", 128) |> then(&"refs/heads/a#{&1}")]}, :refs},
        {%{"refs" => ["refs/heads/a\u202Eb"]}, :refs},
        # The namespace is named, so a warning can see a trust accepts pull requests or tags.
        {%{"refs" => ["refs/*/*"]}, :refs},
        {%{"refs" => ["refs/*/*/merge"]}, :refs},
        {%{"environments" => [nil]}, :environments},
        {%{"environments" => ["pre\u0085view"]}, :environments},
        {%{"environments" => ["pre\u200Fview"]}, :environments},
        {%{"environments" => ["prod\u2028staging"]}, :environments},
        {%{"refs" => ["refs/heads/a\u2029b"]}, :refs},
        # D-220: a character a font may draw as nothing would let one name read as another.
        {%{"refs" => ["refs/heads/main\uFE00"]}, :refs},
        {%{"environments" => ["prod\u3164"]}, :environments},
        {%{"repository_id" => 9_223_372_036_854_775_808}, :repository_id},
        {%{"repository_owner_id" => 99_999_999_999_999_999_999}, :repository_owner_id}
      ]

      for {changed, field} <- cases do
        assert {:error, %Ecto.Changeset{} = changeset} =
                 DeploymentIdentities.trust(admin, name, Map.merge(@trust, changed))

        assert Map.has_key?(errors_on(changeset), field), "#{inspect(changed)} was accepted"
      end
    end

    test "environments, a protected ref and a workflow narrow a trust and are kept", %{
      admin: admin,
      name: name
    } do
      attrs =
        Map.merge(@trust, %{
          "refs" => [" refs/heads/release/* ", "refs/heads/release/*", ""],
          "environments" => ["preview"],
          "ref_protected" => true,
          "workflow" => ".github/workflows/preview.yml"
        })

      assert {:ok, trust} = DeploymentIdentities.trust(admin, name, attrs)
      assert trust.refs == ["refs/heads/release/*"]
      assert trust.environments == ["preview"]
      assert trust.ref_protected
      assert trust.workflow == ".github/workflows/preview.yml"
    end
  end

  describe "what a trust is given" do
    test "a null where a default fits means the default", %{admin: admin, name: name} do
      attrs = Map.merge(@trust, %{"environments" => nil, "ref_protected" => nil})
      assert {:ok, trust} = DeploymentIdentities.trust(admin, name, attrs)
      assert trust.environments == []
      refute trust.ref_protected
    end

    test "an environment is named once whatever its case, as GitHub compares them", %{
      admin: admin,
      name: name
    } do
      attrs = Map.put(@trust, "environments", ["Preview", "preview", "PREVIEW", "staging"])
      assert {:ok, trust} = DeploymentIdentities.trust(admin, name, attrs)
      assert trust.environments == ["Preview", "staging"]
    end

    test "an application has at most 50 trusts in force, refused past them and recorded", %{
      admin: admin,
      name: name
    } do
      for id <- 1..50 do
        assert {:ok, _} =
                 DeploymentIdentities.trust(admin, name, %{@trust | "repository_id" => id})
      end

      assert DeploymentIdentities.trust(admin, name, %{@trust | "repository_id" => 51}) ==
               {:error, :too_many_trusts}

      assert [%Event{reason: "too_many_trusts"}] =
               Enum.filter(rows("deployment_identity.trust"), &(&1.outcome == :refused))

      {:ok, [first | _]} = DeploymentIdentities.list(admin, name)
      {:ok, _} = DeploymentIdentities.untrust(admin, name, first.id)
      assert {:ok, _} = DeploymentIdentities.trust(admin, name, %{@trust | "repository_id" => 51})
    end
  end

  describe "a trust's warnings" do
    test "a trust that accepts pull requests, or tags that need no protection, is warned of" do
      assert DeploymentIdentity.warnings(%DeploymentIdentity{
               refs: ["refs/pull/*/merge", "refs/tags/*"],
               ref_protected: false
             }) == [:pull_requests, :tags, :branches]

      assert DeploymentIdentity.warnings(%DeploymentIdentity{
               refs: ["refs/tags/*"],
               ref_protected: true
             }) == []

      assert DeploymentIdentity.warnings(%DeploymentIdentity{
               refs: ["refs/heads/main"],
               ref_protected: false
             }) == []
    end

    # D-121: a branch beside pull requests, unprotected, is an unpinned way in for their authors.
    test "a trust that accepts pull requests and an unprotected branch is warned of" do
      assert DeploymentIdentity.warnings(%DeploymentIdentity{
               refs: ["refs/pull/*/merge", "refs/heads/main"],
               ref_protected: false
             }) == [:pull_requests, :branches]

      assert DeploymentIdentity.warnings(%DeploymentIdentity{
               refs: ["refs/pull/*/merge", "refs/heads/main"],
               ref_protected: true
             }) == [:pull_requests]
    end
  end

  describe "removing a trust" do
    test "removing a trust keeps its row and its principal, and is recorded", %{
      admin: admin,
      name: name,
      application: application
    } do
      {:ok, trust} = DeploymentIdentities.trust(admin, name, @trust)

      assert {:ok, removed} = DeploymentIdentities.untrust(admin, name, trust.id)
      assert removed.removed_by_id == admin.person.id
      assert %DateTime{} = removed.removed_at
      assert Repo.get!(Principal, trust.id)

      assert [row] = rows("deployment_identity.untrust")
      assert row.outcome == :allowed
      assert row.subject_id == trust.id
      assert row.application_id == application.id

      assert DeploymentIdentities.untrust(admin, name, trust.id) == {:error, :not_found}
    end

    test "a trust is removed only through its own application", %{admin: admin, name: name} do
      {:ok, trust} = DeploymentIdentities.trust(admin, name, @trust)
      other = submit_manifest!(admin.person, rename_manifest(manifest_fixture(), "other4"))
      other = Repo.get!(Application, other.application_id)

      assert DeploymentIdentities.untrust(admin, other.name, trust.id) == {:error, :not_found}
      assert DeploymentIdentities.untrust(admin, name, "not-an-id") == {:error, :not_found}
      assert is_nil(Repo.get!(DeploymentIdentity, trust.id).removed_at)
    end

    test "a developer cannot remove a trust", %{
      admin: admin,
      name: name,
      application: application
    } do
      {:ok, trust} = DeploymentIdentities.trust(admin, name, @trust)
      developer = person_with(["ehos.platform_operator"], application)

      assert DeploymentIdentities.untrust(developer, name, trust.id) == {:error, :forbidden}
      assert is_nil(Repo.get!(DeploymentIdentity, trust.id).removed_at)
      assert [%Event{outcome: :refused}] = rows("deployment_identity.untrust")
    end
  end

  describe "an application's trusts" do
    test "whoever may deploy the application sees its trusts in force, newest first", %{
      admin: admin,
      name: name,
      application: application
    } do
      {:ok, first} = DeploymentIdentities.trust(admin, name, @trust)
      {:ok, second} = DeploymentIdentities.trust(admin, name, %{@trust | "repository_id" => 3003})
      {:ok, _} = DeploymentIdentities.untrust(admin, name, first.id)

      developer = person_with(["ehos.platform_operator"], application)
      assert {:ok, [listed]} = DeploymentIdentities.list(developer, name)
      assert listed.id == second.id

      assert {:ok, all} = DeploymentIdentities.list(developer, name, removed: true)
      assert Enum.map(all, & &1.id) |> Enum.sort() == Enum.sort([first.id, second.id])
    end

    test "the removed ones listed are the newest hundred", %{
      admin: admin,
      name: name,
      application: app
    } do
      now = DateTime.utc_now(:second)

      for n <- 1..101 do
        principal = Repo.insert!(%Principal{kind: :deployment_identity})

        Repo.insert!(%DeploymentIdentity{
          id: principal.id,
          application_id: app.id,
          repository_owner_id: 1,
          repository_id: n,
          repository: "o/r",
          refs: ["refs/heads/main"],
          created_by_id: admin.person.id,
          removed_by_id: admin.person.id,
          removed_at: now,
          inserted_at: DateTime.add(now, -n, :second)
        })
      end

      assert {:ok, listed} = DeploymentIdentities.list(admin, name, removed: true)
      assert length(listed) == 100
      refute Enum.any?(listed, &(&1.repository_id == 101))
    end

    test "someone with no role on the application is refused, recorded", %{name: name} do
      stranger = Scope.for_person(person_fixture())
      assert DeploymentIdentities.list(stranger, name) == {:error, :forbidden}
      assert [%Event{outcome: :refused}] = rows("deployment_identity.read")
    end
  end

  describe "the principal" do
    test "no role can be bound to a deployment identity", %{admin: admin, name: name} do
      {:ok, trust} = DeploymentIdentities.trust(admin, name, @trust)

      assert RoleBindings.bind(admin, trust.id, "ehos.platform_operator", :platform) ==
               {:error, :unknown_principal}
    end

    test "it is shown by its repository and its application", %{admin: admin, name: name} do
      {:ok, trust} = DeploymentIdentities.trust(admin, name, @trust)

      assert %{
               kind: :deployment_identity,
               label: "GitHub Actions in EmpoweredHouse/ledger for " <> ^name
             } = Principals.labels([trust.id])[trust.id]
    end
  end
end
