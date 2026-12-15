defmodule EhosWeb.SourceComponents do
  @moduledoc """
  Shows where a deployment came from, beside its digest (D-129): the GitHub run its credential was
  exchanged for, or what its deployer stated; and a build, what GitHub's token named of the run
  that registered it and what that run or its registrant stated (D-146). Who vouches for it is a
  label this module writes, from the kind EHOS set, never from the text that follows it; a
  statement's label names its stater as EHOS kept them; only a run's commit, pull request and run
  are linked, and only from the repository, the merge ref and the numeric run id its token named.
  """

  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: EhosWeb.Endpoint,
    router: EhosWeb.Router,
    statics: EhosWeb.static_paths()

  @github "https://github.com"

  attr :id, :string, required: true
  attr :source, :map, default: nil, doc: "a deployment's `source`, or nil"
  attr :by, :string, default: nil, doc: "who deployed it, for a stated source"

  @doc "A deployment's source, or nothing when it has none."
  @spec source(map()) :: Phoenix.LiveView.Rendered.t()
  def source(%{source: %{"kind" => "github_run"}} = assigns) do
    ~H"""
    <span id={@id} class="block text-xs text-fg-secondary" data-kind="github_run">
      <span class="font-mono uppercase tracking-[0.07em] text-[10px] text-fg-tertiary">
        From GitHub's token
      </span>
      <span class="block">
        <span class="font-mono">{visible(@source["repository"])}</span>
        <.ref_part repository={@source["repository"]} ref={@source["ref"]} />
      </span>
      <span :if={@source["commit"]} class="block">
        {if pull_request?(@source["ref"]), do: "test-merge commit", else: "commit"}
        <%= if url = commit_url(@source) do %>
          <a
            href={url}
            title={@source["commit"]}
            class="font-mono underline"
            target="_blank"
            rel="noopener noreferrer"
          >
            {short(@source["commit"])}
          </a>
        <% else %>
          <span class="font-mono break-all">{visible(@source["commit"])}</span>
        <% end %>
      </span>
      <span :if={url = run_url(@source)} class="block">
        deployed by
        <a href={url} class="underline" target="_blank" rel="noopener noreferrer">
          run {@source["run_id"]}{if @source["run_attempt"], do: ", attempt #{@source["run_attempt"]}"}
        </a>
      </span>
    </span>
    """
  end

  def source(%{source: %{"kind" => "stated"}} = assigns) do
    ~H"""
    <span id={@id} class="block text-xs text-fg-secondary" data-kind="stated">
      <span class="font-mono uppercase tracking-[0.07em] text-[10px] text-fg-tertiary">
        Stated by {@source["stated_by"] || @by || "its deployer"}
      </span>
      <span :if={@source["commit"]} class="block">
        commit <span class="font-mono break-all">{@source["commit"]}</span>
      </span>
      <span :if={@source["ref"]} class="block font-mono">{@source["ref"]}</span>
    </span>
    """
  end

  def source(assigns), do: ~H""

  attr :id, :string, required: true
  attr :deployment, :map, required: true, doc: "a deployment, its `build` loaded or not"
  attr :by, :string, default: nil, doc: "who deployed it, for a stated source"

  @doc """
  Where a deployment came from, wherever a version is listed (D-146): the build it was made from,
  when it was made from one and that is loaded; otherwise its source, as `source/1` shows it.
  """
  @spec origin(map()) :: Phoenix.LiveView.Rendered.t()
  def origin(%{deployment: %{build: %{id: _} = build}} = assigns) do
    assigns = assign(assigns, :build, build)

    ~H"""
    <.build id={@id} build={@build} />
    """
  end

  def origin(assigns) do
    ~H"""
    <.source id={@id} source={@deployment.source} by={@by} />
    """
  end

  @doc """
  Whether `origin/1` has anything to show of `deployment`: its source, or a build GitHub's token
  named or whose stater stated more than the commits before it.
  """
  @spec origin?(map()) :: boolean()
  def origin?(%{source: %{} = _source}), do: true
  def origin?(%{build: %{run_id: run_id}}) when is_integer(run_id), do: true

  def origin?(%{build: %{stated: %{} = stated}}),
    do: map_size(Map.delete(stated, "commits")) > 0

  def origin?(_deployment), do: false

  attr :id, :string, required: true

  attr :build, :map,
    required: true,
    doc: "an `Ehos.Builds.Build`, its `registered_by_person` loaded"

  @doc """
  A build (D-146): what GitHub's token named of its run, linked as a deployment's run is, and what
  the run or the person stated of its commit, under a label of its own and never linked.
  """
  @spec build(map()) :: Phoenix.LiveView.Rendered.t()
  def build(assigns) do
    ~H"""
    <span id={@id} class="block text-xs text-fg-secondary" data-kind="build">
      <%= if @build.run_id do %>
        <span class="font-mono uppercase tracking-[0.07em] text-[10px] text-fg-tertiary">
          From GitHub's token
        </span>
        <span class="block">
          <span class="font-mono">{visible(@build.repository)}</span>
          <.ref_part repository={@build.repository} ref={@build.ref} />
        </span>
        <span :if={@build.commit} class="block">
          {if pull_request?(@build.ref), do: "test-merge commit", else: "commit"}
          <%= if url = commit_url(%{"repository" => @build.repository, "commit" => @build.commit}) do %>
            <a
              href={url}
              title={@build.commit}
              class="font-mono underline"
              target="_blank"
              rel="noopener noreferrer"
            >
              {short(@build.commit)}
            </a>
          <% else %>
            <span class="font-mono break-all">{visible(@build.commit)}</span>
          <% end %>
        </span>
        <span
          :if={
            url =
              run_url(%{
                "repository" => @build.repository,
                "run_id" => @build.run_id,
                "run_attempt" => @build.run_attempt
              })
          }
          class="block"
        >
          built by
          <a href={url} class="underline" target="_blank" rel="noopener noreferrer">
            run {@build.run_id}{if @build.run_attempt, do: ", attempt #{@build.run_attempt}"}
          </a>
        </span>
      <% end %>
      <.stated id={"#{@id}-stated"} build={@build} />
    </span>
    """
  end

  attr :id, :string, required: true

  attr :build, :map,
    required: true,
    doc: "an `Ehos.Builds.Build`, its `registered_by_person` loaded"

  slot :inner_block, doc: "more about the build, such as its image, as `details_column/1`s"

  @doc """
  A build in full, where a row opens to show it (D-146): what GitHub's token named of its run, and
  what the run or the person stated of its commit, each a column of labelled fields, never
  linked when stated. The inner block adds the caller's columns.
  """
  @spec build_details(map()) :: Phoenix.LiveView.Rendered.t()
  def build_details(assigns) do
    # The commits stated before it are a promotion's to list, not a build's to show.
    assigns = assign(assigns, :stated, Map.delete(assigns.build.stated || %{}, "commits"))

    ~H"""
    <div
      id={@id}
      class="grid gap-x-8 gap-y-5 rounded-md border border-line-faint bg-surface-2 p-4 text-[13px] md:grid-cols-3"
      data-kind="build"
    >
      <.details_column :if={@build.run_id} id={"#{@id}-token"} heading="From GitHub's token">
        <dt class="text-fg-tertiary">Repository</dt>
        <dd class="font-mono [overflow-wrap:anywhere]">{visible(@build.repository)}</dd>
        <dt :if={@build.ref} class="text-fg-tertiary">Ref</dt>
        <dd :if={@build.ref} class="[overflow-wrap:anywhere]">
          <.ref_part repository={@build.repository} ref={@build.ref} after?={false} />
        </dd>
        <dt :if={@build.commit} class="text-fg-tertiary">
          {if pull_request?(@build.ref), do: "Test-merge commit", else: "Commit"}
        </dt>
        <dd :if={@build.commit}>
          <%= if url = commit_url(%{"repository" => @build.repository, "commit" => @build.commit}) do %>
            <a
              href={url}
              title={@build.commit}
              class="font-mono underline"
              target="_blank"
              rel="noopener noreferrer"
            >
              {short(@build.commit)}
            </a>
          <% else %>
            <span class="font-mono break-all">{visible(@build.commit)}</span>
          <% end %>
        </dd>
        <%= if url = run_url(%{"repository" => @build.repository, "run_id" => @build.run_id, "run_attempt" => @build.run_attempt}) do %>
          <dt class="text-fg-tertiary">Built by</dt>
          <dd>
            <a href={url} class="underline" target="_blank" rel="noopener noreferrer">
              run {@build.run_id}{if @build.run_attempt, do: ", attempt #{@build.run_attempt}"}
            </a>
          </dd>
        <% end %>
      </.details_column>
      <%!-- Each stated value isolated, so its direction cannot reorder EHOS's words beside it. --%>
      <.details_column
        :if={@stated != %{}}
        id={"#{@id}-stated"}
        heading={stater(@build)}
        kind="stated"
      >
        <dt :if={@stated["title"]} class="text-fg-tertiary">Title</dt>
        <dd :if={@stated["title"]} class="[overflow-wrap:anywhere]">
          <bdi>{@stated["title"]}</bdi>
        </dd>
        <dt :if={@stated["author"] || @stated["committed_at"]} class="text-fg-tertiary">
          Committed
        </dt>
        <dd :if={@stated["author"] || @stated["committed_at"]}>
          <bdi :if={@stated["author"]}>{@stated["author"]}</bdi><span :if={
            @stated["author"] && @stated["committed_at"]
          }>, </span><span :if={@stated["committed_at"]}>{committed(@stated["committed_at"])}</span>
        </dd>
        <dt :if={@stated["pull_request"]} class="text-fg-tertiary">Pull request</dt>
        <dd :if={@stated["pull_request"]} class="[overflow-wrap:anywhere]">
          {pull_request(@stated["pull_request"])}<span :if={@stated["pull_request"]["title"]}>:
              <bdi>{@stated["pull_request"]["title"]}</bdi></span>
        </dd>
        <dt :if={@stated["ref"]} class="text-fg-tertiary">Ref</dt>
        <dd :if={@stated["ref"]} class="font-mono [overflow-wrap:anywhere]">{@stated["ref"]}</dd>
        <dt :if={@stated["commit"]} class="text-fg-tertiary">Commit</dt>
        <dd :if={@stated["commit"]} class="font-mono break-all">{@stated["commit"]}</dd>
      </.details_column>
      {render_slot(@inner_block)}
    </div>
    """
  end

  attr :id, :string, default: nil
  attr :heading, :string, required: true
  attr :kind, :string, default: nil, doc: "the `data-kind` of the column, for a test"
  slot :inner_block, required: true, doc: "its fields, as `<dt>` and `<dd>` pairs"

  @doc """
  A column of `build_details/1`: a heading and labelled fields, for a column a caller adds too.

  ## Examples

      <.details_column heading="Image">
        <dt class="text-fg-tertiary">Reference</dt>
        <dd class="font-mono">{@image}</dd>
      </.details_column>
  """
  @spec details_column(map()) :: Phoenix.LiveView.Rendered.t()
  def details_column(assigns) do
    ~H"""
    <div id={@id} data-kind={@kind}>
      <h3 class="font-mono text-[10px] uppercase tracking-[0.07em] text-fg-tertiary">{@heading}</h3>
      <dl class="mt-2 grid grid-cols-[auto_1fr] gap-x-4 gap-y-1.5 text-fg">
        {render_slot(@inner_block)}
      </dl>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :build, :map, required: true, doc: "an `Ehos.Builds.Build`"
  attr :application, :string, default: nil, doc: "the name of the build's application, or nil"

  @doc """
  A build in one line, where a table has no room for all that `build/1` shows (#1210): the pull
  request, branch or tag GitHub's token named and its commit, short; or, for a build no run
  registered, what was stated of them. It links to the build in its application's Promotions tab, when
  the application is given, and its title holds the title its run or registrant stated.
  """
  @spec build_link(map()) :: Phoenix.LiveView.Rendered.t()
  def build_link(assigns) do
    assigns =
      assign(assigns,
        text: build_line(assigns.build),
        title: stated_title(assigns.build.stated || %{})
      )

    ~H"""
    <%= if @application do %>
      <.link
        id={@id}
        navigate={builds_path(@application, @build)}
        title={@title}
        class="whitespace-nowrap font-mono text-xs underline"
        data-kind="build"
      >
        {@text}
      </.link>
    <% else %>
      <span id={@id} title={@title} class="whitespace-nowrap font-mono text-xs" data-kind="build">
        {@text}
      </span>
    <% end %>
    """
  end

  attr :id, :string, required: true
  attr :build, :map, required: true, doc: "an `Ehos.Builds.Build`"

  @doc """
  A build in two short lines, for a list of versions: the title its run or registrant stated, as
  text, and under it the line `build_link/1` shows; or that line alone when nothing was stated.
  What `build/1` shows in full belongs under the row.
  """
  @spec build_summary(map()) :: Phoenix.LiveView.Rendered.t()
  def build_summary(assigns) do
    assigns =
      assign(assigns,
        line: build_line(assigns.build),
        title: stated_title(assigns.build.stated || %{})
      )

    ~H"""
    <span id={@id} class="block" data-kind="build">
      <span :if={@title} class="block text-fg [overflow-wrap:anywhere]">{visible(@title)}</span>
      <span class="block font-mono text-xs text-fg-tertiary">{@line}</span>
    </span>
    """
  end

  # The commit's title, or else its pull request's, as `stated/1` shows them.
  defp stated_title(%{"title" => title}) when is_binary(title), do: title
  defp stated_title(%{"pull_request" => %{"title" => title}}) when is_binary(title), do: title
  defp stated_title(_stated), do: nil

  # The build's row in its application's Promotions tab, filtered by the ref GitHub's token named.
  defp builds_path(application, %{ref: ref, id: id}) when is_binary(ref),
    do: ~p"/applications/#{application}/promotions?#{[ref: ref]}" <> "#build-#{id}"

  defp builds_path(application, %{id: id}),
    do: ~p"/applications/#{application}/promotions" <> "#build-#{id}"

  @doc """
  What a build is called in a sentence: the title its run or registrant stated, as text, or else
  its line, as `build_line/1` gives it.
  """
  @spec build_title(map()) :: String.t()
  def build_title(build) do
    case stated_title(build.stated || %{}) do
      nil -> build_line(build)
      title -> visible(title)
    end
  end

  @doc """
  A build in one short line: the ref GitHub's token named and its commit; or, for a build no run
  registered, what was stated of them.
  """
  @spec build_line(map()) :: String.t()
  def build_line(%{run_id: run_id} = build) when is_integer(run_id),
    do:
      line(
        [build.ref && visible(ref(build.ref)), build.commit && visible(short(build.commit))],
        build
      )

  def build_line(%{stated: stated} = build) do
    stated = stated || %{}

    line(
      [
        if(stated["pull_request"], do: pull_request(stated["pull_request"]), else: stated["ref"]),
        is_binary(stated["commit"]) && short(stated["commit"])
      ],
      build
    )
  end

  defp line(parts, build) do
    case Enum.filter(parts, &is_binary/1) do
      [] -> "build #{String.slice(build.id, 0, 8)}"
      parts -> Enum.join(parts, " · ")
    end
  end

  attr :id, :string, required: true
  attr :build, :map, required: true

  # What was stated of a build, as its stater wrote it, text and never a link: by the run, for a
  # pipeline's build, or by the person who registered it.
  defp stated(%{build: %{stated: stated}} = assigns) do
    # The commits stated before it are a promotion's to list, not a build's to show.
    assigns = assign(assigns, :stated, Map.delete(stated || %{}, "commits"))

    ~H"""
    <span :if={@stated != %{}} id={@id} class="block mt-1" data-kind="stated">
      <span class="font-mono uppercase tracking-[0.07em] text-[10px] text-fg-tertiary">
        {stater(@build)}
      </span>
      <%!-- Each stated value isolated, so its direction cannot reorder EHOS's words beside it. --%>
      <span :if={@stated["title"]} class="block text-fg-primary"><bdi>{@stated["title"]}</bdi></span>
      <span :if={@stated["author"] || @stated["committed_at"]} class="block">
        <bdi :if={@stated["author"]}>{@stated["author"]}</bdi><span :if={
          @stated["author"] && @stated["committed_at"]
        }>, </span><span :if={@stated["committed_at"]}>{committed(@stated["committed_at"])}</span>
      </span>
      <span :if={@stated["pull_request"]} class="block">
        {pull_request(@stated["pull_request"])}
      </span>
      <span :if={@stated["pull_request"]["title"]} class="block">
        <bdi>{@stated["pull_request"]["title"]}</bdi>
      </span>
      <span :if={@stated["commit"]} class="block">
        commit <span class="font-mono break-all">{@stated["commit"]}</span>
      </span>
      <span :if={@stated["ref"]} class="block font-mono">{@stated["ref"]}</span>
    </span>
    """
  end

  defp pull_request(%{"number" => number}) when is_integer(number), do: "pull request ##{number}"
  defp pull_request(_pull_request), do: "pull request"

  # Checked as RFC 3339 in UTC when it was registered.
  defp committed(nil), do: nil

  defp committed(at) do
    case DateTime.from_iso8601(at) do
      {:ok, at, 0} -> Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")
      _other -> at
    end
  end

  defp stater(%{run_id: run_id}) when is_integer(run_id), do: "Stated by the run"

  defp stater(%{registered_by_person: %{email: email}}), do: "Stated by #{email}"
  defp stater(_build), do: "Stated by whoever registered it"

  # A token's ref as a person reads it: a pull request's merge ref by its number first, a branch or
  # a tag by its name, as it was at the run.
  defp ref("refs/pull/" <> rest) do
    case String.split(rest, "/") do
      [number, "merge"] -> "pull request ##{number}"
      _other -> "refs/pull/" <> rest
    end
  end

  defp ref("refs/heads/" <> branch), do: "branch #{branch}"
  defp ref("refs/tags/" <> tag), do: "tag #{tag}"
  defp ref(other), do: other

  defp pull_request?("refs/pull/" <> _rest), do: true
  defp pull_request?(_ref), do: false

  defp short(commit) when is_binary(commit), do: String.slice(commit, 0, 12)

  @doc """
  A token's text as it is shown: GitHub allows format characters in a branch's name, so a
  right-to-left override, a zero-width space or a variation selector is shown as its code point,
  never applied (`Ehos.Text.hidden?/1`).
  """
  @spec visible(term()) :: term()
  def visible(text) when is_binary(text),
    do: Ehos.Text.show_hidden(text, &("<U+" <> Integer.to_string(&1, 16) <> ">"))

  def visible(other), do: other

  attr :repository, :any, required: true
  attr :ref, :any, required: true
  attr :after?, :boolean, default: true, doc: "whether it follows the repository on its line"

  # The ref GitHub's token named, after its repository: a pull request's linked to it on GitHub,
  # from the repository and the number the token named, as a commit is; any other as text.
  defp ref_part(assigns) do
    assigns = assign(assigns, :url, pull_request_url(assigns.repository, assigns.ref))

    ~H"""
    <span :if={ref(@ref)}>
      <span :if={@after?}>·</span>
      <%= if @url do %>
        <a href={@url} class="underline" target="_blank" rel="noopener noreferrer">
          {visible(ref(@ref))}
        </a>
      <% else %>
        {visible(ref(@ref))}
      <% end %>
    </span>
    """
  end

  # Built from what GitHub's token named and Exchange checked, each part encoded; nothing stated.
  # A pull request's merge ref, by its number alone, as GitHub's token named it.
  defp pull_request_url(repository, "refs/pull/" <> rest) when is_binary(repository) do
    with [number, "merge"] <- String.split(rest, "/"),
         true <- number =~ ~r/\A[1-9][0-9]{0,9}\z/,
         {:ok, path} <- repository_path(repository) do
      "#{@github}/#{path}/pull/#{number}"
    else
      _not_one -> nil
    end
  end

  defp pull_request_url(_repository, _ref), do: nil

  defp commit_url(%{"repository" => repository, "commit" => commit})
       when is_binary(repository) and is_binary(commit) do
    with {:ok, path} <- repository_path(repository),
         true <- commit =~ ~r/\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/ do
      "#{@github}/#{path}/commit/#{commit}"
    else
      _not_one -> nil
    end
  end

  defp commit_url(_source), do: nil

  defp run_url(%{"repository" => repository, "run_id" => run_id} = source)
       when is_binary(repository) and is_integer(run_id) do
    attempt =
      case source["run_attempt"] do
        attempt when is_integer(attempt) -> "/attempts/#{attempt}"
        _none -> ""
      end

    case repository_path(repository) do
      {:ok, path} -> "#{@github}/#{path}/actions/runs/#{run_id}#{attempt}"
      :error -> nil
    end
  end

  defp run_url(_source), do: nil

  defp repository_path(repository) do
    case String.split(repository, "/") do
      [owner, name] when owner != "" and name != "" ->
        {:ok,
         URI.encode(owner, &URI.char_unreserved?/1) <>
           "/" <> URI.encode(name, &URI.char_unreserved?/1)}

      _other ->
        :error
    end
  end
end
