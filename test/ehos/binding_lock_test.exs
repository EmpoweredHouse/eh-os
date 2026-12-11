defmodule Ehos.BindingLockTest do
  # D-47, #553: deciding a promotion, deploying, setting and deleting a secret, issuing a
  # credential in the console and linking a GitHub account (D-222) each decide under
  # Ehos.Authority.lock_bindings(:shared), taken before any role binding is read, which a binding's
  # removal and a person's disabling take exclusively: each waits for one in flight and then sees
  # it, as sign-in does (EhosWeb.SignIn.BindingRaceTest).
  # Two transactions have to see each other, so this runs outside the sandbox (Ehos.Unboxed), and
  # removes what it made.
  use Ehos.DataCase, async: false

  import Ehos.OpenBao
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  import Ehos.Unboxed,
    only: [
      await_waiting_on_lock: 2,
      await_waiting_on_lock: 3,
      committed_person: 2,
      remove_application: 1,
      remove_environment: 1,
      remove_on_exit: 1
    ]

  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Credentials
  alias Ehos.DeploymentIdentities.{GitHubAccessToken, GitHubAccount, GitHubAccounts, GitHubApp}
  alias Ehos.DeploymentIdentities.{GitHubAppMock, GitHubMock}
  alias Ehos.Deployments
  alias Ehos.Deployments.{Cluster, ClusterMock, Deployment, Locks, Promotion}
  alias Ehos.Environments.Templates
  alias Ehos.Promotions
  alias Ehos.RoleBindings
  alias Ehos.Secrets

  @moduletag evidence: "D-47"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup {Ehos.Unboxed, :global_bindings_lock}
  setup :set_mox_global
  setup :verify_on_exit!

  setup do
    # Unique beyond this run: other worktrees' tests can share the database, and the cleanup
    # deletes by these names.
    suffix = binary_part(Ecto.UUID.generate(), 0, 8)
    name = "bound#{suffix}"
    staging = "bound-#{suffix}"
    production = "bound-prod-#{suffix}"
    document = manifest(name)

    stub_openbao()

    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)

    # An administrator left committed would be every later test's.
    people =
      remove_on_exit(fn _people ->
        Ehos.Unboxed.run(fn ->
          for {statement, param} <- [
                {"DELETE FROM secrets WHERE path LIKE $1", "environments/#{staging}/%"},
                {"DELETE FROM secret_deletions WHERE path LIKE $1", "environments/#{staging}/%"},
                {"DELETE FROM promotions WHERE application_id IN " <>
                   "(SELECT id FROM applications WHERE name = $1)", name}
              ],
              do: Repo.query!(statement, [param])
        end)

        # The application's own environment names it, so it goes first.
        remove_environment(staging)
        remove_environment(production)
        remove_application(name)

        Ehos.Unboxed.run(fn ->
          Repo.query!("DELETE FROM environment_templates WHERE name = $1", [staging])
        end)
      end)

    Ehos.Unboxed.run(fn ->
      administrator = committed_person(people, person_fixture())
      bind_role(administrator, "ehos.administrator")
      admin = Scope.for_person(administrator)

      {:ok, version, :created} = Applications.submit_manifest(admin, document)
      application = version.application

      # An ephemeral environment of the application, where its candidate runs, and production.
      {:ok, template} = Templates.create(admin, %{"name" => staging})

      staging =
        %{name: staging}
        |> environment_fixture()
        |> Ecto.Changeset.change(
          application_id: application.id,
          template_id: template.id,
          expires_at: DateTime.add(DateTime.utc_now(:second), 1, :day)
        )
        |> Repo.update!()

      production = environment_fixture(%{name: production, type: "production"})
      {:ok, _} = put_in_force(admin, version, staging)
      {:ok, _} = Deployments.set_secret(admin, name, {:environment, staging.name}, "key", "value")

      # Who decides, with each binding a decision rests on.
      person = committed_person(people, person_fixture())
      app = {:application, application.id}

      {:ok, administers} =
        RoleBindings.bind(admin, person.id, "ehos.application_administrator", app)

      {:ok, owns} = RoleBindings.bind(admin, person.id, "ehos.process_owner", app)

      {:ok, clerk} =
        RoleBindings.bind(admin, person.id, "#{name}.clerk", {
          :application,
          application.id,
          staging.id
        })

      candidate = candidate!(administrator, version, staging)
      promotion = promotion!(administrator, candidate, production)

      %{
        people: people,
        admin: admin,
        scope: Scope.for_person(person),
        name: name,
        document: document,
        staging: staging,
        production: production,
        application: application,
        candidate: candidate,
        promotion: promotion,
        administers: administers,
        owns: owns,
        clerk: clerk
      }
    end)
  end

  # A removal of `binding` in flight while `decide` runs: the decision waits for the bindings' lock
  # the removal holds, and sees the removal once it commits.
  defp raced(c, binding, decide) do
    holder =
      Ehos.Unboxed.hold(fn -> {:ok, _removed} = RoleBindings.unbind(c.admin, binding.id) end)

    {call, backend} = Ehos.Unboxed.async(decide)
    await_waiting_on_lock(call, backend)
    Ehos.Unboxed.commit(holder)
    Task.await(call)
  end

  test "an approval waits for the approver's binding being removed, and is refused", c do
    assert raced(c, c.owns, fn -> Promotions.approve(c.scope, c.promotion.id) end) ==
             {:error, :forbidden}

    assert Ehos.Unboxed.run(fn -> Repo.reload!(c.promotion).state end) == :requested
  end

  test "an approval waits for the requester's binding being removed, and is refused for them",
       c do
    requester =
      Ehos.Unboxed.run(fn ->
        requester = committed_person(c.people, person_fixture())
        app = {:application, c.application.id}

        {:ok, binding} =
          RoleBindings.bind(c.admin, requester.id, "ehos.application_administrator", app)

        c.promotion |> Ecto.Changeset.change(requested_by_id: requester.id) |> Repo.update!()
        %{person: requester, binding: binding}
      end)

    assert raced(c, requester.binding, fn -> Promotions.approve(c.scope, c.promotion.id) end) ==
             {:error, :requester_cannot_deploy}

    assert Ehos.Unboxed.run(fn -> Repo.reload!(c.promotion).state end) == :requested
  end

  test "a refusal waits for the approver's binding being removed, and is refused", c do
    assert raced(c, c.owns, fn -> Promotions.refuse(c.scope, c.promotion.id, "not yet") end) ==
             {:error, :forbidden}
  end

  test "a withdrawal by someone else who may deploy waits for their binding being removed", c do
    assert raced(c, c.administers, fn -> Promotions.withdraw(c.scope, c.promotion.id) end) ==
             {:error, :forbidden}
  end

  test "a request waits for the requester's binding being removed, and is refused", c do
    assert raced(c, c.administers, fn ->
             Promotions.request(c.scope, c.name, c.candidate.id, c.production.name)
           end) == {:error, :forbidden}
  end

  # #2258: a request reads which waiting promotion is still as asked under the lock a stalled
  # rollout's failure takes, which can put an older assistant document back in force, so the
  # production it reads does not move before it commits.
  @tag evidence: "#2258"
  test "a request waits for the lock on production's object that a stalled rollout's failure takes",
       c do
    object = Cluster.name(c.name, c.production.name)
    # The object's lock alone, as a stalled rollout's failure takes it.
    holder = Ehos.Unboxed.hold(fn -> Locks.locked(object) end)

    {call, backend} =
      Ehos.Unboxed.async(fn ->
        Promotions.request(c.scope, c.name, c.candidate.id, c.production.name)
      end)

    # That lock, not the bindings' one another test on the same server may hold.
    await_waiting_on_lock(call, backend, {:advisory, Locks.key(object)})
    Ehos.Unboxed.commit(holder)

    assert Task.await(call) == {:error, {:already_requested, c.promotion.id}}
  end

  test "a deployment waits for the deployer's binding being removed, and is refused", c do
    assert raced(c, c.administers, fn ->
             Deployments.deploy(c.scope, c.staging, @image, c.document)
           end) == {:error, :forbidden}
  end

  test "a setting waits for the setter's binding being removed, and is refused", c do
    assert raced(c, c.administers, fn ->
             Deployments.set_secret(
               c.scope,
               c.name,
               {:environment, c.staging.name},
               "key",
               "another"
             )
           end) == {:error, :forbidden}

    # Recorded as the check before the decision records it.
    assert Ehos.Unboxed.run(fn ->
             Repo.one!(
               from e in Ehos.Audit.Event,
                 where:
                   e.action == "secret.set" and e.outcome == :refused and
                     e.actor_id == ^c.scope.person.id,
                 select: e.reason
             )
           end) == "missing_capability"
  end

  test "a deletion waits for the deleter's binding being removed, and is refused", c do
    assert raced(c, c.administers, fn ->
             Deployments.delete_secret(c.scope, c.name, {:environment, c.staging.name}, "key")
           end) == {:error, :forbidden}

    assert Ehos.Unboxed.run(fn ->
             Repo.exists?(from s in Secrets.Secret, where: s.name == "key")
           end)
  end

  test "a credential for EHOS's API waits for its holder being disabled, and is not issued", c do
    holder =
      Ehos.Unboxed.hold(fn ->
        {:ok, _disabled} = Ehos.Accounts.disable_person(c.admin, c.scope.person)
      end)

    {call, backend} = Ehos.Unboxed.async(fn -> Credentials.issue(c.scope, :ehos) end)
    await_waiting_on_lock(call, backend)
    Ehos.Unboxed.commit(holder)
    assert Task.await(call) == {:error, :forbidden}
  end

  @tag evidence: "D-222"
  test "a GitHub account's link waits for its person being disabled, and is not made", c do
    app = %GitHubApp{client_id: "Iv23liRace0001", client_secret: "the-app-secret"}
    stub(GitHubAppMock, :app, fn -> app end)
    token = %GitHubAccessToken{value: "ghu_race"}
    github_id = System.unique_integer([:positive])

    GitHubMock
    |> stub(:exchange_code, fn "code", _verifier, _redirect_uri, ^app, _opts -> {:ok, token} end)
    |> stub(:user, fn ^token, _opts -> {:ok, %{id: github_id, login: "racer"}} end)
    |> stub(:revoke_grant, fn ^token, ^app, _opts -> :ok end)

    {session, started} =
      Ehos.Unboxed.run(fn ->
        session = Ehos.Accounts.generate_person_session_token(c.scope.person)
        {console, _inserted_at} = Ehos.Accounts.get_person_by_session_token(session)
        {:ok, started} = GitHubAccounts.start(Scope.for_person(console), session: session)
        {session, started}
      end)

    holder =
      Ehos.Unboxed.hold(fn ->
        {:ok, _disabled} = Ehos.Accounts.disable_person(c.admin, c.scope.person)
      end)

    {call, backend} =
      Ehos.Unboxed.async(fn ->
        GitHubAccounts.finish(
          started.redirect.state,
          {:code, "code"},
          started.redirect.verifier,
          session
        )
      end)

    await_waiting_on_lock(call, backend)
    Ehos.Unboxed.commit(holder)
    assert Task.await(call) == {:error, :not_permitted, false}

    refute Ehos.Unboxed.run(fn ->
             Repo.exists?(from g in GitHubAccount, where: g.github_id == ^github_id)
           end)
  end

  test "a credential waits for the holder's binding being removed, and is not issued", c do
    audience = {:application, c.application.id, c.staging.id}

    assert raced(c, c.clerk, fn -> Credentials.issue(c.scope, audience) end) ==
             {:error, :no_capability}
  end

  # Active in the application's ephemeral environment: the row the poller leaves once the operator
  # reports it running.
  defp candidate!(administrator, version, staging) do
    Repo.insert!(%Deployment{
      application_id: version.application_id,
      environment_id: staging.id,
      manifest_version_id: version.id,
      image: @image,
      image_digest: "sha256:" <> String.duplicate("a", 64),
      manifest_digest: version.digest,
      authority_digest: version.authority_digest,
      names: [version.application.name],
      object: "#{version.application.name}-#{staging.name}",
      state: :active,
      spec: %{},
      deployed_by_id: administrator.id
    })
  end

  defp promotion!(administrator, candidate, production) do
    Repo.insert!(%Promotion{
      application_id: candidate.application_id,
      candidate_id: candidate.id,
      environment_id: production.id,
      manifest_version_id: candidate.manifest_version_id,
      image: candidate.image,
      image_digest: candidate.image_digest,
      manifest_digest: candidate.manifest_digest,
      authority_digest: candidate.authority_digest,
      state: :requested,
      requested_by_id: administrator.id
    })
  end

  # ledger without a database, as `name`, so that nothing but its rows is made.
  defp manifest(name) do
    rename = &String.replace(&1, ~r/\Aledger\./, "#{name}.")

    @v2
    |> File.read!()
    |> Jason.decode!()
    |> Map.put("application", name)
    |> Map.delete("needs")
    |> update_in(["offers", "capabilities"], fn capabilities ->
      Enum.map(capabilities, &%{&1 | "name" => rename.(&1["name"])})
    end)
    |> update_in(["offers", "roles"], fn roles ->
      Enum.map(
        roles,
        &%{
          &1
          | "name" => rename.(&1["name"]),
            "capabilities" => Enum.map(&1["capabilities"], rename)
        }
      )
    end)
    |> Jason.encode!()
  end
end
