defmodule EhosWeb.ApplicationLive.Versions do
  @moduledoc """
  The list of versions of the tab Promotions of an application (D-235): one row for each build, and
  for each candidate a person deployed by hand with no build, each with where it is on the path to
  production and the one action for that step; and one sentence for each production environment.

  `rows/2` joins what the tab read, the builds and `Ehos.Promotions.overview/3`, into rows;
  `versions/1` draws them. Production's side of a row, and the old builds that run there, are told
  only to a person who acts in that environment, as the overview tells them (#802).
  """

  use EhosWeb, :html

  import EhosWeb.ApplicationLive.Format
  import EhosWeb.EnvironmentComponents, only: [removal: 1]
  import EhosWeb.SourceComponents

  alias Ehos.Builds

  @typedoc """
  One line of a row in an ephemeral environment: a deployment there that is still starting, or a
  candidate, as the overview lists it.
  """
  @type line :: {:deploying, String.t()} | {:candidate, String.t(), map()}

  @typedoc """
  A row: its DOM id, its build or the deployment by hand it stands for, when it was registered or
  deployed, its lines in ephemeral environments, and production's side, as the reader may know it.
  """
  @type row :: %{
          id: String.t(),
          build: map() | nil,
          deployment: map() | nil,
          by: String.t() | nil,
          at: DateTime.t(),
          lines: [line()],
          production: [{:in_production, map()} | {:approved, map(), map()}]
        }

  @doc """
  The rows of the list, newest first, from `builds`, the builds the reader may read filtered by
  `ref`, the newest `Ehos.Builds.list_limit/0` of them; `running`, the names of the ephemeral
  environments each build is in force in, by its id; and `overview`, as
  `Ehos.Promotions.overview/3` reads it. A build that runs as a candidate, or that runs or starts in
  a production environment the reader acts in, is a row however old; one of another ref than `ref`
  is not.
  A candidate by hand is a row only when no ref is chosen.
  """
  @spec rows([map()], keyword()) :: [row()]
  def rows(builds, opts) do
    ref = Keyword.fetch!(opts, :ref)
    running = Keyword.fetch!(opts, :running)
    overview = Keyword.fetch!(opts, :overview)

    {built, by_hand} = Enum.split_with(overview.candidates, &is_binary(&1.deployment.build_id))
    by_build = Enum.group_by(built, & &1.deployment.build_id)

    production_builds =
      for environment <- overview.production,
          step <- [overview.way[environment.id]],
          %{id: _} = build <- [
            step.running && step.running.build,
            step.starting && step.starting.candidate.build
          ],
          do: build

    build_rows =
      (builds ++ Enum.map(built, & &1.deployment.build) ++ production_builds)
      |> Enum.uniq_by(& &1.id)
      |> Enum.filter(&(ref == nil or &1.ref == ref))
      |> Enum.map(&build_row(&1, Map.get(by_build, &1.id, []), running, overview))

    hand_rows = if ref == nil, do: Enum.map(by_hand, &hand_row(&1, overview)), else: []

    Enum.sort_by(build_rows ++ hand_rows, & &1.at, {:desc, DateTime})
  end

  defp build_row(build, candidates, running, overview) do
    names =
      Enum.uniq(Map.get(running, build.id, []) ++ Enum.map(candidates, & &1.environment.name))

    lines =
      for name <- names do
        case Enum.find(candidates, &(&1.environment.name == name)) do
          nil -> {:deploying, name}
          candidate -> {:candidate, name, candidate}
        end
      end

    %{
      id: "build-#{build.id}",
      build: build,
      deployment: nil,
      by: nil,
      at: build.registered_at,
      lines: lines,
      production: production_side(overview, &(&1.build_id == build.id))
    }
  end

  defp hand_row(candidate, overview) do
    deployment = candidate.deployment

    same? = fn other ->
      other.id == deployment.id or
        (is_nil(other.build_id) and other.image_digest == deployment.image_digest and
           other.manifest_digest == deployment.manifest_digest)
    end

    %{
      id: "candidate-#{deployment.id}",
      build: nil,
      deployment: deployment,
      by: candidate.by,
      at: deployment.inserted_at,
      lines: [{:candidate, candidate.environment.name, candidate}],
      production: production_side(overview, same?)
    }
  end

  # Production's side of a row, for each production environment the reader acts in: whether it
  # runs the row's version, or whether an approved promotion of one of its candidates is starting
  # there.
  defp production_side(overview, same?) do
    for environment <- overview.production,
        way = overview.way[environment.id],
        mark <- marks(environment, way, same?),
        do: mark
  end

  defp marks(environment, %{running: running, starting: starting}, same?) do
    approved =
      if starting && same?.(starting.candidate),
        do: [{:approved, environment, starting}],
        else: []

    in_production = if running && same?.(running), do: [{:in_production, environment}], else: []
    approved ++ in_production
  end

  attr :application, :map, required: true
  attr :rows, :list, required: true
  attr :refs, :list, required: true
  attr :ref, :string, default: nil
  attr :targets, :any, required: true, doc: "where a build may be deployed, or `:none`"

  attr :removable, :any,
    required: true,
    doc: "the names of the environments the reader may remove"

  attr :removing, :string, default: nil, doc: "the one whose typed removal is open"
  attr :removal_refused, :any, default: nil, doc: "why the name typed for it was refused"
  attr :by_hand?, :boolean, default: false, doc: "whether the reader may deploy an image by hand"
  attr :overview, :map, required: true, doc: "as `Ehos.Promotions.overview/3` reads it"

  attr :promotable, :list,
    required: true,
    doc: "the production environments the reader deploys to"

  attr :review_path, :any, required: true, doc: "the address of a promotion's review, by its id"
  slot :notice, doc: "a notice about a request for a promotion, above the list"

  @doc """
  The versions of the application, newest first, each with its step and its action: deploy it to
  an ephemeral environment, remove one it runs in, promote a candidate, review a promotion that
  waits, or the mark of a production environment that runs it.
  """
  @spec versions(map()) :: Phoenix.LiveView.Rendered.t()
  def versions(assigns) do
    ~H"""
    <.table_card id="builds" title="Versions" count={length(@rows)}>
      <:description>
        A version is a build of {@application.name}, an image that its pipeline or a person
        registered, or an image that a person deployed by hand. Deploy a build to an ephemeral
        environment and try it at its address. The deployment there is then a candidate. Ask for
        its promotion to production. This list shows the {Builds.list_limit()} newest builds, and
        each build that runs as a candidate, the newest first.
      </:description>
      <:actions :if={@refs != []}>
        <.form for={to_form(%{"ref" => @ref || ""})} id="builds-filter" phx-change="filter_builds">
          <.input
            type="select"
            name="ref"
            aria-label="Ref"
            value={@ref || ""}
            options={[{"All refs", ""} | Enum.map(@refs, &{visible(&1), &1})]}
          />
        </.form>
      </:actions>
      <:form :if={@removing || @notice != []}>
        {render_slot(@notice)}
        <.removal
          :if={@removing}
          id="removing"
          name={@removing}
          refused={EhosWeb.EnvironmentsLive.refused_name(@removal_refused, @removing)}
        />
      </:form>
      <:empty>
        <span id="no-builds">
          <%= cond do %>
            <% @ref && @refs != [] -> %>
              No builds from {visible(@ref)}. Select another ref, or All refs.
            <% @ref -> %>
              No builds from {visible(@ref)}.
            <% true -> %>
              No versions. A version shows here when the pipeline of {@application.name}, or a person, registers an image.
          <% end %>
        </span>
      </:empty>
      <:foot :if={@by_hand?}>
        <.link
          id="deploy-by-hand"
          navigate={~p"/applications/#{@application.name}/promotions/deploy"}
          class="underline"
        >
          Deploy an image by hand
        </.link>
      </:foot>
      <.table id="builds-list" rows={@rows} row_id={& &1.id} align="middle">
        <:col :let={row} label="Version">
          <.version row={row} />
        </:col>
        <:col :let={row} label="Step">
          <.step
            application={@application}
            row={row}
            overview={@overview}
            review_path={@review_path}
          />
        </:col>
        <:col :let={row} label="Registered">
          <span class="eh-record whitespace-nowrap">{at(row.at)}</span>
          <span
            :if={row.build && row.build.registered_by_person}
            class="block text-xs text-fg-secondary"
          >
            by {row.build.registered_by_person.email}
          </span>
        </:col>
        <:action
          :let={row}
          :if={@targets != :none or @promotable != [] or MapSet.size(@removable) > 0}
        >
          <.actions
            application={@application}
            row={row}
            targets={@targets}
            removable={@removable}
            overview={@overview}
            promotable={@promotable}
          />
        </:action>
        <:detail :let={row}>
          <.details application={@application} row={row} />
        </:detail>
      </.table>
    </.table_card>
    """
  end

  attr :row, :map, required: true

  # What the version is, in two short lines, and the control that opens the rest under the row.
  defp version(%{row: %{build: %{} = build}} = assigns) do
    assigns = assign(assigns, :build, build)

    ~H"""
    <.build_summary id={"build-summary-#{@build.id}"} build={@build} />
    <.detail_toggle for={@row.id}>
      <span class="text-xs">Details</span>
    </.detail_toggle>
    """
  end

  defp version(assigns) do
    ~H"""
    <span class="block font-mono text-xs">{short(@row.deployment.image_digest)}</span>
    <span class="block text-xs text-fg-tertiary">Deployed by hand, with no build</span>
    <.detail_toggle for={@row.id}>
      <span class="text-xs">Details</span>
    </.detail_toggle>
    """
  end

  attr :application, :map, required: true
  attr :row, :map, required: true

  # What a version says of itself in full: what GitHub's token named, what was stated, its image.
  defp details(%{row: %{build: %{} = build}} = assigns) do
    assigns = assign(assigns, :build, build)

    ~H"""
    <.build_details id={"build-source-#{@build.id}"} build={@build}>
      <h3 class={details_heading()}>Image</h3>
      <dl class={details_list()}>
        <dt class="text-fg-tertiary">Reference</dt>
        <dd class="font-mono text-xs break-all">{visible(@build.image)}</dd>
        <%!-- D-175: a utility service's description of its API, as it came, never rendered. --%>
        <dt :if={@build.openapi_path} class="text-fg-tertiary">API</dt>
        <dd :if={@build.openapi_path}>
          <a
            id={"build-openapi-#{@build.id}"}
            href={~p"/applications/#{@application.name}/builds/#{@build.id}/openapi"}
            download
            class="underline"
          >
            Download {@build.openapi_path}
          </a>
        </dd>
      </dl>
    </.build_details>
    """
  end

  defp details(assigns) do
    ~H"""
    <.origin
      id={"candidate-source-#{@row.deployment.id}"}
      deployment={@row.deployment}
      by={@row.by}
    />
    """
  end

  attr :application, :map, required: true
  attr :row, :map, required: true
  attr :overview, :map, required: true
  attr :review_path, :any, required: true

  # Where the version is on the way to production: text and links only; what the reader can do
  # about it is at the end of the row.
  defp step(assigns) do
    ~H"""
    <%!-- D-156: where it runs, so a person sees what holds each ephemeral environment. --%>
    <div id={step_id(@row)} class="space-y-2">
      <span
        :if={@row.lines == [] and @row.production == []}
        class="block text-fg-tertiary"
      >
        Registered
      </span>
      <div :for={{kind, name, _} = line <- Enum.map(@row.lines, &triple/1)} class="space-y-0.5">
        <span class="block">
          {if(kind == :deploying, do: "Deploying to", else: "Candidate in")}
          <.link
            navigate={~p"/applications/#{@application.name}/environments/#{name}"}
            class="font-mono underline"
          >
            {name}
          </.link>
        </span>
        <.candidate
          :if={kind == :candidate}
          candidate={elem(line, 2)}
          overview={@overview}
          review_path={@review_path}
        />
      </div>
      <%= for mark <- @row.production do %>
        <%= case mark do %>
          <% {:in_production, environment} -> %>
            <.badge id={"in-production-#{@row.id}-#{environment.name}"} kind={:accent}>
              Runs in {environment.name}
            </.badge>
          <% {:approved, environment, promotion} -> %>
            <.link
              id={"approved-#{@row.id}-#{environment.name}"}
              patch={@review_path.(promotion.id)}
              class="block underline"
            >
              Approved, deploying to {environment.name}
            </.link>
        <% end %>
      <% end %>
    </div>
    """
  end

  attr :candidate, :map, required: true
  attr :overview, :map, required: true
  attr :review_path, :any, required: true

  # A candidate's address, to try it, and for each production environment the review of the
  # promotion that waits for it (D-105).
  defp candidate(assigns) do
    ~H"""
    <.link
      :for={address <- @candidate.addresses}
      href={address}
      target="_blank"
      rel="noopener noreferrer"
      class="block text-xs underline [overflow-wrap:anywhere]"
    >
      {String.replace_prefix(address, "https://", "")}
    </.link>
    <%= for environment <- @overview.production,
          waiting <- [waiting_for(@overview, @candidate.deployment.id, environment.id)],
          waiting do %>
      <.link
        id={"waiting-#{@candidate.deployment.id}-#{environment.name}"}
        patch={@review_path.(waiting.promotion.id)}
        class="block underline"
      >
        Review its promotion to {environment.name}
      </.link>
    <% end %>
    """
  end

  attr :application, :map, required: true
  attr :row, :map, required: true
  attr :targets, :any, required: true
  attr :removable, :any, required: true
  attr :overview, :map, required: true
  attr :promotable, :list, required: true

  # The actions for the version's step, at the end of the row, one under another: "Promote" where
  # the reader may deploy to production and no request waits (D-105), "Remove" for an ephemeral
  # environment the reader may remove (#1221), or "Deploy" for a build that runs in none of those.
  # The deploy page asks where, and previews it first.
  defp actions(assigns) do
    %{row: row, overview: overview} = assigns

    promotions =
      for {:candidate, name, candidate} <- row.lines,
          environment <- overview.production,
          waiting <- [waiting_for(overview, candidate.deployment.id, environment.id)],
          environment in assigns.promotable and (is_nil(waiting) or waiting.stale),
          do: {name, candidate, environment}

    removals = for name <- line_names(row), MapSet.member?(assigns.removable, name), do: name
    deploy? = assigns.targets != :none and row.build != nil and removals == []

    assigns =
      assign(assigns,
        menu: "actions-#{row.id}",
        promotions: promotions,
        removals: removals,
        deploy?: deploy?
      )

    ~H"""
    <div
      :if={@promotions != [] or @removals != [] or @deploy?}
      id={"#{@menu}-place"}
      phx-hook=".RowMenu"
      class="flex justify-end"
    >
      <button
        type="button"
        id={@menu}
        popovertarget={"#{@menu}-menu"}
        class="btn btn-secondary whitespace-nowrap"
      >
        Actions <.icon name="hero-chevron-down" class="size-3.5" />
      </button>
      <div
        id={"#{@menu}-menu"}
        popover
        class="fixed inset-auto m-0 min-w-44 rounded-md border border-line-soft bg-surface-2 p-1.25 text-left"
      >
        <%= for {from, candidate, environment} <- @promotions do %>
          <button
            type="button"
            id={"promote-#{candidate.deployment.id}-#{environment.name}"}
            popovertarget={"#{@menu}-menu"}
            popovertargetaction="hide"
            phx-click="request"
            phx-value-candidate={candidate.deployment.id}
            phx-value-environment={environment.name}
            class={item_class()}
          >
            <.icon name="hero-arrow-up-circle" class="size-4" /> Promote {from} to {environment.name}
          </button>
        <% end %>
        <.link
          :if={@deploy?}
          id={"deploy-build-#{@row.build.id}"}
          navigate={
            ~p"/applications/#{@application.name}/promotions/deploy?#{[build: @row.build.id]}"
          }
          class={item_class()}
        >
          <.icon name="hero-rocket-launch" class="size-4" /> Deploy build
        </.link>
        <%= for name <- @removals do %>
          <button
            type="button"
            id={"remove-#{@row.id}-#{name}"}
            popovertarget={"#{@menu}-menu"}
            popovertargetaction="hide"
            phx-click="choose_removal"
            phx-value-name={name}
            class={[item_class(), "text-error-ink! hover:bg-error-soft!"]}
          >
            <.icon name="hero-trash" class="size-4" /> Remove {name}
          </button>
        <% end %>
      </div>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".RowMenu">
        // A row's menu opens in the page's top layer, out of the table that would clip it. CSS
        // anchor positioning is not in every browser the console supports, so it is placed under
        // its button each time it opens, and again when the page changes it while open. A scroll
        // or a resize closes it, since it would stay where it was.
        export default {
          mounted() {
            this.menu = this.el.querySelector("[popover]")
            this.button = this.el.querySelector("button[popovertarget]")
            this.close = () => this.menu.hidePopover()
            // Measured once it is shown, since a hidden menu has no height.
            this.menu.addEventListener("toggle", (event) => {
              if (event.newState === "open") this.place()
            })
            this.menu.addEventListener("beforetoggle", (event) => {
              if (event.newState === "open") {
                this.place()
                window.addEventListener("scroll", this.close, {capture: true, once: true})
                window.addEventListener("resize", this.close, {once: true})
              } else {
                window.removeEventListener("scroll", this.close, {capture: true})
                window.removeEventListener("resize", this.close)
              }
            })
          },
          updated() {
            if (this.menu.matches(":popover-open")) this.place()
          },
          destroyed() {
            window.removeEventListener("scroll", this.close, {capture: true})
            window.removeEventListener("resize", this.close)
          },
          // Under the button, or above it where the window has no room below.
          place() {
            const button = this.button.getBoundingClientRect()
            const below = button.bottom + 4
            const height = this.menu.offsetHeight
            const above = button.top - 4 - height
            const top = below + height <= window.innerHeight ? below : Math.max(4, above)
            this.menu.style.top = `${top}px`
            this.menu.style.right = `${document.documentElement.clientWidth - button.right}px`
          }
        }
      </script>
    </div>
    """
  end

  defp item_class,
    do:
      "flex w-full items-center gap-2.5 whitespace-nowrap rounded-sm px-2.25 py-2 text-[13px] " <>
        "text-fg-secondary transition-colors duration-200 hover:bg-surface-3 hover:text-fg"

  defp line_names(row), do: Enum.map(row.lines, &elem(&1, 1))

  attr :application, :map, required: true
  attr :overview, :map, required: true
  attr :review_path, :any, required: true

  @doc """
  One sentence for each production environment: which version runs there and which promotion
  waits for approval, to a person who acts there; to anyone else, that EHOS shows its state only
  to such a person, and which promotion waits.
  """
  @spec production(map()) :: Phoenix.LiveView.Rendered.t()
  def production(assigns) do
    ~H"""
    <div :if={@overview.production != []} id="production" class="space-y-1 text-sm">
      <p :for={environment <- @overview.production} id={"production-#{environment.name}"}>
        <%= case @overview.way[environment.id] do %>
          <% %{known: false} -> %>
            EHOS shows the state of {environment.name} only to a person who can deploy, register
            or approve there.
          <% %{running: nil} -> %>
            {environment.name} runs no version of {@application.name}.
          <% %{running: running} = step -> %>
            <span class="text-fg-secondary">{environment.name} runs</span>
            <.running application={@application} running={running} by={step.running_by} />
        <% end %>
        <%= case waiting_to(@overview, environment.id) do %>
          <% nil -> %>
          <% waiting -> %>
            <.link
              id={"waits-in-#{environment.name}"}
              patch={@review_path.(waiting.promotion.id)}
              class="underline"
            >
              A promotion of {short(waiting.promotion.image_digest)} waits for approval.
            </.link>
        <% end %>
      </p>
    </div>
    """
  end

  attr :application, :map, required: true
  attr :running, :map, required: true
  attr :by, :string, default: nil

  # What a production environment runs: the title its run stated, linked to its row, with its
  # branch and commit; or the image, deployed by hand; then when it was last deployed there, and by
  # whom, which a rotation there also is.
  defp running(%{running: %{build: %{} = build}} = assigns) do
    assigns = assign(assigns, :build, build)

    ~H"""
    <%!-- To its row with no ref chosen, where every build that runs in production is listed. --%>
    <.link
      patch={~p"/applications/#{@application.name}/promotions" <> "#build-#{@build.id}"}
      class="text-fg underline"
    >
      {build_title(@build)}
    </.link>
    <%!-- Unformatted, so no space comes before the comma of `since/1`. --%>
    <span phx-no-format><span class="font-mono text-xs text-fg-tertiary">({build_line(@build)})</span><.since running={@running} by={@by} /></span>
    """
  end

  defp running(assigns) do
    ~H"""
    the image <span class="font-mono text-xs">{short(@running.image_digest)}</span>, which a
    person deployed by <span phx-no-format>hand<.since running={@running} by={@by} /></span>
    """
  end

  attr :running, :map, required: true
  attr :by, :string, default: nil

  defp since(assigns) do
    ~H"""
    <span class="text-fg-secondary" phx-no-format>, deployed there {at(@running.inserted_at)}<span :if={@by}> by {@by}</span>.</span>
    """
  end

  defp step_id(%{build: %{id: id}}), do: "build-running-#{id}"
  defp step_id(%{deployment: %{id: id}}), do: "candidate-step-#{id}"

  # Whether the reader may remove an ephemeral environment the row's build runs in.
  defp triple({:deploying, name}), do: {:deploying, name, nil}
  defp triple(line), do: line

  # The promotion of the candidate waiting there, which its line links instead of a new request.
  defp waiting_for(overview, candidate_id, environment_id) do
    Enum.find(
      overview.waiting,
      &(&1.promotion.candidate_id == candidate_id and
          &1.promotion.environment_id == environment_id)
    )
  end

  defp waiting_to(overview, environment_id),
    do: Enum.find(overview.waiting, &(&1.promotion.environment_id == environment_id))

  defp short("sha256:" <> hex), do: "sha256:" <> String.slice(hex, 0, 12)
  defp short(other), do: other
end
