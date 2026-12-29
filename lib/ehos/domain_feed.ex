defmodule Ehos.DomainFeed do
  @moduledoc """
  The domain feed of each application in each production environment (D-EI): the description of
  the business its graph documents give, and then what changed in it, one item per activation
  that changed it, oldest first, as the `ei` role serves it to a recipient.

  A deployment that becomes active in a production environment is recorded by `activate/1`, in
  the transaction that makes it active, so the activations are numbered in the order they commit.
  `Ehos.DomainFeed.Renderer` renders each after the commit with `render_next/1`, one at a time,
  oldest first, and writes its outcome once:

    * `item`: the first activation with documents is a `full` item; a later one, the `change`
      from the last activation the feed described. A later one is a `full` item too when the
      documents that differ between the two were pruned with different schemas, so that a move of
      the pin is never read as a change, and when two attempts at the change failed or gave more
      than the role may answer;
    * `no_change`: it carries the same documents as the last one described, or a change with
      nothing in it for the business;
    * `no_documents`: it carries no domain's graph document;
    * `failed`: three attempts failed, on any node, the last at the whole description, or the
      whole description would be larger than the role may answer (`too_large`). An attempt fails
      whatever stopped it, the render or the write of its item, so that no activation stops the
      feed for those after it.

  A change after an activation that was not described names in `since` the version it is counted
  from, and a later `full` item the version described before it. `page/3` serves the items up to
  the first activation that has no outcome yet, so a later item is never read before an earlier
  one. `current/2` renders, on read, the whole description of the deployment the newest item
  served names, and keeps it by item and renderer.
  """

  use Boundary,
    deps: [Ehos.Landscape, Ehos.Repo],
    exports: [Activation, Render, RenderImpl, Renderer]

  import Ecto.Query, only: [from: 2]

  require Logger

  alias Ehos.DomainFeed.{Activation, Item, Part, RenderImpl}
  alias Ehos.Landscape
  alias Ehos.Repo

  @outcomes "domain_feed_outcomes"
  @attempts "domain_feed_attempts"
  @topic "domain_feed"

  # The renderer's budget: the most rule statements and bytes of Markdown in one part. EI reads a
  # part at a time. Of five settings tried it was the best; one lenient language model graded them
  # all, so the comparison holds, not the single grades. In the live run 4 of 85 statements were
  # still wrong, none missing or joined (D-EI).
  @budget [rules: 30, bytes: 12_000]
  # As many failures in a row as an activation is rendered before it is `failed`. The last attempt
  # is at the whole description.
  @attempts_allowed 3
  # The `ei` role's bound on an answer (Ehos.Ei.max_answer_bytes/0), and room for a page's own keys.
  @max_answer_bytes 4 * 1_048_576
  @max_item_bytes @max_answer_bytes - 1_024
  # The longest names an item can carry: an environment's, an application's, and its own.
  @longest_environment String.duplicate("e", 54)
  @longest_application String.duplicate("a", 63)
  # The characters of an error's message that the log takes: one can name a whole statement.
  @longest_message 500
  # The activations of one feed read at once while a page skips those that made no item.
  @chunk 200
  # The parts one statement inserts: 13 parameters each, of the 65,535 PostgreSQL takes at most.
  @parts_per_insert 1_000

  @timeout 30_000
  # 64 MiB, in words, for one render: its heap, what a garbage collection needs beside it, and each
  # binary it refers to, at the binary's whole size. Five renders run at once on a node at most, the
  # renderer's and four readers', in the governance plane's 512 MiB. The bound is checked at a
  # garbage collection, so a render can pass it for a moment: 102 MiB were seen, of a document made
  # to take memory. Measured, one render holds the whole description of some 4 MiB of documents, or
  # the change between two sets of some 2 MiB each (D-EI).
  @max_heap_words 8_388_608
  # How long a reader of `current/2` waits for its render before it is answered `:rendering`.
  @current_wait 5_000
  # The renders of whole descriptions that readers start at once, each also a task of
  # `Ehos.DomainFeed.Tasks`, which the renderer shares: past it, a reader is answered `:rendering`.
  @current_tasks Ehos.DomainFeed.CurrentTasks
  # Each render of a whole description in progress, by its key, so that one key renders once.
  @renders Ehos.DomainFeed.Renders

  @typedoc """
  A feed: an application in a production environment, by id, and by the names its items carry.
  """
  @type feed :: %{
          application_id: Ecto.UUID.t(),
          environment_id: Ecto.UUID.t(),
          application: String.t(),
          environment: String.t()
        }

  @typedoc "What a render of one activation came to; `:already` when another renderer wrote it first."
  @type outcome :: :item | :no_change | :no_documents | :failed | :already

  @outcome_names %{
    "item" => :item,
    "no_change" => :no_change,
    "no_documents" => :no_documents,
    "failed" => :failed
  }

  @doc "The `ei` role's bound on an answer, which no item and no page passes."
  @spec max_answer_bytes() :: pos_integer()
  def max_answer_bytes, do: @max_answer_bytes

  @doc """
  Records that a deployment became active in a production environment, inside the transaction that
  made it active, or the backfill's: `:inserted`, or `:existing` when it was recorded before. The
  backfill's has no `activated_at` and is `backfilled`.
  """
  @spec activate(%{
          deployment_id: Ecto.UUID.t(),
          application_id: Ecto.UUID.t(),
          environment_id: Ecto.UUID.t(),
          image: String.t(),
          graph: boolean(),
          activated_at: DateTime.t() | nil,
          backfilled: boolean()
        }) :: :inserted | :existing
  def activate(activation) do
    # A unique deployment: a backfill and an activation of one record it once.
    case Repo.insert_all(Activation, [activation],
           on_conflict: :nothing,
           conflict_target: [:deployment_id]
         ) do
      {1, _} -> :inserted
      {0, _} -> :existing
    end
  end

  @doc "Of `deployment_ids`, those an activation was recorded for."
  @spec activated([Ecto.UUID.t()]) :: MapSet.t(Ecto.UUID.t())
  def activated(deployment_ids) do
    Repo.all(
      from a in Activation,
        where: a.deployment_id in type(^deployment_ids, {:array, :binary_id}),
        select: a.deployment_id
    )
    |> MapSet.new()
  end

  @doc "Tells every node's renderer that an activation was recorded, after its commit."
  @spec notify() :: :ok
  def notify do
    # A renderer that misses it renders on its own timer.
    _sent = Phoenix.PubSub.broadcast(Ehos.PubSub, @topic, {__MODULE__, :activated})
    :ok
  end

  @doc "Subscribes the calling process to `notify/0`'s message, `{Ehos.DomainFeed, :activated}`."
  @spec subscribe() :: :ok | {:error, term()}
  def subscribe, do: Phoenix.PubSub.subscribe(Ehos.PubSub, @topic)

  @doc """
  Renders the oldest activation that has no outcome yet, and writes its outcome: `:none` when there
  is no such activation, `{:rendered, outcome}`, or `{:retry, reason}` when the render failed and
  may be tried again. A second renderer that writes the same activation's outcome writes nothing.

  `opts`: `render:`, the `Ehos.DomainFeed.Render` (`Ehos.DomainFeed.RenderImpl`); `timeout:`, in
  milliseconds, and `max_heap_words:`, the bounds of one render (30 seconds, and 64 MiB of heap
  and binaries); `tasks:`, the `Task.Supervisor` it renders under.
  """
  @spec render_next(keyword()) :: :none | {:rendered, outcome()} | {:retry, String.t()}
  def render_next(opts \\ []) do
    case Repo.one(
           from a in Activation,
             left_join: o in "domain_feed_outcomes",
             on: o.activation_id == a.id,
             where: is_nil(o.activation_id),
             order_by: a.id,
             limit: 1
         ) do
      nil -> :none
      activation -> rendered(activation, opts)
    end
  end

  # What is raised here, past the render's own task, is a failed attempt too, such as an item the
  # database refuses: the oldest activation is always the next, so one tried without end would stop
  # the feed of every application. So a call to the database that times out counts as well, since
  # its item may be why. The count is written to the same database, so an outage that lasts is not
  # counted.
  defp rendered(activation, opts) do
    case attempted_plan(activation) do
      {:planned, plan} -> described(activation, plan, opts)
      {:failed, outcome} -> outcome
    end
  end

  defp attempted_plan(activation) do
    {:planned, planned(activation)}
  rescue
    error -> {:failed, raised(activation, nil, error)}
  end

  defp described(activation, {:written, outcome}, _opts) do
    written(activation, outcome)
  rescue
    error -> raised(activation, nil, error)
  end

  defp described(activation, {:render, plan}, opts) do
    render = Keyword.get(opts, :render, RenderImpl)

    fn -> parts(plan, render) end
    |> bounded(opts)
    |> settled(activation, plan, render)
  rescue
    error -> raised(activation, plan.kind, error)
  end

  defp raised(activation, kind, error) do
    Logger.error(
      "the domain feed could not describe the activation #{activation.id}: " <>
        String.slice(Exception.message(error), 0, @longest_message)
    )

    failed(activation, kind, "error")
  end

  # What an activation needs: no render when it carries no document, or the same as the last one
  # described; else the documents of the two, read whole only now.
  defp planned(%Activation{graph: false}), do: {:written, %{outcome: "no_documents"}}

  defp planned(activation) do
    ids = Landscape.document_ids(activation.deployment_id)
    base = base(activation)
    planned(activation, ids, base, base && Landscape.document_ids(base.deployment_id))
  end

  defp planned(_activation, [], _base, _base_ids), do: {:written, %{outcome: "no_documents"}}

  defp planned(activation, _ids, nil, nil),
    do: {:render, %{kind: "full", from: nil, since: nil, documents: documents(activation)}}

  defp planned(_activation, ids, _base, ids), do: {:written, %{outcome: "no_change"}}

  defp planned(activation, ids, base, base_ids) do
    if pruned_alike?(ids, base_ids) and not last_attempt?(activation) do
      {:render,
       %{
         kind: "change",
         from: version(base.image),
         since: since(activation, base),
         before: documents(base),
         documents: documents(activation)
       }}
    else
      {:render,
       %{kind: "full", from: nil, since: version(base.image), documents: documents(activation)}}
    end
  end

  # Whether `activation` failed as often as it may before its last attempt.
  defp last_attempt?(%Activation{id: id}) do
    Repo.exists?(
      from t in @attempts,
        where: t.activation_id == ^id and t.failures >= ^(@attempts_allowed - 1)
    )
  end

  # The last activation of the feed before `activation` the feed described: one with an item, or
  # with the same description as the one before it.
  defp base(activation) do
    Repo.one(
      from a in Activation,
        join: o in "domain_feed_outcomes",
        on: o.activation_id == a.id,
        where:
          a.application_id == ^activation.application_id and
            a.environment_id == ^activation.environment_id and a.id < ^activation.id and
            o.outcome in ["item", "no_change"],
        order_by: [desc: a.id],
        limit: 1
    )
  end

  # The version the change is counted from, when an activation between it and `base` was not
  # described.
  defp since(activation, base) do
    between =
      Repo.exists?(
        from a in Activation,
          where:
            a.application_id == ^activation.application_id and
              a.environment_id == ^activation.environment_id and a.id > ^base.id and
              a.id < ^activation.id
      )

    if between, do: version(base.image)
  end

  # Documents pruned with one schema read alike; one kept before EHOS recorded the schema is read
  # as pruned with another. One that both deployments carry is the same row, so it is no change
  # whatever its schema, and never keeps the others from being read as one.
  defp pruned_alike?(ids, base_ids) do
    differing = (ids -- base_ids) ++ (base_ids -- ids)
    digests = MapSet.new(differing, &elem(&1, 1))
    MapSet.size(digests) == 1 and not MapSet.member?(digests, nil)
  end

  # As JSON, which the render's task decodes: within its bound, and in the one process that reads
  # the strings. A decoded string is a part of its document's whole text, and sent to another
  # process, each of more than 64 bytes counts there as that whole text: one document of 0.7 MiB
  # counted as 1.2 GiB.
  defp documents(%Activation{deployment_id: id}), do: Landscape.documents_json(id)

  defp parts(%{kind: "full", documents: documents}, render),
    do: documents |> decoded() |> render.document(@budget)

  defp parts(%{kind: "change", before: before, documents: documents}, render),
    do: before |> decoded() |> render.diff(decoded(documents), @budget)

  # Each string is copied, so that a part whose heading is one keeps no document in memory.
  defp decoded(documents), do: Enum.map(documents, &Jason.decode!(&1, strings: :copy))

  # The render runs in a task of its own, killed past its time or its memory, so that what it raises
  # or how long it runs reaches no caller's process. Its binaries count too: a long string joined
  # into each of many rules takes the node's memory and next to no heap.
  defp bounded(fun, opts) do
    max_heap = Keyword.get(opts, :max_heap_words, @max_heap_words)

    task =
      Task.Supervisor.async_nolink(Keyword.get(opts, :tasks, Ehos.DomainFeed.Tasks), fn ->
        _previous =
          Process.flag(:max_heap_size, %{
            size: max_heap,
            include_shared_binaries: true,
            kill: true,
            error_logger: false
          })

        answerable(fun.())
      end)

    case Task.yield(task, Keyword.get(opts, :timeout, @timeout)) ||
           Task.shutdown(task, :brutal_kill) do
      {:ok, :too_large} -> {:error, "too_large"}
      {:ok, parts} -> {:ok, parts}
      {:exit, :killed} -> {:error, "memory"}
      {:exit, _raised} -> {:error, "error"}
      nil -> {:error, "timeout"}
    end
  end

  # The parts, but `:too_large` when their text alone is more than the role may answer: they then
  # end with the task, within its bound, and reach neither its caller nor the cache.
  defp answerable(parts),
    do: if(Enum.sum_by(parts, & &1.bytes) > @max_item_bytes, do: :too_large, else: parts)

  defp settled({:ok, []}, activation, %{kind: "change"}, _render),
    do: written(activation, %{outcome: "no_change"})

  defp settled({:ok, parts}, activation, plan, render) do
    item = %{
      kind: plan.kind,
      from_version: plan.from,
      to_version: version(activation.image),
      since: plan.since,
      renderer: render.digest(),
      parts: Enum.with_index(parts, 1)
    }

    if largest_size(activation, item) <= @max_item_bytes,
      do: written(activation, %{outcome: "item", item: item}),
      else: settled({:error, "too_large"}, activation, plan, render)
  end

  # Another attempt would give as large a description again.
  defp settled({:error, "too_large" = reason}, activation, %{kind: "full"}, _render),
    do: written(activation, %{outcome: "failed", reason: reason})

  defp settled({:error, reason}, activation, plan, _render),
    do: failed(activation, plan.kind, reason)

  # Counted in the database, so that every node's attempts count. A change that fails is tried
  # again whatever the count, since two nodes may have failed at it at once: the attempt after it
  # is at the whole description.
  defp failed(activation, kind, reason) do
    {1, [%{failures: failures}]} =
      Repo.insert_all(
        @attempts,
        [%{activation_id: activation.id, failures: 1, reason: reason}],
        on_conflict: [inc: [failures: 1], set: [reason: reason, updated_at: DateTime.utc_now()]],
        conflict_target: [:activation_id],
        returning: [:failures]
      )

    if kind != "change" and failures >= @attempts_allowed,
      do: written(activation, %{outcome: "failed", reason: reason}),
      else: {:retry, reason}
  end

  # The outcome, the item and its parts, in one transaction; a second renderer's outcome conflicts
  # with the first's, and it writes nothing.
  defp written(activation, outcome) do
    {:ok, written} =
      Repo.transact(fn ->
        case Repo.insert_all(
               @outcomes,
               [
                 %{
                   activation_id: activation.id,
                   outcome: outcome.outcome,
                   reason: outcome[:reason]
                 }
               ],
               on_conflict: :nothing,
               conflict_target: [:activation_id]
             ) do
          {1, _} -> {:ok, item_written(activation, outcome)}
          {0, _} -> {:ok, :already}
        end
      end)

    {:rendered, Map.get(@outcome_names, written, :already)}
  end

  defp item_written(activation, %{outcome: "item", item: item}) do
    {1, _} =
      Repo.insert_all(Item, [
        %{
          activation_id: activation.id,
          kind: item.kind,
          from_version: item.from_version,
          to_version: item.to_version,
          since: item.since,
          renderer: item.renderer
        }
      ])

    for parts <- Enum.chunk_every(item.parts, @parts_per_insert) do
      rows = for {part, position} <- parts, do: stored(activation, part, position)
      {_count, nil} = Repo.insert_all(Part, rows)
      :ok
    end

    "item"
  end

  defp item_written(_activation, %{outcome: outcome}), do: outcome

  defp stored(activation, part, position) do
    %{
      activation_id: activation.id,
      position: position,
      part: part.id,
      scope: Atom.to_string(part.scope),
      key: part.key,
      heading: part.heading,
      index: part.index,
      count: part.count,
      markdown: part.markdown,
      rules: part.rules,
      words: part.words,
      bytes: part.bytes,
      over_budget: part.over_budget
    }
  end

  # The item as the role would answer it, with the longest names it could carry.
  defp largest_size(activation, item) do
    feed = %{environment: @longest_environment, application: @longest_application}

    shown = %{
      kind: item.kind,
      from_version: item.from_version,
      to_version: item.to_version,
      since: item.since,
      published_at: DateTime.utc_now(),
      parts: for({part, _position} <- item.parts, do: part)
    }

    byte_size(Jason.encode!(shown_item(feed, activation, shown)))
  end

  @doc """
  The items of `feed` after the item `after_item` (none: from the first), oldest first: at most
  `limit`, fewer when one more would pass the role's answer bound, and none past the first
  activation of the feed that has no outcome yet. `next` names the last item, or is `after_item`
  when there is none. `{:error, :unknown_item}` when the feed holds no item `after_item`.
  """
  @spec page(feed(), String.t() | nil, pos_integer()) :: {:ok, map()} | {:error, :unknown_item}
  def page(feed, after_item, limit) do
    with {:ok, after_id} <- after_id(feed, after_item) do
      items = feed |> served_after(after_id, limit, []) |> within_bound(feed, [], 0)
      next = if items == [], do: after_item, else: List.last(items).item
      {:ok, %{items: items, next: next}}
    end
  end

  defp after_id(_feed, nil), do: {:ok, 0}

  defp after_id(feed, item) do
    {environment, application} = {feed.environment, feed.application}

    with [^environment, ^application, deployment] <- String.split(item, "/"),
         {:ok, deployment_id} <- Ecto.UUID.cast(deployment),
         %Activation{id: id} <-
           Repo.one(
             from a in Activation,
               join: i in Item,
               on: i.activation_id == a.id,
               where:
                 a.deployment_id == ^deployment_id and a.application_id == ^feed.application_id and
                   a.environment_id == ^feed.environment_id
           ) do
      {:ok, id}
    else
      _not_held -> {:error, :unknown_item}
    end
  end

  # The activations of the feed with an item, after `after_id`, up to the first with no outcome.
  defp served_after(feed, after_id, limit, found) do
    rows =
      Repo.all(
        from a in Activation,
          left_join: o in "domain_feed_outcomes",
          on: o.activation_id == a.id,
          where:
            a.application_id == ^feed.application_id and
              a.environment_id == ^feed.environment_id and a.id > ^after_id,
          order_by: a.id,
          limit: @chunk,
          select: {a, o.outcome}
      )

    decided = Enum.take_while(rows, fn {_activation, outcome} -> outcome != nil end)
    found = found ++ for {activation, "item"} <- decided, do: activation

    if length(found) < limit and length(decided) == @chunk,
      do: served_after(feed, elem(List.last(decided), 0).id, limit, found),
      else: Enum.take(found, limit)
  end

  # Read one at a time, so a page holds no more than the bound in memory.
  defp within_bound([], _feed, shown, _bytes), do: Enum.reverse(shown)

  defp within_bound([activation | rest], feed, shown, bytes) do
    item = shown_item(feed, activation, Repo.get!(Item, activation.id) |> Repo.preload(:parts))
    size = byte_size(Jason.encode!(item)) + 1

    if bytes + size > @max_item_bytes,
      do: Enum.reverse(shown),
      else: within_bound(rest, feed, [item | shown], bytes + size)
  end

  defp shown_item(feed, activation, item) do
    %{
      item: name(feed, activation.deployment_id),
      kind: item.kind,
      application: feed.application,
      environment: feed.environment,
      fromVersion: item.from_version,
      toVersion: item.to_version,
      since: item.since,
      activeAt: activation.activated_at,
      backfilled: activation.backfilled,
      publishedAt: item.published_at,
      parts: Enum.map(item.parts, &shown_part/1)
    }
  end

  # A part kept before EHOS stored its words is served without them, as the API allows.
  defp shown_part(%Part{} = part) do
    shown = %{
      part: part.part,
      scope: part.scope,
      heading: part.heading,
      index: part.index,
      count: part.count,
      markdown: part.markdown,
      rules: part.rules,
      overBudget: part.over_budget
    }

    if part.words, do: Map.put(shown, :words, part.words), else: shown
  end

  defp shown_part(part), do: shown_part(struct(Part, stored(%{id: nil}, part, 0)))

  defp name(feed, deployment_id), do: "#{feed.environment}/#{feed.application}/#{deployment_id}"

  @doc """
  The whole description of the deployment the newest item `page/3` serves of `feed` names, rendered
  now in a task bounded as `render_next/1`'s, and kept by item and renderer, so that every read of
  it gives the same parts. One key renders once at a time: a reader that finds its render in
  progress waits for that one. `:no_document` when the feed has no item yet; `:rendering` when the
  render takes longer than a reader waits, and goes on, so a later read finds it, or when as many
  renders as allowed are in progress; `:unavailable` when it fails, or gives more than the role may
  answer. `opts` as `render_next/1`'s, `wait:`, in milliseconds (5 seconds), and `current_tasks:`,
  the `Task.Supervisor` a reader's render starts under.
  """
  @spec current(feed(), keyword()) ::
          {:ok, map()} | {:error, :no_document | :rendering | :unavailable}
  def current(feed, opts \\ []) do
    case newest_served(feed.application_id, feed.environment_id) do
      nil -> {:error, :no_document}
      activation -> rendered_current(feed, activation, opts)
    end
  end

  defp rendered_current(feed, activation, opts) do
    render = Keyword.get(opts, :render, RenderImpl)
    digest = render.digest()
    key = {activation.id, digest}

    with {:ok, parts} <- cached_or_rendered(key, activation, render, opts) do
      item = Repo.get!(Item, activation.id)

      {:ok,
       %{
         item: name(feed, activation.deployment_id),
         version: version(activation.image),
         activeAt: activation.activated_at,
         publishedAt: item.published_at,
         renderer: digest,
         parts: Enum.map(parts, &shown_part/1)
       }}
    end
  end

  defp cached_or_rendered(key, activation, render, opts) do
    case Cachex.get(Ehos.DomainFeed.Current, key) do
      {:ok, nil} -> rendering(key, activation, render, opts)
      {:ok, parts} -> {:ok, parts}
    end
  end

  # The render goes on past the reader's wait, and keeps what it rendered for the next read.
  defp rendering(key, activation, render, opts) do
    with {:ok, pid} <- render_of(key, activation, render, opts) do
      awaited(pid, key, Keyword.get(opts, :wait, @current_wait))
    end
  end

  defp render_of(key, activation, render, opts) do
    case Registry.lookup(@renders, key) do
      [{pid, _value}] -> {:ok, pid}
      [] -> render_started(key, documents(activation), render, opts)
    end
  end

  # The documents are read by the reader, whose connection may be in a transaction, so the task
  # needs none.
  defp render_started(key, documents, render, opts) do
    case Task.Supervisor.start_child(Keyword.get(opts, :current_tasks, @current_tasks), fn ->
           rendered_once(key, documents, render, opts)
         end) do
      {:ok, pid} -> {:ok, pid}
      {:error, :max_children} -> {:error, :rendering}
    end
  end

  # Two readers that missed one key at once both start a task; the one that registers second ends.
  defp rendered_once(key, documents, render, opts) do
    case Registry.register(@renders, key, nil) do
      {:ok, _owner} ->
        _kept =
          fn -> documents |> decoded() |> render.document(@budget) end
          |> bounded(opts)
          |> kept(key)

        :ok

      {:error, {:already_registered, _render}} ->
        :ok
    end
  end

  defp awaited(pid, key, wait) do
    monitor = Process.monitor(pid)
    since = System.monotonic_time(:millisecond)

    receive do
      {:DOWN, ^monitor, :process, ^pid, _reason} ->
        rendered(key, pid, wait - (System.monotonic_time(:millisecond) - since))
    after
      wait ->
        true = Process.demonitor(monitor, [:flush])
        {:error, :rendering}
    end
  end

  # A render that ended kept its parts, or failed. A task that ended second leaves the key to the
  # render that registered it, which the reader waits for in the time left. The registry names the
  # render that ended until its partition is told of the exit, and `Registry.lookup/2` answers it
  # all the same: that render is over.
  defp rendered(key, ended, left) do
    case {Cachex.get(Ehos.DomainFeed.Current, key), Registry.lookup(@renders, key)} do
      {{:ok, nil}, [{render, _value}]} when render != ended and left > 0 ->
        awaited(render, key, left)

      {{:ok, nil}, [{render, _value}]} when render != ended ->
        {:error, :rendering}

      {{:ok, nil}, _ended_or_none} ->
        {:error, :unavailable}

      {{:ok, parts}, _renders} ->
        {:ok, parts}
    end
  end

  defp kept({:ok, parts}, key) do
    {:ok, true} = Cachex.put(Ehos.DomainFeed.Current, key, parts)
    {:ok, parts}
  end

  defp kept(failed, _key), do: failed

  @doc """
  For each of `feeds`, applications in production environments as `{application_id,
  environment_id}`, the deployment the newest item of its feed names, when its feed has one: the
  catalog's `currentItem`. A deployment in force there that is not active yet, as in a rollout,
  changes nothing until its activation is described. One query for them all.
  """
  @spec current_items([{Ecto.UUID.t(), Ecto.UUID.t()}]) :: %{
          {Ecto.UUID.t(), Ecto.UUID.t()} => Ecto.UUID.t()
        }
  def current_items([]), do: %{}

  def current_items(feeds) do
    {applications, environments} = Enum.unzip(feeds)
    asked = MapSet.new(feeds)

    first_pending =
      from a in Activation,
        left_join: o in "domain_feed_outcomes",
        on: o.activation_id == a.id,
        where:
          a.application_id in type(^applications, {:array, :binary_id}) and
            a.environment_id in type(^environments, {:array, :binary_id}) and
            is_nil(o.activation_id),
        group_by: [a.application_id, a.environment_id],
        select: %{
          application_id: a.application_id,
          environment_id: a.environment_id,
          id: min(a.id)
        }

    Repo.all(
      from a in Activation,
        join: o in "domain_feed_outcomes",
        on: o.activation_id == a.id and o.outcome == "item",
        left_join: p in subquery(first_pending),
        on: p.application_id == a.application_id and p.environment_id == a.environment_id,
        where:
          a.application_id in type(^applications, {:array, :binary_id}) and
            a.environment_id in type(^environments, {:array, :binary_id}) and
            (is_nil(p.id) or a.id < p.id),
        distinct: [a.application_id, a.environment_id],
        order_by: [a.application_id, a.environment_id, desc: a.id],
        select: {{a.application_id, a.environment_id}, a.deployment_id}
    )
    |> Enum.filter(fn {feed, _deployment} -> MapSet.member?(asked, feed) end)
    |> Map.new()
  end

  # The newest activation with an item before the first that has no outcome yet.
  defp newest_served(application_id, environment_id) do
    pending =
      Repo.one(
        from a in Activation,
          left_join: o in "domain_feed_outcomes",
          on: o.activation_id == a.id,
          where:
            a.application_id == ^application_id and a.environment_id == ^environment_id and
              is_nil(o.activation_id),
          select: min(a.id)
      )

    items =
      from a in Activation,
        join: o in "domain_feed_outcomes",
        on: o.activation_id == a.id,
        where:
          a.application_id == ^application_id and a.environment_id == ^environment_id and
            o.outcome == "item",
        order_by: [desc: a.id],
        limit: 1

    Repo.one(if pending, do: from(a in items, where: a.id < ^pending), else: items)
  end

  @doc """
  What the feed made of the activation of each of `deployment_ids` that was activated in a
  production environment: its `outcome`, `"item"`, `"no_change"`, `"no_documents"`, `"failed"` or
  `"pending"`, and the `reason` a failure, or the last failed attempt of a pending one, gave.
  """
  @spec states([Ecto.UUID.t()]) :: %{
          Ecto.UUID.t() => %{outcome: String.t(), reason: String.t() | nil}
        }
  def states(deployment_ids) do
    Repo.all(
      from a in Activation,
        left_join: o in "domain_feed_outcomes",
        on: o.activation_id == a.id,
        left_join: t in "domain_feed_attempts",
        on: t.activation_id == a.id,
        where: a.deployment_id in type(^deployment_ids, {:array, :binary_id}),
        select:
          {a.deployment_id,
           %{
             outcome: coalesce(o.outcome, "pending"),
             # An item may have been written after attempts that failed.
             reason:
               fragment("CASE WHEN ? IS NULL THEN ? ELSE ? END", o.outcome, t.reason, o.reason)
           }}
    )
    |> Map.new()
  end

  # The image as the console and the catalog show a version: its digest, cut to 12 hex digits.
  defp version(image) do
    case String.split(image, "@sha256:", parts: 2) do
      [_repository, hex] -> "sha256:" <> String.slice(hex, 0, 12)
      [image] -> image
    end
  end
end
