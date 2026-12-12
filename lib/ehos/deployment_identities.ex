defmodule Ehos.DeploymentIdentities do
  @moduledoc """
  The trusts an application gives GitHub Actions in its repositories, each the deployment
  identity a pipeline there deploys as (D-110).

  Setting and removing a trust need both `ehos.role_binding.manage` and `ehos.application.deploy`
  on the application: a trust grants no capability, since each exchange checks the person a run
  acts for, but it decides which code acts for everyone who pushes to the repository, which is a
  decision about who acts for whom (D-31). Listing needs either. Each change is recorded as
  `deployment_identity.trust` or `deployment_identity.untrust`, in the application's scope with
  the trust as its subject.

  A trust is never edited: a change is a removal and a new trust. It is never deleted either; a
  removed one keeps its row and its principal, which the record names, and frees its repository
  for a new trust of the same application. An application has at most 50 trusts in
  force.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Console,
      Ehos.Credentials,
      Ehos.EgressProxy,
      Ehos.Environments,
      Ehos.Mailer,
      Ehos.RateLimit,
      Ehos.Repo,
      Ehos.Text
    ],
    exports: [DeploymentIdentity, Exchange, GitHubAccount, GitHubAccounts]

  import Ecto.Query

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Authority.Principal
  alias Ehos.DeploymentIdentities.{DeploymentIdentity, Exchange, GitHubAccount, Trusted}
  alias Ehos.Repo

  @bindings "ehos.role_binding.manage"
  @deploy "ehos.application.deploy"
  @manage [@bindings, @deploy]
  # The most trusts in force for one application, and the most removed ones a list shows.
  @max_in_force 50
  @max_listed_removed 100

  @typedoc "Why a call was refused: a changeset for what the trust's fields break."
  @type refusal :: :forbidden | :not_found | :too_many_trusts | Ecto.Changeset.t()

  @doc """
  The trusts of `application` in force, the newest first, and with `removed: true` also the
  #{@max_listed_removed} newest removed ones.
  """
  @spec list(Scope.t() | nil, String.t(), keyword()) ::
          {:ok, [DeploymentIdentity.t()]} | {:error, refusal()}
  def list(scope, application, opts \\ []) do
    given = %{"application" => Audit.given(application)}

    with {:ok, app} <- found(scope, application, "deployment_identity.read", given),
         :ok <- listable(scope, app, given) do
      {:ok, trusts(app, Keyword.get(opts, :removed, false))}
    end
  end

  @doc """
  Trusts GitHub Actions in a repository to deploy `application` (D-110): `attrs` are the
  repository's `owner/name` and its two ids, the refs it accepts, and, if any, the environments,
  whether a protected ref is required, and the workflow. The trust and its principal are made in
  one transaction, under D-47's lock, shared, so the setter's own bindings cannot change while it
  decides.
  """
  @spec trust(Scope.t() | nil, String.t(), map()) ::
          {:ok, DeploymentIdentity.t()} | {:error, refusal()}
  def trust(scope, application, attrs) when is_map(attrs) do
    given = %{"application" => Audit.given(application)}

    with {:ok, app} <- found(scope, application, "deployment_identity.trust", given) do
      at = {:application, app.id}
      entry = [capability: @bindings, scope: at, details: given]

      scope
      |> Audit.decide("deployment_identity.trust", entry, fn -> trusted(scope, app, at, attrs) end)
      |> forbidden()
      |> told()
    end
  end

  @doc """
  Removes the trust `id` of `application`: its identity is refused from then on, and the
  credentials it was issued with it (D-110). The row and its principal stay.
  """
  @spec untrust(Scope.t() | nil, String.t(), term()) ::
          {:ok, DeploymentIdentity.t()} | {:error, refusal()}
  def untrust(scope, application, id) do
    given = %{"application" => Audit.given(application), "trust" => Audit.given(id)}

    with {:ok, app} <- found(scope, application, "deployment_identity.untrust", given) do
      at = {:application, app.id}
      entry = [capability: @bindings, scope: at, details: given]

      scope
      |> Audit.decide("deployment_identity.untrust", entry, fn ->
        untrusted(scope, app, at, id)
      end)
      |> forbidden()
      |> told()
    end
  end

  @doc "Whether `scope` may set and remove `application`'s trusts."
  @spec manageable?(Scope.t() | nil, Application.t()) :: boolean()
  def manageable?(scope, %Application{id: id}),
    do: Enum.all?(@manage, &Authority.allowed?(principal(scope), &1, {:application, id}))

  @doc "Whether `scope` may see `application`'s trusts."
  @spec listable?(Scope.t() | nil, Application.t()) :: boolean()
  def listable?(scope, %Application{id: id}),
    do: Enum.any?(@manage, &Authority.allowed?(principal(scope), &1, {:application, id}))

  @doc "How each deployment identity of `ids` is shown: `GitHub Actions in <owner/name> for <application>`."
  @spec labels([Ecto.UUID.t()]) :: %{Ecto.UUID.t() => String.t()}
  def labels(ids) do
    Repo.all(
      from d in DeploymentIdentity,
        join: a in assoc(d, :application),
        where: d.id in ^ids,
        select: {d.id, d.repository, a.name}
    )
    |> Map.new(fn {id, repository, application} ->
      {id, "GitHub Actions in #{repository} for #{application}"}
    end)
  end

  # Under D-47's lock, shared, so the setter's own bindings cannot change while it decides, then
  # the application's row, so two setters count its trusts one after the other.
  defp trusted(scope, app, at, attrs) do
    :ok = Authority.lock_bindings(:shared)

    with :ok <- manager(scope, at),
         :ok <- room(app),
         {:ok, identity} <- inserted(scope, app, attrs) do
      {:ok, identity, subject_id: identity.id, details: described(identity)}
    end
  end

  defp untrusted(scope, app, at, id) do
    :ok = Authority.lock_bindings(:shared)

    with :ok <- manager(scope, at),
         %DeploymentIdentity{} = identity <- in_force(app, id) || {:error, :not_found} do
      removed = removed(scope, identity)
      {:ok, removed, subject_id: removed.id, details: described(removed)}
    end
  end

  defp room(%Application{id: id}) do
    # FOR NO KEY UPDATE, which a foreign key's check does not wait for (lock_application/1).
    %Application{} = Applications.lock_application(id)

    in_force =
      Repo.aggregate(
        from(d in DeploymentIdentity, where: d.application_id == ^id and is_nil(d.removed_at)),
        :count
      )

    if in_force < @max_in_force,
      do: :ok,
      else: {:error, :too_many_trusts, details: %{"limit" => @max_in_force}}
  end

  @doc "Whether `claims` are a deployment identity's credential's: they name the client EHOS reserves for it."
  @spec credential?(map()) :: boolean()
  def credential?(claims), do: claims["client_id"] == Exchange.client_id()

  @doc """
  Decides a call of a deployment identity's credential, whose claims are `claims` (D-110, "Checked
  on each call"): the identity of `sub` and the person of `ehos_on_behalf_of`, read in one query,
  while its trust is in force, the person not disabled, the GitHub account of `ehos_github_id`
  still linked to them, and the person still holding `ehos.application.deploy` on the
  application. `:not_an_identity` when `sub` names none; `{:error, :revoked}`, with the identity and
  the person when known, otherwise.
  """
  @spec admitted(map()) ::
          {:ok, DeploymentIdentity.t()}
          | {:error, :revoked, DeploymentIdentity.t() | nil}
          | :not_an_identity
  def admitted(%{"sub" => sub} = claims) do
    with {:ok, id} <- Ecto.UUID.cast(sub),
         {%DeploymentIdentity{} = identity, person} <- loaded(id, claims) do
      cond do
        not is_nil(identity.removed_at) or is_nil(person) ->
          {:error, :revoked, identity}

        not Authority.allowed?(person, @deploy, {:application, identity.application_id}) ->
          {:error, :revoked, %{identity | on_behalf_of: person}}

        true ->
          {:ok, %{identity | on_behalf_of: person, reaches: pinned(claims)}}
      end
    else
      _none -> :not_an_identity
    end
  end

  def admitted(_claims), do: :not_an_identity

  # D-121: the environment a pull request's credential is held to.
  defp pinned(%{"ehos_environment" => name}) when is_binary(name), do: name
  defp pinned(_claims), do: nil

  # The identity, and in the same query the person it acts for while they are not disabled and the
  # GitHub account the credential names is still linked to them; nil for the person otherwise.
  defp loaded(id, claims) do
    with {:ok, person_id} <- Ecto.UUID.cast(claims["ehos_on_behalf_of"]),
         github_id when is_integer(github_id) <- claims["ehos_github_id"] do
      Repo.one(
        from d in DeploymentIdentity,
          where: d.id == ^id,
          left_join: g in GitHubAccount,
          on:
            g.person_id == ^person_id and g.github_id == ^github_id and
              is_nil(g.removed_at),
          left_join: p in Person,
          on: p.id == g.person_id and is_nil(p.disabled_at),
          select: {d, p}
      )
    else
      _not_claims -> Repo.one(from d in DeploymentIdentity, where: d.id == ^id, select: {d, nil})
    end
  end

  defp trusts(%Application{id: id}, removed?) do
    newest = [desc: :inserted_at, desc: :id]

    in_force =
      Repo.all(
        from d in DeploymentIdentity,
          where: d.application_id == ^id and is_nil(d.removed_at),
          order_by: ^newest
      )

    removed =
      if removed? do
        Repo.all(
          from d in DeploymentIdentity,
            where: d.application_id == ^id and not is_nil(d.removed_at),
            order_by: ^newest,
            limit: @max_listed_removed
        )
      else
        []
      end

    in_force ++ removed
  end

  defp inserted(scope, app, attrs) do
    changeset =
      %DeploymentIdentity{application_id: app.id, created_by_id: scope.person.id}
      |> DeploymentIdentity.create_changeset(attrs)

    if changeset.valid? do
      principal = Repo.insert!(%Principal{kind: :deployment_identity})

      case Repo.insert(Ecto.Changeset.put_change(changeset, :id, principal.id)) do
        {:ok, identity} -> {:ok, identity}
        {:error, changeset} -> {:error, changeset}
      end
    else
      {:error, changeset}
    end
  end

  defp in_force(%Application{id: app_id}, id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} ->
        Repo.one(
          from d in DeploymentIdentity,
            where: d.id == ^id and d.application_id == ^app_id and is_nil(d.removed_at),
            lock: "FOR UPDATE"
        )

      :error ->
        nil
    end
  end

  defp removed(scope, identity) do
    identity
    |> Ecto.Changeset.change(
      removed_at: DateTime.utc_now(:second),
      removed_by_id: scope.person.id
    )
    |> Repo.update!()
  end

  # What a row keeps of a trust: what it accepts, never more than the schema bounds.
  defp described(%DeploymentIdentity{} = identity) do
    %{
      "repository" => identity.repository,
      "repository_owner_id" => identity.repository_owner_id,
      "repository_id" => identity.repository_id,
      "refs" => identity.refs,
      "environments" => identity.environments,
      "ref_protected" => identity.ref_protected,
      "workflow" => identity.workflow
    }
  end

  # Once a change has committed, every node reads the trusted repositories again.
  defp told({:ok, _identity} = changed) do
    :ok = Trusted.changed()
    changed
  end

  defp told(refused), do: refused

  # The record keeps why a decision was refused; the caller is told only that it was.
  defp forbidden({:error, :missing_capability}), do: {:error, :forbidden}
  defp forbidden(result), do: result

  # The application, looked up. A name that is none is told only to someone who holds what would
  # let them see it (D-82's way); anyone else is refused, recorded.
  defp found(scope, application, action, given) do
    case is_binary(application) && Applications.get_application_by_name(application) do
      %Application{} = app ->
        {:ok, app}

      _none ->
        held = Enum.flat_map(@manage, &Authority.scopes(principal(scope), &1))

        if held != [] do
          {:error, :not_found}
        else
          _ =
            Audit.refused(scope, action, :missing_capability,
              capability: @bindings,
              details: given
            )

          {:error, :forbidden}
        end
    end
  end

  defp listable(scope, app, given) do
    if listable?(scope, app) do
      :ok
    else
      _ =
        Audit.refused(scope, "deployment_identity.read", :missing_capability,
          capability: @deploy,
          scope: {:application, app.id},
          details: given
        )

      {:error, :forbidden}
    end
  end

  # Inside the decision: both capabilities, and a person, since only a person sets a trust.
  defp manager(%Scope{person: %Person{}} = scope, at) do
    case Enum.reject(@manage, &Authority.allowed?(scope.person, &1, at)) do
      [] -> :ok
      [missing | _] -> {:error, :missing_capability, capability: missing}
    end
  end

  defp manager(_scope, _at), do: {:error, :missing_capability}

  defp principal(scope), do: scope && scope.person
end
