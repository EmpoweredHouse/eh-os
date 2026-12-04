defmodule Ehos.Deployments.Parked do
  @moduledoc """
  The messages parked in an environment, which a subscriber did not take after ten deliveries,
  and a person's request to deliver them again or drop them (D-216).

  The operator keeps them in the environment's account and reports them in the environment's
  status: their event, durable consumer, id and when they were parked, never their payload. A
  person reads those of the applications whose deployments they may see there, as the events
  taken are read (`Ehos.Deployments.events_taken/2`). Whoever holds `ehos.application.deploy` on
  a subscriber in the environment asks the operator to deliver again, to that durable consumer
  alone, or to drop, one of its parked messages or all of them. The request is written on the
  environment's object, which the governance plane writes as a writer of its own; the operator
  does it on its next pass, and checks again that the message is that consumer's. Each request is
  recorded, allowed or refused.
  """

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Environments
  alias Ehos.Environments.{Cluster, Environment}

  @deploy Authority.capability!("ehos.application.deploy")

  @typedoc """
  What is parked in an environment, as a person may see it: how many messages in all, whether
  their stream is full, how many the operator never saw; the parked messages, those lost before
  they were parked and the requests not done yet, of the applications they may see there.
  """
  @type shown :: %{
          count: non_neg_integer(),
          full: boolean(),
          unseen: non_neg_integer(),
          messages: [Cluster.parked_message()],
          lost: [Cluster.parked_message()],
          requested: [Cluster.request()]
        }

  @typedoc "Why a request about parked messages was refused."
  @type refusal :: :forbidden | :not_found | :invalid | :not_in_force | :cluster_refused

  @doc """
  What is parked in `environment`, from the operator's report, of the applications in `visible`.
  """
  @spec shown(Cluster.status(), MapSet.t(String.t())) :: shown()
  def shown(%{parked: parked} = status, visible) do
    applications = consumers(status)
    seen? = &MapSet.member?(visible, &1.application)

    %{
      parked
      | messages: Enum.filter(parked.messages, seen?),
        lost: Enum.filter(parked.lost, seen?),
        requested:
          Enum.filter(parked.requested, &MapSet.member?(visible, applications[&1.consumer]))
    }
  end

  @doc """
  Whether `scope` may ask to deliver again or drop the parked messages of `application` in
  `environment`, as `request/3` decides.
  """
  @spec requests?(Scope.t() | nil, Application.t(), Environment.t()) :: boolean()
  def requests?(scope, %Application{id: id}, %Environment{id: environment_id}) do
    principal = Scope.principal(scope)

    principal != nil and
      Authority.allowed?(principal, @deploy, {:application, id, environment_id})
  end

  @doc """
  Asks the operator to deliver again (`"deliver"`) or drop (`"drop"`), as `attrs`'s `action`
  says, the parked message `sequence` of the durable consumer `consumer` in `environment`, or
  every one of that consumer without a sequence. `scope` needs `ehos.application.deploy` on the
  consumer's application in `environment`. Answers the request written.
  """
  @spec request(Scope.t() | nil, Environment.t(), map()) ::
          {:ok, Cluster.request()} | {:error, refusal()}
  def request(scope, %Environment{} = environment, attrs) do
    action = action(attrs)

    details =
      %{"environment" => environment.name}
      |> Map.merge(Map.new(Map.take(attrs, ["action", "consumer", "sequence"]), &given/1))

    entry = [capability: @deploy, scope: :platform, details: details]

    Audit.decide(scope, action, entry, fn ->
      with :ok <- deploys_here(scope, environment),
           {:ok, request} <- parsed(attrs),
           {:ok, status} <- status(environment),
           {:ok, application} <- application_of(status, request.consumer),
           :ok <- in_force(status, request),
           at = {:application, application.id, environment.id},
           :ok <- allowed(scope, at),
           request = Map.put(request, :id, Ecto.UUID.generate()),
           :ok <- written(environment, request) do
        {:ok, request,
         scope: at, details: %{"application" => application.name, "request" => request.id}}
      end
    end)
  end

  @doc "The action the audit records for a request with `attrs`, and the one its caller reads for."
  @spec action(map()) :: String.t()
  def action(%{"action" => "drop"}), do: "parked_message.drop"
  def action(_attrs), do: "parked_message.deliver"

  defp given({key, value}), do: {key, Audit.given(value)}

  # Asked first, so a caller who may deploy nothing in the environment learns nothing of which
  # consumers exist there.
  defp deploys_here(scope, environment) do
    principal = Scope.principal(scope)

    if principal && Enum.any?(Authority.scopes(principal, @deploy), &reaches?(&1, environment)),
      do: :ok,
      else: {:error, :forbidden}
  end

  defp reaches?({:application, _application, environment_id}, environment),
    do: environment_id == environment.id

  defp reaches?(_platform_or_application, _environment), do: true

  # A durable consumer no grant names any more takes nothing: what is parked for it can be
  # dropped, not delivered again.
  defp in_force(_status, %{action: :drop}), do: :ok

  defp in_force(status, %{consumer: consumer}) do
    if Enum.any?(status.delivery, &(&1.consumer == consumer)),
      do: :ok,
      else: {:error, :not_in_force}
  end

  defp parsed(%{"action" => action, "consumer" => consumer} = attrs)
       when action in ["deliver", "drop"] and is_binary(consumer) and consumer != "" do
    case attrs["sequence"] do
      nil ->
        {:ok, wanted(action, consumer, nil)}

      sequence when is_integer(sequence) and sequence > 0 ->
        {:ok, wanted(action, consumer, sequence)}

      _other ->
        {:error, :invalid}
    end
  end

  defp parsed(_attrs), do: {:error, :invalid}

  defp wanted(action, consumer, sequence),
    do: %{action: String.to_existing_atom(action), consumer: consumer, sequence: sequence}

  defp status(environment) do
    case Environments.status(environment.name) do
      {:ok, status} -> {:ok, status}
      {:error, :not_found} -> {:error, :not_found}
      {:error, _reason} -> {:error, :cluster_refused}
    end
  end

  # The application of a durable consumer, from what the operator reported of the environment's
  # consumers and of what is parked there.
  defp application_of(status, consumer) do
    with name when is_binary(name) <- consumers(status)[consumer],
         %Application{} = application <- Applications.get_application_by_name(name) do
      {:ok, application}
    else
      _none -> {:error, :not_found}
    end
  end

  defp consumers(status) do
    (status.delivery ++ status.parked.messages ++ status.parked.lost)
    |> Enum.filter(&(is_binary(&1.consumer) and is_binary(&1.application)))
    |> Map.new(&{&1.consumer, &1.application})
  end

  defp allowed(scope, at) do
    if Authority.allowed?(Scope.principal(scope), @deploy, at),
      do: :ok,
      else: {:error, :forbidden, scope: at, details: %{"needs" => @deploy}}
  end

  defp written(environment, request) do
    case Cluster.current().request_parked(environment.name, request) do
      :ok -> :ok
      {:error, _reason} -> {:error, :cluster_refused}
    end
  end
end
