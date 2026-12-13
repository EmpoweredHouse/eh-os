defmodule EhosWeb.EnvironmentController do
  @moduledoc """
  Lists, makes and changes the environments, and the resources bound in them, through EHOS's API,
  for a caller `EhosWeb.Plugs.APIAuth` has authenticated. Each call goes through the function the
  Environments and environment pages call, which authorizes, decides and records, so the API is
  never wider than the console; `docs/environments-api.md` describes each one.

  An environment and a resource are named by their name, as a deployment names an environment; a
  binding by its id. A change asks for its capability before it looks up any name the caller gave,
  so a caller who may not make it learns nothing of which names exist, and is recorded with what
  they gave. A refusal answers `{"error", "message"}` with `docs/refusals.md`'s code and the
  page's own sentence (`EhosWeb.EnvironmentsLive.refusal/1`, `EhosWeb.ResourcesLive.refusal/1`).
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4, refuse: 5, refuse_changeset: 3, too_many_calls: 2]

  alias Ehos.Deployments
  alias Ehos.EnvironmentLifecycle
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Resources
  alias Ehos.Resources.Binding
  alias EhosWeb.EnvironmentComponents
  alias EhosWeb.EnvironmentsLive
  alias EhosWeb.ResourcesLive

  @doc "`GET /api/v1/environments`: the environments, each with its application, template, quota and limits."
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    case Environments.list(conn.assigns.current_scope) do
      {:ok, environments} ->
        environments = Environments.with_application_and_template(environments)
        json(conn, %{environments: Enum.map(environments, &environment/1)})

      {:error, :forbidden} ->
        unreadable(conn)
    end
  end

  @doc """
  `GET /api/v1/environments/:name`: one environment, with its resources bound, how each
  application the caller may see there takes its events, and what is parked of those (D-216).
  """
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"name" => name}) do
    case Environments.fetch(conn.assigns.current_scope, name) do
      {:ok, env} ->
        bindings = env |> Resources.bindings() |> Enum.map(&listed_binding/1)

        shown =
          env
          |> environment()
          |> Map.put(:bindings, bindings)
          |> Map.merge(events(conn.assigns.current_scope, env))

        json(conn, %{environment: shown})

      {:error, :forbidden} ->
        unreadable(conn)

      {:error, :not_found} ->
        no_environment(conn)
    end
  end

  @doc """
  Creates an environment: a production one from its `name`, or, for `type` `ephemeral`, one that
  belongs to `application`, made from `template` and living `expires_in` seconds (D-98).
  """
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, %{"type" => "ephemeral"} = params) do
    attrs =
      Map.take(params, ["name", "application", "template", "expires_in", "template_entries"])

    case EnvironmentLifecycle.create_ephemeral(conn.assigns.current_scope, attrs) do
      {:ok, env} -> conn |> put_status(:created) |> json(%{environment: environment(env)})
      {:error, reason} -> environment_refused(conn, reason, attrs["name"])
    end
  end

  def create(conn, params) do
    attrs = Map.take(params, ["name", "type"])

    case EnvironmentLifecycle.create(conn.assigns.current_scope, attrs) do
      {:ok, env} -> conn |> put_status(:created) |> json(%{environment: environment(env)})
      {:error, reason} -> environment_refused(conn, reason, attrs["name"])
    end
  end

  @doc """
  Removes an environment, once `confirm` is its name (D-100). Who may depends on the environment,
  so the caller is first asked for one of the capabilities that read the environments (D-82),
  before any name is looked up.
  """
  @spec delete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete(conn, %{"name" => name} = params) do
    scope = conn.assigns.current_scope

    with :ok <- Environments.may_read(scope, "environment.remove"),
         %Environment{} = env <- Environments.visible_named(scope, name),
         {:ok, removed} <- EnvironmentLifecycle.remove(scope, env, params["confirm"]) do
      json(conn, %{environment: environment(removed)})
    else
      nil -> no_environment(conn)
      {:error, reason} -> environment_refused(conn, reason, name)
    end
  end

  @doc "Extends an ephemeral environment's life to `expires_in` seconds from now (D-98)."
  @spec extend(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def extend(conn, %{"name" => name} = params) do
    scope = conn.assigns.current_scope

    with :ok <- Environments.may_read(scope, "environment.extend"),
         %Environment{} = env <- Environments.visible_named(scope, name),
         {:ok, extended} <- Environments.extend(scope, env, params["expires_in"]) do
      json(conn, %{environment: environment(extended)})
    else
      nil -> no_environment(conn)
      {:error, reason} -> environment_refused(conn, reason, name)
    end
  end

  @doc """
  `POST /api/v1/environments/:name/parked`: asks the operator to deliver again (`action`
  `deliver`) or drop (`drop`) the parked message `sequence` of the durable consumer `consumer`, or
  every one of that consumer without `sequence` (D-216). Answers `202` with the request that EHOS
  recorded. The operator does it on a later pass. EHOS drops a request that the cluster did not
  take within 1 hour of the decision. A caller asks at most 30 a minute in one environment;
  past that, `429` `too_many_calls` with `Retry-After`.
  """
  @spec parked(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def parked(conn, %{"name" => name} = params) do
    scope = conn.assigns.current_scope
    attrs = Map.take(params, ["action", "consumer", "sequence", "parked_id"])

    with :ok <- Environments.may_read(scope, Deployments.parked_action(attrs)),
         %Environment{} = env <- Environments.visible_named(scope, name),
         {:ok, request} <- Deployments.request_parked(scope, env, attrs) do
      conn
      |> put_status(:accepted)
      |> json(%{request: %{request | action: Atom.to_string(request.action)}})
    else
      nil ->
        no_environment(conn)

      # In docs/refusals.md's words, as EhosWeb.Plugs.RateLimit answers.
      {:error, {:rate_limited, retry_after_ms}} ->
        too_many_calls(conn, div(retry_after_ms, 1000) + 1)

      {:error, reason} ->
        refuse(conn, status(reason), reason, EnvironmentComponents.parked_refusal(reason))
    end
  end

  @doc """
  Sets, changes or clears the quota and limits of an environment that is not ephemeral (D-143):
  `quota` and `limits` as given, either left out kept, null giving it back to the chart. Answers
  the environment and `no_longer_fit`, the applications whose next deployment there no longer fits.
  """
  @spec update(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def update(conn, %{"name" => name} = params) do
    scope = conn.assigns.current_scope
    attrs = Map.take(params, ["quota", "limits"])

    with :ok <- Environments.may_manage(scope, "environment_quota.set", %{"name" => name}),
         {:ok, env} <- environment_named(name),
         {:ok, %{environment: updated, no_longer_fit: names}} <-
           EnvironmentLifecycle.set_quota(scope, env, attrs) do
      json(conn, %{environment: environment(updated), no_longer_fit: names})
    else
      {:error, :no_environment} -> no_environment(conn)
      {:error, reason} -> environment_refused(conn, reason, name)
    end
  end

  @doc """
  Binds a resource in the environment: its default for the resource's kind, or, with
  `application`, that application's own.
  """
  @spec bind(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def bind(conn, %{"name" => name} = params) do
    scope = conn.assigns.current_scope
    given = Map.merge(Map.take(params, ["resource", "application"]), %{"environment" => name})

    with :ok <- Resources.may_manage(scope, "resource.bind", given),
         {:ok, env} <- environment_named(name),
         {:ok, resource} <- resource(params),
         {:ok, binding} <- bind(scope, env, resource, params["application"]) do
      conn
      |> put_status(:created)
      |> json(%{binding: binding |> Resources.with_names() |> listed_binding()})
    else
      error -> resource_refused(conn, error)
    end
  end

  @doc "`DELETE /api/v1/environments/:name/bindings/:id`: removes a binding of a resource."
  @spec unbind(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def unbind(conn, %{"name" => name, "id" => id}) do
    scope = conn.assigns.current_scope
    given = %{"environment" => name, "binding" => id}

    with :ok <- Resources.may_manage(scope, "resource.unbind", given),
         {:ok, %Environment{id: environment_id}} <- environment_named(name),
         %Binding{environment_id: ^environment_id} = binding <- Resources.get_binding(id),
         {:ok, removed} <- Resources.unbind(scope, binding) do
      json(conn, %{binding: %{id: removed.id}})
    else
      # Removed meanwhile, by another call: as when it was not there to begin with.
      {:error, :not_found} -> no_binding(conn)
      {:error, _reason} = error -> resource_refused(conn, error)
      # As the environment page says it, also for a binding that is not this environment's.
      _gone -> no_binding(conn)
    end
  end

  @doc """
  `DELETE /api/v1/environments/:name/bindings/:id/data-ready`: an application's resource binding
  to a database outside the installation, whose data was dropped on purpose, starts again without
  data (#1682, D-170): the next deployment makes the schema again, empty.
  """
  @spec data_dropped(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def data_dropped(conn, %{"name" => name, "id" => id}) do
    scope = conn.assigns.current_scope
    given = %{"environment" => name, "binding" => id}

    with :ok <- Resources.may_manage(scope, "resource.data_dropped", given),
         {:ok, %Environment{id: environment_id}} <- environment_named(name),
         %Binding{environment_id: ^environment_id} = binding <- Resources.get_binding(id),
         {:ok, forgotten} <- Resources.data_dropped(scope, binding) do
      json(conn, %{binding: listed_binding(Resources.with_names(forgotten))})
    else
      {:error, :not_found} -> no_binding(conn)
      {:error, _reason} = error -> resource_refused(conn, error)
      _gone -> no_binding(conn)
    end
  end

  defp environment_named(name) do
    case Environments.get_environment_by_name(name) do
      nil -> {:error, :no_environment}
      env -> {:ok, env}
    end
  end

  defp bind(scope, env, resource, nil), do: Resources.bind_default(scope, env, resource)

  defp bind(scope, env, resource, name) when is_binary(name),
    do: Resources.bind_application_named(scope, env, name, resource)

  defp bind(_scope, _env, _resource, _other), do: {:error, :invalid_application}

  defp resource(%{"resource" => name}) when is_binary(name) do
    case Resources.get_resource_by_name(name) do
      nil -> {:error, :no_resource}
      resource -> {:ok, resource}
    end
  end

  defp resource(_params), do: {:error, :resource_required}

  defp environment(%Environment{} = env) do
    env = Environments.with_application_and_template(env)

    %{
      name: env.name,
      type: env.type,
      application: env.application && env.application.name,
      template: env.template && env.template.name,
      expires_at: env.expires_at,
      # D-98: what an ephemeral one got when it was made; D-143: any other's own, over the
      # chart's; null for the chart's alone.
      quota: env.quota,
      limits: env.limits,
      # D-98: the seed profile its template named when it was made; null when none, and for
      # production's, which is never seeded.
      seed_profile: env.seed_profile,
      # D-161: whether an ephemeral one takes its template's role entries and people agreement;
      # null for production, which has no template.
      template_entries: if(env.type == :ephemeral, do: env.template_entries)
    }
  end

  # #2107, D-216: how each application the caller may see there takes its events, and what is
  # parked of them, from one read of the cluster (#2123); each null when it could not be asked.
  defp events(scope, env) do
    case Deployments.events_in(scope, env) do
      {:ok, %{taken: taken, parked: parked}} ->
        %{events_taken: Enum.map(taken, &taken/1), events_parked: events_parked(parked)}

      {:error, _reason} ->
        %{events_taken: nil, events_parked: nil}
    end
  end

  defp events_parked(parked) do
    %{
      count: parked.count,
      full: parked.full,
      unseen: parked.unseen,
      messages: Enum.map(parked.messages, &parked_message/1),
      lost: Enum.map(parked.lost, &parked_message/1),
      requested: Enum.map(parked.requested, &%{&1 | action: Atom.to_string(&1.action)})
    }
  end

  defp parked_message(message) do
    Map.take(message, [
      :sequence,
      :consumer,
      :application,
      :event,
      :engine_consumer,
      :id,
      :published_at,
      :parked_at,
      :deliveries,
      :reason
    ])
  end

  defp taken(delivery) do
    delivery
    |> Map.take([:application, :event, :engine_consumer, :waiting, :unacknowledged, :redelivered])
    |> Map.merge(%{
      since: delivery.since,
      missed_at: delivery.missed_at,
      problems: Enum.map(delivery.problems, &problem/1)
    })
  end

  # As the environment's status names them.
  defp problem(:missed), do: "missed"
  defp problem(:blocked), do: "blocked"
  defp problem(:at_risk), do: "atRisk"
  defp problem(:stuck), do: "stuck"

  defp listed_binding(%Binding{} = binding) do
    %{
      id: binding.id,
      kind: binding.kind,
      resource: binding.resource.name,
      # D-170: `external` for a database outside the installation, where EHOS opens no data
      # session, which `ehosctl env bind` says.
      provider: binding.resource.provider,
      application: binding.application && binding.application.name,
      schema: binding.schema,
      used: not is_nil(binding.used_at),
      # #1682 (D-170): when a deployment first had its data ready; a deployment refuses its data
      # gone until a person says it was dropped on purpose.
      data_ready_at: binding.data_ready_at
    }
  end

  defp unreadable(conn) do
    refuse(
      conn,
      :forbidden,
      :forbidden,
      "Reading the environments needs one of " <>
        Enum.join(Ehos.Authority.platform_capabilities(), ", ") <> "."
    )
  end

  # As the environment page says it (EhosWeb.EnvironmentLive).
  defp no_binding(conn),
    do: refuse(conn, :not_found, :not_found, "That binding no longer exists.")

  defp no_environment(conn),
    do: refuse(conn, :not_found, :not_found, EnvironmentsLive.refusal(:not_found))

  defp environment_refused(conn, %Ecto.Changeset{} = changeset, _name),
    do: refuse_changeset(conn, :unprocessable_entity, changeset)

  defp environment_refused(conn, :schema_too_long, name) do
    message = EnvironmentsLive.refusal({:schema_too_long, Resources.too_long_in(name || "")})
    refuse(conn, :unprocessable_entity, :schema_too_long, message)
  end

  # D-156: at a count, the environments that hold it, as the console lists them.
  defp environment_refused(
         conn,
         {code, %{cap: cap, environments: held, more: more}} = reason,
         _name
       )
       when code in [:too_many_for_application, :too_many_ephemeral] do
    refuse(conn, :conflict, code, EnvironmentsLive.refusal(reason), %{
      cap: cap,
      environments: Enum.map(held, &held/1),
      more: more
    })
  end

  defp environment_refused(conn, reason, _name),
    do: refuse(conn, status(reason), reason, EnvironmentsLive.refusal(reason))

  defp held(%{environment: env, build: build}) do
    %{
      name: env.name,
      application: env.application && env.application.name,
      expires_at: env.expires_at,
      build: build && EhosWeb.APIBuild.shown(build)
    }
  end

  defp resource_refused(conn, {:error, :no_environment}), do: no_environment(conn)

  defp resource_refused(conn, {:error, :resource_required}),
    do: refuse(conn, :unprocessable_entity, :invalid, "resource is required.")

  defp resource_refused(conn, {:error, :invalid_application}),
    do: refuse(conn, :unprocessable_entity, :invalid, "application must be text.")

  defp resource_refused(conn, {:error, :no_resource}),
    do: refuse(conn, :not_found, :not_found, "There is no resource of that name.")

  defp resource_refused(conn, {:error, :no_application}),
    do: refuse(conn, :not_found, :not_found, "There is no application of that name.")

  defp resource_refused(conn, {:error, %Ecto.Changeset{} = changeset}),
    do: refuse(conn, :conflict, :conflict, ResourcesLive.refusal(changeset))

  defp resource_refused(conn, {:error, {:schema_too_long_elsewhere, _environments} = reason}) do
    message = ResourcesLive.refusal(reason)
    refuse(conn, :unprocessable_entity, :schema_too_long_elsewhere, message)
  end

  defp resource_refused(conn, {:error, reason}),
    do: refuse(conn, status(reason), reason, ResourcesLive.refusal(reason))

  # docs/refusals.md's kinds, as statuses. Never a 503, which at EHOS's address is the chart's page
  # alone: an environment still being removed is a 409 whose code says to try again.
  defp status(:forbidden), do: :forbidden
  defp status(:not_found), do: :not_found
  defp status(:no_application), do: :not_found
  defp status(:no_template), do: :not_found
  defp status(:cluster_refused), do: :bad_gateway

  defp status(reason)
       when reason in [
              :across_the_line,
              :schema_too_long,
              :schema_reserved,
              :invalid,
              :application_required,
              :expiry_too_long,
              :invalid_expiry,
              :confirmation_required,
              :not_ephemeral,
              :ephemeral,
              :name_not_its_own
            ],
       do: :unprocessable_entity

  defp status(_reason), do: :conflict
end
