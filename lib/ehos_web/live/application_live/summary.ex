defmodule EhosWeb.ApplicationLive.Summary do
  @moduledoc """
  The cards of an application's Overview: what runs in production, what waits for a decision, and
  the ephemeral environments in one line each. Each card leads to the tab that holds the whole of
  it, so the Overview repeats no list of another tab.
  """

  use EhosWeb, :html

  import EhosWeb.ApplicationLive.Format
  import EhosWeb.SourceComponents

  alias EhosWeb.ApplicationLive.Versions

  attr :application, :map, required: true
  attr :overview, :map, required: true, doc: "what `Ehos.Promotions.overview/3` gives"

  @doc """
  What each production environment the reader may see runs, as the tab Promotions says it, and a
  link to that tab.
  """
  @spec in_production(map()) :: Phoenix.LiveView.Rendered.t()
  def in_production(assigns) do
    ~H"""
    <.table_card
      id="in-production"
      title="Production environments"
      count={length(@overview.production)}
    >
      <:description>
        The version of {@application.name} that runs in each production environment now. Only a
        promotion brings a new version there.
      </:description>
      <:empty>
        No production environment. A production environment shows here when an administrator makes
        one.
      </:empty>
      <Versions.production
        application={@application}
        overview={@overview}
        review_path={&~p"/applications/#{@application.name}/promotions/#{&1}"}
      />
      <:foot>
        <.link
          id="in-production-promotions"
          navigate={~p"/applications/#{@application.name}/promotions"}
          class="underline"
        >
          All versions and promotions
        </.link>
      </:foot>
    </.table_card>
    """
  end

  attr :application, :map, required: true
  attr :overview, :map, required: true, doc: "what `Ehos.Promotions.overview/3` gives"

  @doc """
  The promotions that wait for approval, and the candidates that run in an ephemeral environment
  with no promotion asked for: what waits for a person to decide. Nothing when nothing waits.
  """
  @spec waiting(map()) :: Phoenix.LiveView.Rendered.t()
  def waiting(assigns) do
    %{waiting: waiting, candidates: candidates, production: production} = assigns.overview
    asked = MapSet.new(waiting, &{&1.promotion.candidate_id, &1.promotion.environment_id})

    # A candidate waits for a decision while a production environment has no promotion of it.
    assigns =
      assign(
        assigns,
        :candidates,
        Enum.filter(
          candidates,
          fn candidate ->
            Enum.any?(production, &(not MapSet.member?(asked, {candidate.deployment.id, &1.id})))
          end
        )
      )

    ~H"""
    <.table_card
      :if={@overview.waiting != [] or @candidates != []}
      id="waiting"
      title="Waiting for a decision"
      count={length(@overview.waiting) + length(@candidates)}
    >
      <:description>
        The promotions of {@application.name} that wait for approval, and the candidates that a
        person can ask to promote.
      </:description>
      <:empty>Nothing waits.</:empty>
      <.table
        id="waiting-list"
        rows={
          Enum.map(@overview.waiting, &{:promotion, &1}) ++
            Enum.map(@candidates, &{:candidate, &1})
        }
        row_id={&waiting_id/1}
        align="middle"
      >
        <:col :let={item} label="Where">
          <span class="whitespace-nowrap font-mono text-fg">{waiting_where(@overview, item)}</span>
        </:col>
        <:col :let={item} label="Version">
          <%= case item do %>
            <% {:promotion, request} -> %>
              <span class="block font-mono text-xs">{short(request.promotion.image_digest)}</span>
              <span class="block text-xs text-fg-tertiary">
                Asked by <bdi>{request.requested_by || "a person"}</bdi>
              </span>
              <%!-- D-105: that production moved is told only to a person who acts there. --%>
              <span
                :if={request.stale and known?(@overview, request.promotion.environment_id)}
                class="block text-xs text-fg-secondary"
              >
                Production runs another version now, so nobody can approve this request as it is.
              </span>
            <% {:candidate, candidate} -> %>
              <bdi class="block text-fg [overflow-wrap:anywhere]">
                {candidate_name(candidate.deployment)}
              </bdi>
              <span class="block text-xs text-fg-tertiary">
                A candidate<span :if={candidate.by}> deployed by <bdi>{candidate.by}</bdi></span>
              </span>
          <% end %>
        </:col>
        <:col :let={item} label="When">
          <.time_ago at={waiting_at(item)} />
        </:col>
        <:col :let={item} label="">
          <%= case item do %>
            <% {:promotion, request} -> %>
              <.button
                id={"waiting-promotion-#{request.promotion.id}-review"}
                navigate={~p"/applications/#{@application.name}/promotions/#{request.promotion.id}"}
              >
                Review the promotion
              </.button>
            <% {:candidate, candidate} -> %>
              <.button
                id={"waiting-candidate-#{candidate.deployment.id}-promotions"}
                navigate={
                  ~p"/applications/#{@application.name}/promotions" <>
                    "#" <> version_row(candidate.deployment)
                }
              >
                Ask to promote
              </.button>
          <% end %>
        </:col>
      </.table>
    </.table_card>
    """
  end

  attr :application, :map, required: true

  attr :places, :list,
    required: true,
    doc: "each environment the reader may see, and what runs there"

  @doc """
  The ephemeral environments the reader may see, one line each: what runs there and when it
  expires, and a link to the tab Environments.
  """
  @spec ephemeral(map()) :: Phoenix.LiveView.Rendered.t()
  def ephemeral(assigns) do
    assigns =
      assign(assigns, :rows, Enum.filter(assigns.places, &(&1.environment.type == :ephemeral)))

    ~H"""
    <.table_card id="ephemeral" title="Ephemeral environments" count={length(@rows)}>
      <:description>
        Where a person tries a version of {@application.name} before its promotion.
      </:description>
      <:empty>
        No ephemeral environments that you can see. One shows here when a person deploys {@application.name} to it.
      </:empty>
      <ul class="divide-y divide-line-faint text-sm">
        <li :for={row <- @rows} id={"ephemeral-#{row.environment.name}"} class="px-4 py-3">
          <.link
            navigate={~p"/applications/#{@application.name}/environments/#{row.environment.name}"}
            class="font-mono underline"
          >
            {row.environment.name}
          </.link>
          <%= if row.deployment do %>
            runs <span class="font-mono text-xs">{short_image(row.deployment.image)}</span>
            <.badge>{row.deployment.state}</.badge>
          <% else %>
            <span class="text-fg-secondary">runs nothing.</span>
          <% end %>
          <span :if={row.environment.expires_at} class="text-fg-secondary">
            It expires {at(row.environment.expires_at)}.
          </span>
        </li>
      </ul>
      <:foot>
        <.link
          id="ephemeral-all"
          navigate={~p"/applications/#{@application.name}/environments"}
          class="underline"
        >
          All environments
        </.link>
      </:foot>
    </.table_card>
    """
  end

  defp waiting_id({:promotion, waiting}), do: "waiting-promotion-#{waiting.promotion.id}"
  defp waiting_id({:candidate, candidate}), do: "waiting-candidate-#{candidate.deployment.id}"

  defp waiting_where(overview, {:promotion, waiting}),
    do: "to " <> environment_name(overview, waiting.promotion.environment_id)

  defp waiting_where(_overview, {:candidate, candidate}), do: candidate.environment.name

  # The candidate's row on the Promotions tab: its build's, or its own when deployed by hand.
  defp version_row(%{build_id: id}) when is_binary(id), do: "build-#{id}"
  defp version_row(deployment), do: "candidate-#{deployment.id}"

  defp waiting_at({:promotion, waiting}), do: waiting.promotion.inserted_at
  defp waiting_at({:candidate, candidate}), do: candidate.deployment.inserted_at

  defp environment_name(overview, id),
    do: Enum.find_value(overview.production, "production", &(&1.id == id && &1.name))

  defp known?(overview, id), do: match?(%{known: true}, overview.way[id])

  defp short("sha256:" <> hex), do: "sha256:" <> String.slice(hex, 0, 12)
  defp short(other), do: other

  # A candidate's version: the title its run stated, or the image deployed by hand.
  defp candidate_name(%{build: %{} = build}), do: build_title(build)
  defp candidate_name(deployment), do: short_image(deployment.image)
end
