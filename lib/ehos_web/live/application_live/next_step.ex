defmodule EhosWeb.ApplicationLive.NextStep do
  @moduledoc """
  The next step of an application's newest build on its way to production, on the Overview and
  the Promotions tab: once CI has registered a build, a person sees at the top of the page where
  it is, and the one action that takes it further, without looking for it in the list of
  versions.

  The newest build is the newest the list of versions shows that is not of a pull request: a
  pull request's build goes to its own preview. `step/3` says where that build is from the rows of
  `EhosWeb.ApplicationLive.Versions.rows/2` and `Ehos.Promotions.overview/3`; `card/1` draws it.
  Nothing is drawn when every production environment the reader acts in runs it, or when the
  reader can do nothing with it.
  """

  use EhosWeb, :html

  import EhosWeb.SourceComponents, only: [build_title: 1, build_line: 1, pull_request?: 1]

  @typedoc "Where the newest build is, and what takes it further."
  @type t ::
          {:deploy, map()}
          | {:starting, map(), String.t()}
          | {:promote, map(), map(), map()}
          | {:candidate, map(), String.t()}
          | {:waits, map(), map(), map()}
          | {:approved, map(), map()}
          | nil

  @doc """
  The step of the newest build in `rows`, from `overview`; `targets` is where the reader may
  deploy a build, or `:none`, or a function that reads it, called only when the build runs
  nowhere; and `promotable` the production environments where they may ask to promote one.
  """
  @spec step([map()], map(), keyword()) :: t()
  def step(rows, overview, opts) do
    targets = Keyword.fetch!(opts, :targets)
    promotable = Keyword.fetch!(opts, :promotable)

    case Enum.find(rows, &(&1.build && not pull_request?(&1.build.ref))) do
      nil -> nil
      row -> row_step(row, overview, targets, promotable)
    end
  end

  @doc """
  The production environments of `overview` where `scope`'s person may ask to promote a version
  of `application` (D-105).
  """
  @spec promotable(Ehos.Accounts.Scope.t(), map(), map()) :: [map()]
  def promotable(scope, application, overview) do
    Enum.filter(
      overview.production,
      &Ehos.Authority.allowed?(
        scope.person,
        "ehos.application.deploy",
        {:application, application.id, &1.id}
      )
    )
  end

  defp row_step(row, overview, targets, promotable) do
    # The production environments whose state the reader knows and that do not run the build.
    behind =
      Enum.filter(overview.production, fn environment ->
        match?(%{known: true}, overview.way[environment.id]) and
          {:in_production, environment} not in row.production
      end)

    deployed? = row.lines != [] or row.production != []

    if behind == [] and deployed?,
      do: nil,
      else: further(row, overview, behind, promotable) || first_deploy(row, deployed?, targets)
  end

  # The step of a build that runs somewhere: approved, waiting, to promote, a candidate, starting.
  defp further(row, overview, behind, promotable) do
    candidates = for {:candidate, _name, candidate} <- row.lines, do: candidate
    starting = for {:deploying, name} <- row.lines, do: name
    approved = for {:approved, environment, _starting} <- row.production, do: environment

    cond do
      approved != [] -> {:approved, row, hd(approved)}
      waits = waiting(overview, candidates, behind) -> Tuple.insert_at(waits, 1, row)
      promote = promotion(candidates, behind, promotable) -> Tuple.insert_at(promote, 1, row)
      true -> trying(row, candidates, starting)
    end
  end

  # A candidate the reader may not promote further, or a deployment that starts.
  defp trying(row, [candidate | _], _starting), do: {:candidate, row, candidate.environment.name}
  defp trying(row, [], [name | _]), do: {:starting, row, name}
  defp trying(_row, [], []), do: nil

  defp first_deploy(row, false = _deployed?, targets),
    do: if(deployable?(targets), do: {:deploy, row})

  defp first_deploy(_row, true = _deployed?, _targets), do: nil

  defp deployable?(targets) when is_function(targets, 0), do: deployable?(targets.())
  defp deployable?(targets), do: targets != :none

  # A promotion of one of the build's candidates that waits for approval to an environment behind.
  defp waiting(overview, candidates, behind) do
    ids = MapSet.new(candidates, & &1.deployment.id)

    Enum.find_value(overview.waiting, fn waiting ->
      environment = Enum.find(behind, &(&1.id == waiting.promotion.environment_id))

      if environment && MapSet.member?(ids, waiting.promotion.candidate_id) && not waiting.stale,
        do: {:waits, waiting, environment}
    end)
  end

  # The first candidate of the build and the first environment behind where the reader may ask.
  defp promotion([candidate | _], behind, promotable) do
    case Enum.find(behind, &(&1 in promotable)) do
      nil -> nil
      environment -> {:promote, candidate, environment}
    end
  end

  defp promotion([], _behind, _promotable), do: nil

  attr :application, :map, required: true
  attr :step, :any, required: true, doc: "what `step/3` gives"

  attr :promote, :atom,
    values: [:request, :link],
    default: :link,
    doc: ":request asks for the promotion on this page; :link opens the Promotions tab"

  @doc "The card of the newest build's next step, or nothing."
  @spec card(map()) :: Phoenix.LiveView.Rendered.t()
  def card(%{step: nil} = assigns), do: ~H""

  def card(assigns) do
    assigns = assign(assigns, :row, elem(assigns.step, 1))

    ~H"""
    <section
      id="next-step"
      aria-labelledby="next-step-title"
      class="flex flex-wrap items-center justify-between gap-x-6 gap-y-3 rounded-lg border border-accent-border bg-surface-1 px-4 py-3.5"
    >
      <div class="min-w-0 space-y-0.5">
        <h2 id="next-step-title" class="text-[13px] text-fg-tertiary">
          Newest build · <.time_ago at={@row.at} />
        </h2>
        <p class="text-[14px] text-fg [overflow-wrap:anywhere]">{build_title(@row.build)}</p>
        <p class="font-mono text-xs text-fg-tertiary">{build_line(@row.build)}</p>
        <p id="next-step-said" class="pt-1 text-[13px] text-fg-secondary">
          <.said step={@step} />
        </p>
      </div>
      <.action application={@application} step={@step} promote={@promote} />
    </section>
    """
  end

  attr :step, :any, required: true

  defp said(%{step: {:deploy, _row}} = assigns), do: ~H"It runs in no environment yet."

  defp said(%{step: {:starting, _row, name}} = assigns) do
    assigns = assign(assigns, :name, name)
    ~H"It starts in {@name}."
  end

  defp said(%{step: {:promote, _row, candidate, _environment}} = assigns) do
    assigns = assign(assigns, :name, candidate.environment.name)
    ~H"It runs as a candidate in {@name}. Ask to promote it when you have tried it."
  end

  defp said(%{step: {:candidate, _row, name}} = assigns) do
    assigns = assign(assigns, :name, name)

    ~H"""
    It runs as a candidate in {@name}. A person who can deploy to production asks to promote it.
    """
  end

  defp said(%{step: {:waits, _row, _waiting, environment}} = assigns) do
    assigns = assign(assigns, :name, environment.name)
    ~H"Its promotion to {@name} waits for approval."
  end

  defp said(%{step: {:approved, _row, environment}} = assigns) do
    assigns = assign(assigns, :name, environment.name)
    ~H"Its promotion is approved. It starts in {@name}."
  end

  attr :application, :map, required: true
  attr :step, :any, required: true
  attr :promote, :atom, required: true

  defp action(%{step: {:deploy, row}} = assigns) do
    assigns = assign(assigns, :row, row)

    ~H"""
    <.button
      id="next-step-deploy"
      variant="primary"
      navigate={~p"/applications/#{@application.name}/promotions/deploy?#{[build: @row.build.id]}"}
    >
      Deploy it
    </.button>
    """
  end

  defp action(%{step: {:promote, row, candidate, environment}, promote: :request} = assigns) do
    assigns = assign(assigns, row: row, candidate: candidate, environment: environment)

    ~H"""
    <.button
      id="next-step-promote"
      variant="primary"
      phx-click="request"
      phx-value-candidate={@candidate.deployment.id}
      phx-value-environment={@environment.name}
    >
      Ask to promote it to {@environment.name}
    </.button>
    """
  end

  defp action(%{step: {:promote, row, _candidate, environment}} = assigns) do
    assigns = assign(assigns, row: row, environment: environment)

    ~H"""
    <.button
      id="next-step-promote"
      variant="primary"
      navigate={~p"/applications/#{@application.name}/promotions" <> "#build-#{@row.build.id}"}
    >
      Promote it to {@environment.name}
    </.button>
    """
  end

  defp action(%{step: {:waits, _row, waiting, _environment}} = assigns) do
    assigns = assign(assigns, :waiting, waiting)

    ~H"""
    <.button
      id="next-step-review"
      navigate={~p"/applications/#{@application.name}/promotions/#{@waiting.promotion.id}"}
    >
      Review the promotion
    </.button>
    """
  end

  defp action(assigns), do: ~H""
end
