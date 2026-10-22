defmodule Ehos.Landscape do
  @moduledoc """
  The graph documents a deployment brings, read as one set and kept with it (D-123, #774).

  `read/2` reads a deployment's documents, each with `Ehos.Landscape.Document.read/2`, and bounds
  them as a set: at most `max_documents/0`, a skipped one counted as any other, and at most one of
  version 1 for each domain. `keep/2` keeps what was read with the deployment, inside the decision
  that records it; `carry/2` gives a deployment made from another, a promotion's or a rotation's,
  the documents that one carried. The versions a deployment skipped are its
  `graph_skipped_versions`, which the caller sets when it records the deployment.

  `of_environment/2` joins them into an environment's landscape when someone reads it, for what
  that reader may see, and keeps nothing it joined (#791).
  """

  import Ecto.Query

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.Environment
  alias Ehos.Landscape.{Document, GraphDocument, Names}
  alias Ehos.Repo
  alias EhOsContract.GraphRenderer.Landscape, as: Join

  # An application is one domain that publishes and a few that subscribe, and a pipeline moving
  # between versions of the format may send each twice (#774).
  @max_documents 16

  # Postgres takes at most 65535 parameters a statement, three a name.
  @names_per_insert 20_000

  @type set :: %{documents: [Document.kept()], skipped: [pos_integer()]}

  @doc "A deployment carries at most this many graph documents, skipped ones counted."
  @spec max_documents() :: pos_integer()
  def max_documents, do: @max_documents

  @doc "Each graph document a deployment carries is at most this many bytes."
  @spec max_document_bytes() :: pos_integer()
  def max_document_bytes, do: Document.max_bytes()

  @doc "What a deployment that brings no documents keeps of them: nothing."
  @spec none() :: set()
  def none, do: %{documents: [], skipped: []}

  @doc """
  Reads `documents`, the bytes of each graph document a deployment of the application named
  `application` brings, in the order given. Returns what is kept of them and the versions skipped,
  each once, in ascending order; or the reasons the first refused document is refused, each naming
  it by its place, or why the set is.
  """
  @spec read(String.t(), term()) :: {:ok, set()} | {:error, [String.t(), ...]}
  def read(application, documents) when is_binary(application) do
    cond do
      not bytes?(documents) ->
        {:error, ["the graph documents must be a list of each one's bytes"]}

      length(documents) > @max_documents ->
        {:error,
         [
           # A caller may stop reading past the bound, so the count is not said (#785).
           "the deployment brings more than #{@max_documents} graph documents, " <>
             "the most it may carry"
         ]}

      true ->
        application |> read_each(documents) |> one_for_each_domain()
    end
  end

  # A proper list of binaries, walked without assuming it is one.
  defp bytes?([]), do: true
  defp bytes?([bytes | rest]) when is_binary(bytes), do: bytes?(rest)
  defp bytes?(_other), do: false

  defp read_each(application, documents) do
    documents
    |> Enum.with_index(1)
    |> Enum.reduce_while(none(), fn {bytes, place}, set ->
      case Document.read(application, bytes) do
        {:ok, kept} ->
          {:cont, %{set | documents: [kept | set.documents]}}

        {:skipped, version} ->
          {:cont, %{set | skipped: [version | set.skipped]}}

        {:error, reasons} ->
          {:halt, {:error, Enum.map(reasons, &cut("graph document #{place}: #{&1}"))}}
      end
    end)
  end

  defp cut(reason), do: Ehos.Text.cut(reason, Document.max_reason_length())

  defp one_for_each_domain({:error, reasons}), do: {:error, reasons}

  defp one_for_each_domain(%{documents: documents, skipped: skipped}) do
    documents = Enum.reverse(documents)

    case documents |> Enum.frequencies_by(& &1.domain) |> Enum.filter(fn {_, n} -> n > 1 end) do
      [] ->
        {:ok, %{documents: documents, skipped: skipped |> Enum.uniq() |> Enum.sort()}}

      twice ->
        {:error,
         for {domain, n} <- Enum.sort(twice) do
           cut(
             "#{n} graph documents of version 1 describe the domain #{inspect(domain)}; " <>
               "a deployment carries one for each domain"
           )
         end
         |> Enum.take(Document.max_reasons())}
    end
  end

  @doc """
  Keeps `set`'s documents with `deployment`, inside the transaction that records it: each
  document the application does not have yet under its digest, and the deployment naming each.
  """
  @spec keep(Deployment.t(), set()) :: :ok
  def keep(%Deployment{}, %{documents: []}), do: :ok

  def keep(%Deployment{id: id, application_id: application_id}, %{documents: documents}) do
    # Only what the application does not have yet is sent, inside the decision's transaction: a
    # redeploy would otherwise send every document again for the conflict to discard (#774).
    had = ids(application_id, Enum.map(documents, & &1.digest))

    rows =
      for kept <- documents, not is_map_key(had, kept.digest) do
        %{
          id: Ecto.UUID.generate(),
          application_id: application_id,
          digest: kept.digest,
          domain: kept.domain,
          document: kept.document,
          names_kept: true
        }
      end

    # Another deployment of the application, decided at the same moment, may insert one of these
    # first: the conflict keeps the document once, and its row is read back.
    {count, inserted} =
      Repo.insert_all(GraphDocument, rows,
        on_conflict: :nothing,
        conflict_target: [:application_id, :digest],
        returning: [:id]
      )

    # D-132: the names of each document this transaction inserted, beside it; one another
    # transaction inserted first was named by that one.
    :ok = name(rows, MapSet.new(inserted, & &1.id))

    added =
      if count == length(rows),
        do: Map.new(rows, &{&1.digest, &1.id}),
        else: ids(application_id, Enum.map(rows, & &1.digest))

    link(id, Map.values(had) ++ Map.values(added))
  end

  defp name(rows, inserted) do
    names =
      for %{id: id, document: document} <- rows,
          MapSet.member?(inserted, id),
          {publishes, names} <- [
            {true, Names.published(document)},
            {false, Names.subscribed(document)}
          ],
          name <- names,
          do: %{graph_document_id: Ecto.UUID.dump!(id), publishes: publishes, name: name}

    # Bounded as the documents are: a name is a node of one, of at most so many per document.
    names
    |> Enum.chunk_every(@names_per_insert)
    |> Enum.each(&Repo.insert_all("graph_document_names", &1))
  end

  defp ids(_application_id, []), do: %{}

  defp ids(application_id, digests) do
    Repo.all(
      from g in GraphDocument,
        where: g.application_id == ^application_id and g.digest in ^digests,
        select: {g.digest, g.id}
    )
    |> Map.new()
  end

  @doc """
  Gives `deployment`, made from `from` (a promotion's from its candidate, a rotation's from the
  one it replaces), the documents `from` carried, inside the transaction that records it. The
  versions `from` skipped are copied by whoever records `deployment`.
  """
  @spec carry(Deployment.t(), Deployment.t()) :: :ok
  def carry(%Deployment{id: from}, %Deployment{id: id}) do
    link(
      id,
      Repo.all(
        from c in "deployment_graph_documents",
          where: c.deployment_id == type(^from, :binary_id),
          select: type(c.graph_document_id, :binary_id)
      )
    )
  end

  defp link(_deployment_id, []), do: :ok

  defp link(deployment_id, ids) do
    {_count, _} =
      Repo.insert_all(
        "deployment_graph_documents",
        for id <- ids do
          %{
            deployment_id: Ecto.UUID.dump!(deployment_id),
            graph_document_id: Ecto.UUID.dump!(id)
          }
        end
      )

    :ok
  end

  @doc "The documents `deployment` carried, by domain."
  @spec documents(Deployment.t() | Ecto.UUID.t()) :: [GraphDocument.t()]
  def documents(%Deployment{id: id}), do: documents(id)

  def documents(deployment_id) when is_binary(deployment_id) do
    # The database answers ids in lowercase, so the one asked for is cast as it would be.
    id = Ecto.UUID.cast!(deployment_id)
    [id] |> carried() |> Map.get(id, [])
  end

  @typedoc """
  An environment's landscape, as the console draws it: the joined document, the applications with
  a box, and what the picture leaves out (D-123), each list ordered by application. `/api/v1`
  answers it without `drawn`, which the document itself says.
  """
  @type landscape :: %{
          landscape: map(),
          drawn: [String.t()],
          no_active_deployment: [String.t()],
          no_documents: [String.t()],
          unread_versions: [%{application: String.t(), versions: [pos_integer()]}],
          quiet_domains: [%{application: String.t(), domain: String.t()}]
        }

  @doc """
  The landscape of `environment` for `scope`, joined now and kept nowhere (D-123).

  Its applications are those with a deployment there that `scope` may see there, by D-98's rule
  (`Ehos.Deployments.visible_applications/3`); `scope` may be `{:held, scopes}`, the scopes
  `Ehos.Deployments.landscape_environment/2` read, so they are not read again. Each is drawn from its latest `active` deployment
  there, so not from one being rolled out or one that failed; one with none is named beside the
  picture, as are one whose `active` deployment carried no documents, the versions of the format
  each did not read, and the domains with nothing published or subscribed. Nothing is recorded.
  """
  @spec of_environment(Scope.t() | nil | {:held, [Ehos.Authority.scope()]}, Environment.t()) ::
          landscape()
  def of_environment(scope, %Environment{id: environment_id} = environment) do
    # Each application asked once whether it has a deployment there, by the index on an
    # application's deployments in an environment, not every deployment the environment had (#791).
    deployed =
      Repo.all(
        from a in Application,
          as: :application,
          where:
            exists(
              from d in Deployment,
                where:
                  d.application_id == parent_as(:application).id and
                    d.environment_id == ^environment_id,
                select: 1
            ),
          select: {a.id, a.name}
      )
      |> Map.new()

    deployed
    |> Map.keys()
    |> then(&Deployments.visible_applications(scope, environment, &1))
    |> drawn(deployed, environment_id)
  end

  defp drawn([], _deployed, _environment_id), do: landscape([], [], %{})

  defp drawn(visible, deployed, environment_id) do
    active =
      Repo.all(
        from d in Deployment,
          where:
            d.environment_id == ^environment_id and d.application_id in ^visible and
              d.state == :active,
          distinct: d.application_id,
          order_by: [d.application_id, desc: d.inserted_at, desc: d.id]
      )

    landscape(visible, active, deployed)
  end

  defp landscape(visible, active, deployed) do
    carried = carried(Enum.map(active, & &1.id))

    drawn =
      for deployment <- active do
        %{
          application: deployed[deployment.application_id],
          documents: Map.get(carried, deployment.id, []),
          skipped: deployment.graph_skipped_versions
        }
      end
      |> Enum.sort_by(& &1.application)

    landscape =
      Join.join(for d <- drawn, document <- d.documents, do: {d.application, document.document})

    with_active = MapSet.new(active, & &1.application_id)

    {boxed, quiet} = boxes(landscape)

    %{
      landscape: landscape,
      drawn: boxed,
      no_active_deployment:
        for(id <- visible, not MapSet.member?(with_active, id), do: deployed[id]) |> Enum.sort(),
      no_documents: for(%{documents: [], skipped: []} = d <- drawn, do: d.application),
      unread_versions:
        for(
          %{skipped: [_ | _]} = d <- drawn,
          do: %{application: d.application, versions: d.skipped}
        ),
      quiet_domains: quiet
    }
  end

  # The documents each of `deployment_ids` carried, by deployment, in one query.
  defp carried([]), do: %{}

  defp carried(deployment_ids) do
    Repo.all(
      from g in GraphDocument,
        join: c in "deployment_graph_documents",
        on: c.graph_document_id == g.id,
        where: c.deployment_id in type(^deployment_ids, {:array, :binary_id}),
        order_by: [g.domain, g.digest],
        select: {type(c.deployment_id, :binary_id), g}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # The applications with a box, each once in the order of their boxes, and the domains without
  # one: a domain whose box holds no contract publishes and subscribes to nothing, so the canvas
  # draws no box for it, and it is named beside the picture.
  defp boxes(%{"nodes" => %{"domain" => domains, "contract" => contracts}}) do
    held = MapSet.new(contracts, & &1["in"])
    {boxed, quiet} = Enum.split_with(domains, &MapSet.member?(held, &1["id"]))

    {boxed |> Enum.map(& &1["application"]) |> Enum.uniq(),
     for(domain <- quiet, do: %{application: domain["application"], domain: domain["name"]})}
  end
end
