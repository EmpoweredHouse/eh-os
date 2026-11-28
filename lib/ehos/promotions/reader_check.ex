defmodule Ehos.Promotions.ReaderCheck do
  @moduledoc """
  Tells what a promotion would break for the applications that read its application there
  (D-132).

  A name an event is published under begins with its publisher's name and a dot, which EHOS holds
  every graph document to as it arrives, and an application's name has no dot, so the
  publisher of a name is what comes before its first dot. `check/3` reads the first three from the
  names kept beside the documents deployments carried (`Ehos.Landscape.Names`), without decoding
  any, and the fourth from each version in force there, which it decodes:

  - what application A publishes there now, from its latest `active` deployment;
  - what the candidate publishes and subscribes to, from the documents it carried;
  - every other application's names, from each of its deployments there that is `active`,
    `pending` or `activating`: one on its way will be in force without another promotion of A;
  - the names of A's events every other application's version in force there subscribes to, from
    its authority form (D-41): a reader whose deployments carried no document is a reader too.

  `compare/1` decides from them as D-132's table says. Nothing is recorded or kept.
  """

  import Ecto.Query

  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Deployments.Deployment
  alias Ehos.Landscape.{GraphDocument, Names}
  alias Ehos.Repo

  # D-132: the deployments of another application that count as reading A there.
  @reading [:active, :pending, :activating]

  @typedoc "An application there, by its id and name."
  @type application :: %{id: Ecto.UUID.t(), name: String.t()}

  @typedoc "What one side publishes, or `:unknown` when EHOS read nothing it would say it with."
  @type published :: MapSet.t(String.t()) | :unknown

  @typedoc """
  Another application there: what its deployments counted there subscribe to and publish, and
  whether one of them carried no document EHOS read (`unchecked`), so it may declare more.
  """
  @type other :: %{
          application: application(),
          subscribed: MapSet.t(String.t()),
          published: MapSet.t(String.t()),
          unchecked: boolean()
        }

  @typedoc """
  What `compare/1` decides from. `granted`: the other applications there whose version in force
  subscribes to one of A's names, with those names (D-41).
  """
  @type facts :: %{
          application: String.t(),
          now: published(),
          candidate: published(),
          candidate_subscribed: MapSet.t(String.t()),
          others: [other()],
          granted: [Applications.subscriber()]
        }

  @typedoc "A name and an application that subscribes to it."
  @type read :: %{name: String.t(), reader: application()}

  @typedoc """
  What a promotion would do to the readers there:

  - `broken`, each name and reader the promotion breaks: A publishes it now and the candidate does
    not, or carried no document to show it does. It refuses the promotion (D-132);
  - `cannot_tell`, each name and reader for which A's deployment there declares nothing EHOS read,
    while the candidate does not publish the name;
  - `reader_first`, each name and reader for which A publishes nothing of that name now;
  - `unpublished`, each name of another application there the candidate subscribes to that it does
    not publish there, as `{name, publisher}`;
  - `unchecked`, the applications there with a deployment that declared nothing EHOS read.
  """
  @type outcome :: %{
          broken: [read()],
          cannot_tell: [read()],
          reader_first: [read()],
          unpublished: [{String.t(), application()}],
          unchecked: [application()]
        }

  @doc "What a promotion breaks for nobody and says nothing of."
  @spec none() :: outcome()
  def none,
    do: %{broken: [], cannot_tell: [], reader_first: [], unpublished: [], unchecked: []}

  @doc """
  What promoting `candidate`, a deployment of `application`, to the environment `environment_id`
  would do to the other applications there. Reads; decides and records nothing.
  """
  @spec check(Ecto.UUID.t(), Application.t(), Deployment.t()) :: outcome()
  def check(environment_id, %Application{} = application, %Deployment{} = candidate) do
    now = latest_active(environment_id, application.id)
    others = reading(environment_id, application.id)
    deployments = [candidate | others] ++ List.wrap(now)
    domains = domains(Enum.map(deployments, & &1.id))

    # Every name of the candidate and of what A runs there now; of the others, only what the check
    # reads, so a check costs the names that matter to it, not every name in production.
    own_ids = [candidate.id | Enum.map(List.wrap(now), & &1.id)]
    other_ids = Enum.map(others, & &1.id)
    unnamed = unnamed(own_ids ++ other_ids)

    own = by_deployment(names(own_ids) ++ Enum.filter(unnamed, &(elem(&1, 0) in own_ids)))
    candidate_names = Map.get(own, candidate.id, %{})
    subscribed = candidate_names |> Map.get(false, MapSet.new()) |> MapSet.to_list()
    prefix = application.name <> "."

    read =
      for {id, publishes, name} = row <- unnamed,
          id in other_ids,
          (not publishes and String.starts_with?(name, prefix)) or
            (publishes and name in subscribed),
          do: row

    names = Map.merge(own, by_deployment(names_read(other_ids, prefix, subscribed) ++ read))

    compare(%{
      application: application.name,
      now: published(now, application.name, names, domains),
      candidate: published(candidate, application.name, names, domains),
      candidate_subscribed: Map.get(candidate_names, false, MapSet.new()),
      others: others(others, names, domains),
      granted: Applications.subscribers_in_force(environment_id, application.id, prefix)
    })
  end

  # A's latest `active` deployment there, the one D-123's landscape draws.
  defp latest_active(environment_id, application_id) do
    Repo.one(
      from d in Deployment,
        where:
          d.environment_id == ^environment_id and d.application_id == ^application_id and
            d.state == :active,
        order_by: [desc: d.inserted_at, desc: d.id],
        limit: 1
    )
  end

  # D-175 (#1599): a utility service carries no graph document and reads no name, so it is no
  # reader, and never one EHOS could not check.
  defp reading(environment_id, application_id) do
    Repo.all(
      from d in Deployment,
        join: a in assoc(d, :application),
        where:
          d.environment_id == ^environment_id and d.application_id != ^application_id and
            d.state in ^@reading and a.kind != :service,
        preload: [application: a]
    )
  end

  # The names kept beside the documents each deployment carried: by deployment, then by whether
  # it publishes (`true`) or subscribes (`false`).
  defp names(deployment_ids) do
    Repo.all(
      from n in "graph_document_names",
        join: c in "deployment_graph_documents",
        on: c.graph_document_id == n.graph_document_id,
        where: c.deployment_id in type(^deployment_ids, {:array, :binary_id}),
        distinct: true,
        select: {type(c.deployment_id, :binary_id), n.publishes, n.name}
    )
  end

  # Of the other applications' deployments, the names beginning with `prefix` they subscribe to,
  # and those of `subscribed` they publish.
  defp names_read([], _prefix, _subscribed), do: []

  defp names_read(deployment_ids, prefix, subscribed) do
    Repo.all(
      from n in "graph_document_names",
        join: c in "deployment_graph_documents",
        on: c.graph_document_id == n.graph_document_id,
        where: c.deployment_id in type(^deployment_ids, {:array, :binary_id}),
        where:
          (not n.publishes and fragment("starts_with(?, ?)", n.name, ^prefix)) or
            (n.publishes and n.name in type(^subscribed, {:array, :string})),
        distinct: true,
        select: {type(c.deployment_id, :binary_id), n.publishes, n.name}
    )
  end

  # The names of the documents `deployment_ids` carried that an EHOS from before D-132 kept while
  # an upgrade rolled, with none beside them: read from the documents, as
  # `Ehos.Landscape.keep/2` would have kept them.
  defp unnamed(deployment_ids) do
    Repo.all(
      from g in GraphDocument,
        join: c in "deployment_graph_documents",
        on: c.graph_document_id == g.id,
        where:
          c.deployment_id in type(^deployment_ids, {:array, :binary_id}) and not g.names_kept,
        select: {type(c.deployment_id, :binary_id), g.document}
    )
    |> Enum.flat_map(fn {id, document} ->
      for(name <- Names.published(document), do: {id, true, name}) ++
        for name <- Names.subscribed(document), do: {id, false, name}
    end)
  end

  defp by_deployment(rows) do
    rows
    |> Enum.uniq()
    |> Enum.group_by(&elem(&1, 0))
    |> Map.new(fn {id, rows} -> {id, by_side(rows)} end)
  end

  defp by_side(rows) do
    rows
    |> Enum.group_by(&elem(&1, 1), &elem(&1, 2))
    |> Map.new(fn {publishes, names} -> {publishes, MapSet.new(names)} end)
  end

  # The domains each deployment carried a document of, by deployment.
  defp domains(deployment_ids) do
    Repo.all(
      from g in GraphDocument,
        join: c in "deployment_graph_documents",
        on: c.graph_document_id == g.id,
        where: c.deployment_id in type(^deployment_ids, {:array, :binary_id}),
        select: {type(c.deployment_id, :binary_id), g.domain}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # What a deployment of `name` publishes, or `:unknown`. Only its domain named as the application
  # publishes (D-123): it is known when that domain's document was read, or when documents were
  # and none was skipped, so that the domain declares nothing to publish.
  defp published(nil, _name, _names, _domains), do: :unknown

  defp published(%Deployment{id: id} = deployment, name, names, domains) do
    carried = Map.get(domains, id, [])

    if name in carried or (carried != [] and deployment.graph_skipped_versions == []),
      do: names |> Map.get(id, %{}) |> Map.get(true, MapSet.new()),
      else: :unknown
  end

  defp others(deployments, names, domains) do
    deployments
    |> Enum.group_by(& &1.application_id)
    |> Enum.map(fn {_id, [first | _] = theirs} ->
      of = fn publishes ->
        theirs
        |> Enum.map(&(names |> Map.get(&1.id, %{}) |> Map.get(publishes, MapSet.new())))
        |> Enum.reduce(MapSet.new(), &MapSet.union/2)
      end

      %{
        application: %{id: first.application.id, name: first.application.name},
        subscribed: of.(false),
        published: of.(true),
        # D-132: one that carried no document EHOS read; one that also skipped another version
        # declares what its read documents say.
        unchecked: Enum.any?(theirs, &(Map.get(domains, &1.id, []) == []))
      }
    end)
    |> Enum.sort_by(& &1.application.name)
  end

  @doc """
  Decides from `facts` what the promotion does to the readers there, as D-132's table says. Each
  list is in the order of its names, then its readers' names.
  """
  @spec compare(facts()) :: outcome()
  def compare(%{application: name, now: now, candidate: candidate} = facts) do
    ours = name <> "."

    # D-41: a reader found in its documents and in its version in force is one reader.
    by =
      for(
        reader <- facts.others ++ facts.granted,
        subscription <- reader.subscribed,
        String.starts_with?(subscription, ours),
        uniq: true,
        do: %{name: subscription, reader: reader.application}
      )
      |> Enum.group_by(&verdict(&1.name, now, candidate))

    %{
      broken: sorted(by[:broken]),
      cannot_tell: sorted(by[:cannot_tell]),
      reader_first: sorted(by[:reader_first]),
      unpublished: unpublished(facts, ours),
      unchecked: for(%{unchecked: true, application: a} <- facts.others, do: a)
    }
  end

  defp verdict(subscription, :unknown, candidate) do
    if publishes?(candidate, subscription), do: :kept, else: :cannot_tell
  end

  defp verdict(subscription, now, candidate) do
    cond do
      not MapSet.member?(now, subscription) -> :reader_first
      # D-132: a candidate that declares nothing EHOS read cannot show it still publishes it.
      publishes?(candidate, subscription) -> :kept
      true -> :broken
    end
  end

  defp publishes?(:unknown, _name), do: false
  defp publishes?(names, name), do: MapSet.member?(names, name)

  defp sorted(nil), do: []
  defp sorted(found), do: Enum.sort_by(found, &{&1.name, &1.reader.name})

  # The candidate as a reader: a name of another application there that it subscribes to and that
  # application, whose deployments there declare what EHOS read, does not publish. One of an
  # application with no deployment there, or one EHOS cannot read, is not said.
  defp unpublished(facts, ours) do
    by_name = Map.new(facts.others, &{&1.application.name, &1})

    for subscription <- Enum.sort(facts.candidate_subscribed),
        not String.starts_with?(subscription, ours),
        %{unchecked: false} = publisher <- [by_name[publisher(subscription)]],
        not MapSet.member?(publisher.published, subscription),
        do: {subscription, publisher.application}
  end

  defp publisher(name), do: name |> String.split(".", parts: 2) |> hd()
end
