defmodule Ehos.Promotions.Callers do
  @moduledoc """
  Tells what a promotion of a utility service decides for the applications that call it there
  (D-175).

  What an application sends a utility service can reach the hosts outside the installation that
  the service names. A promotion that adds a host, or a port of a host, measured against the
  service's version in force in that environment, is therefore a decision of its callers too:
  each application with a service agreement for the service there, holding or not. `check/3` reads
  the hosts it adds and those callers; it decides and records nothing. A promotion of an
  application, and one that adds no host, has none.

  The request keeps both (`adds_hosts`, `callers`), the approval reads them again under the
  environment's lock, and a person is told the callers as D-132 tells readers: by name those they
  may open there or whose promotions there they may approve, and the others once, with no count.
  """

  alias Ehos.Applications
  alias Ehos.Applications.{Application, ManifestVersion}
  alias Ehos.Environments.Environment
  alias Ehos.Promotions.Readers
  alias Ehos.Services.Agreements

  @typedoc """
  The hosts the candidate adds (`adds`) to those of the version in force there (`before`), and all
  of the candidate's (`after`), each `host:port`, and the applications with a service agreement
  there, by id and name.
  """
  @type outcome :: %{
          adds: [String.t()],
          before: [String.t()],
          after: [String.t()],
          callers: [%{id: Ecto.UUID.t(), name: String.t()}]
        }

  @doc "What a promotion that adds no host, or of an application, decides for no caller."
  @spec none() :: outcome()
  def none, do: %{adds: [], before: [], after: [], callers: []}

  @doc """
  What promoting `version`, a manifest version of `application`, to `environment` decides for the
  applications that call it there.
  """
  @spec check(Environment.t(), Application.t(), ManifestVersion.t()) :: outcome()
  def check(%Environment{} = environment, %Application{kind: :service} = service, version) do
    before =
      Map.get(
        Applications.egress_in_force([{service.id, environment.id}]),
        {service.id, environment.id},
        []
      )

    candidate = version |> ManifestVersion.authority() |> Applications.egress()

    case candidate -- before do
      [] ->
        %{none() | before: before, after: candidate}

      adds ->
        %{
          adds: Enum.sort(adds),
          before: before,
          after: candidate,
          callers: Agreements.callers(service.id, environment.id)
        }
    end
  end

  def check(_environment, _application, _version), do: none()

  @doc "The ids of the callers, sorted, as a promotion keeps them."
  @spec ids(outcome()) :: [Ecto.UUID.t()]
  def ids(%{callers: callers}), do: callers |> Enum.map(& &1.id) |> Enum.sort()

  @doc """
  The hosts or the callers in `outcome` that a promotion did not keep when it was requested:
  `[]` when the approval decides for the same as the request.
  """
  @spec unkept(outcome(), [String.t()], [Ecto.UUID.t()]) :: [String.t()]
  def unkept(outcome, kept_hosts, kept_callers),
    do: (outcome.adds -- kept_hosts) ++ (ids(outcome) -- kept_callers)

  @doc """
  The callers in `outcome` named for `scope` in `environment`: by name, in order, those it may see,
  and "an application you may not open" once at the end where there are others.
  """
  @spec named(term(), Environment.t(), outcome()) :: [String.t()]
  def named(scope, environment, outcome) do
    seen = Readers.seen(scope, environment, ids(outcome))
    {open, hidden} = Enum.split_with(outcome.callers, &MapSet.member?(seen, &1.id))
    Enum.map(open, & &1.name) ++ if(hidden == [], do: [], else: [Readers.hidden()])
  end

  @doc """
  What the audit record keeps of the check for `scope`, who acted: the hosts added, the ids of the
  callers it may see, and whether there are others. Never a name of another application, nor a
  count of those it may not see.
  """
  @spec recorded(term(), Environment.t(), outcome()) :: map()
  def recorded(scope, environment, outcome) do
    seen = Readers.seen(scope, environment, ids(outcome))
    {open, hidden} = outcome |> ids() |> Enum.split_with(&MapSet.member?(seen, &1))
    %{"adds" => outcome.adds, "applications" => open, "hidden" => hidden != []}
  end
end
