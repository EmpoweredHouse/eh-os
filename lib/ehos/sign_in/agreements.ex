defmodule Ehos.SignIn.Agreements do
  @moduledoc """
  Application B's side agreeing that the pages of another application's workload may get
  credentials for B, in one environment (D-64, D-70).

  A workload asks by naming B in its `ehos.yaml/v2`'s `sign_in.applications` (D-69), which its
  deployment's spec carries as `signIn`. Declaring is asking, never granting: B joins the client's
  `resources` (`Ehos.SignIn.Clients.Deployments`) only while an agreement is recorded and the
  client's active deployment names B. The deployment that asks is not held for it (D-70).

  - `requests/3` lists, for B's tab of an environment, each application whose deployment in force
    there names B, and each agreement given for B there, named or not;
  - `agree/4` records an agreement, for someone who holds `ehos.application.deploy` for B there,
    and only to a request a deployment in force makes;
  - `withdraw/4` removes one, for the same people. It takes effect at the next authorization
    request, code exchange or renewal that names B; a credential already issued lives out its
    ten minutes (D-33).

  Each is a decision in the audit record, allowed or refused (D-39).
  """

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Repo
  alias Ehos.SignIn.Agreement

  @deploy "ehos.application.deploy"
  @register "ehos.application.register"

  # Literal in the queries, as in Ehos.Deployments, for the partial indexes on these states.
  @in_force Deployment.in_force()

  @typedoc """
  A workload asking for credentials for the application, or agreed to: the client's application,
  whether its deployment in force names the application (`asks`), and the agreement, if one is
  given, with who gave it.
  """
  @type request :: %{
          client: String.t(),
          asks: boolean(),
          agreement: Agreement.t() | nil,
          by: String.t() | nil
        }

  @doc """
  What `application`'s tab of `environment` lists of sign-in, for someone who holds
  `ehos.application.deploy` or `ehos.application.register` for it there, as the tab's deployments
  are: each client asking or agreed to, in the order of its application's name.
  """
  @spec requests(Scope.t() | nil, Application.t(), Environment.t()) ::
          {:ok, [request()]} | {:error, :forbidden}
  def requests(scope, %Application{} = application, %Environment{} = environment) do
    at = {:application, application.id, environment.id}
    person = scope && scope.person

    if Authority.allowed?(person, @deploy, at) or Authority.allowed?(person, @register, at) do
      {:ok, read_requests(application, environment)}
    else
      {:error, :forbidden}
    end
  end

  defp read_requests(application, environment) do
    asking = MapSet.new(asking(application.name, environment.id))

    agreements =
      Repo.all(
        from g in Agreement,
          join: c in assoc(g, :client_application),
          where: g.application_id == ^application.id and g.environment_id == ^environment.id,
          select: {c.name, g}
      )

    labels =
      agreements |> Enum.map(fn {_name, g} -> g.agreed_by_id end) |> Accounts.principal_labels()

    agreed = Map.new(agreements)

    asking
    |> MapSet.union(MapSet.new(Map.keys(agreed)))
    |> Enum.sort()
    |> Enum.map(fn client ->
      agreement = Map.get(agreed, client)

      %{
        client: client,
        asks: MapSet.member?(asking, client),
        agreement: agreement,
        by: agreement && label(labels, agreement.agreed_by_id)
      }
    end)
  end

  # D-70: a workload asks while a deployment of it in force names the application: the active
  # one, whose pages are served and whose client grants, or one on its way to replace it. So pages
  # being served still ask while a later deployment that drops the application rolls out, and a
  # deployment asks from its decision, before it is active.
  defp asking(name, environment_id), do: Repo.all(asking_query(name, environment_id, nil))

  defp asking_query(name, environment_id, client_id) do
    query =
      from d in Deployment,
        join: a in assoc(d, :application),
        where:
          d.environment_id == ^environment_id and d.state in @in_force and
            fragment("(?->'signIn'->'applications') @> jsonb_build_array(?::text)", d.spec, ^name),
        distinct: true,
        select: a.name

    if client_id, do: from([d] in query, where: d.application_id == ^client_id), else: query
  end

  @doc """
  The other applications that `application`'s deployments in force in `environment` name in their
  `signIn`, as `requests/3` reads them, or nil when none of them signs people in: what a preview
  compares a new deployment's `sign_in` against.
  """
  @spec named(Application.t(), Environment.t()) :: [String.t()] | nil
  def named(%Application{id: id}, %Environment{id: environment_id}) do
    specs =
      Repo.all(
        from d in Deployment,
          where:
            d.application_id == ^id and d.environment_id == ^environment_id and
              d.state in @in_force,
          select: fragment("?->'signIn'", d.spec)
      )

    case for(%{"applications" => named} when is_list(named) <- specs, do: named) do
      [] -> nil
      lists -> lists |> Enum.concat() |> Enum.uniq()
    end
  end

  defp label(labels, id) do
    case Map.fetch(labels, id) do
      {:ok, %{label: label}} -> label
      :error -> nil
    end
  end

  @typedoc "Why an agreement or a withdrawal was refused; each is recorded."
  @type refusal :: :forbidden | :not_found | :not_requested

  @doc """
  Agrees, as a decision of `scope`, that the pages of `client`'s workload in `environment`, by its
  application's name, may get credentials for `application` there (D-64, D-70).

  Refused, and recorded: `:forbidden` without `ehos.application.deploy` for `application` there;
  `:not_found` when the environment was removed; `:not_requested` unless a deployment of `client`
  in force there names `application`, as `requests/3` says. An agreement already given is given
  again without a change, and recorded.
  """
  @spec agree(Scope.t() | nil, String.t(), Application.t(), Environment.t()) ::
          {:ok, Agreement.t()} | {:error, refusal()}
  def agree(scope, client, %Application{} = application, %Environment{} = environment)
      when is_binary(client) do
    decide(scope, "sign_in.agree", client, application, environment, fn at, client_app ->
      with :ok <- requested(client_app, application, environment) do
        {:ok, insert(scope, client_app, application, environment), scope: at}
      end
    end)
  end

  @doc """
  Withdraws, as a decision of `scope`, the agreement that `client`'s pages may get credentials for
  `application` in `environment` (D-70). Refused, and recorded, as `agree/4` is, and as
  `:not_found` when no agreement is given.
  """
  @spec withdraw(Scope.t() | nil, String.t(), Application.t(), Environment.t()) ::
          {:ok, Agreement.t()} | {:error, refusal()}
  def withdraw(scope, client, %Application{} = application, %Environment{} = environment)
      when is_binary(client) do
    decide(scope, "sign_in.withdraw", client, application, environment, fn at, client_app ->
      case client_app && agreement(client_app, application, environment) do
        nil ->
          {:error, :not_found}

        agreement ->
          Repo.delete!(agreement)
          {:ok, agreement, scope: at}
      end
    end)
  end

  # The decision, under the environment's shared lock, which its removal waits for (D-58), and the
  # application's row, which a deployment of it takes: an agreement is decided against what is in
  # force, and not in the middle of a deployment of it.
  defp decide(scope, action, client, application, environment, decided) do
    at = {:application, application.id, environment.id}
    details = details(client, application, environment)

    Audit.decide(scope, action, [capability: @deploy, scope: at, details: details], fn ->
      with :ok <- allowed(scope, at),
           %Environment{} <- Environments.lock_current(environment.id, :share) || :not_found do
        decided.(at, client_application(client))
      else
        :not_found -> {:error, :not_found}
        refused -> refused
      end
    end)
  end

  # Only a name an application can have is looked up: an event can carry any bytes, and a NUL
  # PostgreSQL refuses would end the decision unrecorded.
  @application_name ~r/\A[a-z]([-a-z0-9]{0,61}[a-z0-9])?\z/

  defp client_application(client) do
    if client =~ @application_name, do: Applications.lock_application({:name, client})
  end

  defp allowed(scope, at) do
    if Authority.allowed?(scope && scope.person, @deploy, at),
      do: :ok,
      else: {:error, :forbidden}
  end

  defp requested(nil, _application, _environment), do: {:error, :not_requested}

  defp requested(%Application{id: id}, application, environment) do
    if Repo.exists?(asking_query(application.name, environment.id, id)),
      do: :ok,
      else: {:error, :not_requested}
  end

  defp insert(scope, client_app, application, environment) do
    Repo.insert!(
      %Agreement{
        client_application_id: client_app.id,
        application_id: application.id,
        environment_id: environment.id,
        agreed_by_id: scope.person.id
      },
      on_conflict: :nothing,
      conflict_target: [:client_application_id, :environment_id, :application_id]
    )

    agreement(client_app, application, environment)
  end

  defp agreement(client_app, application, environment) do
    Repo.get_by(Agreement,
      client_application_id: client_app.id,
      application_id: application.id,
      environment_id: environment.id
    )
  end

  defp details(client, application, environment) do
    %{
      "client_id" => "#{Audit.given(client)}/#{environment.name}",
      "application" => application.name,
      "environment" => environment.name
    }
  end

  @doc """
  The names of the applications `client_application_id`'s pages are agreed to in
  `environment_id`, for its client's `resources`, which keeps only those its deployment names.
  """
  @spec agreed(Ecto.UUID.t(), Ecto.UUID.t()) :: [String.t()]
  def agreed(client_application_id, environment_id) do
    Repo.all(
      from g in Agreement,
        join: a in assoc(g, :application),
        where:
          g.client_application_id == ^client_application_id and
            g.environment_id == ^environment_id,
        select: a.name
    )
  end
end
