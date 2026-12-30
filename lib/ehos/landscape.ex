defmodule Ehos.Landscape do
  @moduledoc """
  Reads the graph documents a deployment brings as one set, and keeps them with it (D-123), and a
  build's the same way. A document is kept once per application, never changed; one
  a build brought is removed with it once no deployment and no other build keeps it
  (`remove_unkept/2`).

  `read/2` reads a deployment's documents, each with `Ehos.Landscape.Document.read/2`, and bounds
  them as a set: at most `max_documents/0`, a skipped one counted as any other, at most
  `max_total_bytes/0` in all, and at most one of version 1 for each domain, each contract and each
  process module. A contract's or a process module's document is taken only beside its domain's,
  which names it. `keep/2` keeps what was read with the deployment, inside the decision
  that records it; `carry/2` gives a deployment made from another, a promotion's or a rotation's,
  the documents that one carried. The versions a deployment skipped are its
  `graph_skipped_versions`, which the caller sets when it records the deployment.

  An environment's landscape, which joins the domains' documents when someone reads it, is
  `Ehos.Deployments.landscape_of_environment/2`, and what a promotion breaks for the applications
  that read its application is `Ehos.Promotions.ReaderCheck`: both read deployments, which sit
  above the documents.
  """

  use Boundary,
    deps: [Ehos.Applications, Ehos.JsonSchema, Ehos.Repo, Ehos.Text],
    exports: [Document, GraphDocument, Names]

  import Ecto.Query

  alias Ehos.Landscape.{Document, GraphDocument, Names}
  alias Ehos.Repo

  # D-134: a domain's documents, and its contracts' and process modules', of which a real
  # application has 32; a pipeline moving between versions of the format may send each twice.
  @max_documents 512
  # D-134: what a deployment's documents may be in all, so that one deployment adds at most this
  # much to what EHOS keeps (#779), whatever their number.
  @max_total_bytes 33_554_432

  # What a deployment carried: its domains' documents, and apart from them its contracts' and
  # process modules' (D-134), so that an EHOS from before D-134, while an upgrade rolls or after a
  # rollback, reads none of these, which it could not join into a landscape. A promotion or a
  # rotation such an EHOS makes carries the domains' alone; its deployment's contracts and process
  # modules are drawn again once a deployment the pipeline submits carries them.
  @domains "deployment_graph_documents"
  @parts "deployment_graph_parts"

  # Postgres takes at most 65535 parameters a statement, three a name.
  @names_per_insert 20_000

  @type set :: %{documents: [Document.kept()], skipped: [pos_integer()]}

  @typedoc """
  A deployment, as the documents are kept with it: its id and its application's. An
  `Ehos.Deployments.Deployment` is one.
  """
  @type deployment :: %{
          required(:id) => Ecto.UUID.t(),
          required(:application_id) => Ecto.UUID.t(),
          optional(atom()) => term()
        }

  @doc "A deployment carries at most this many graph documents, skipped ones counted."
  @spec max_documents() :: pos_integer()
  def max_documents, do: @max_documents

  @doc "A deployment's graph documents are at most this many bytes in all."
  @spec max_total_bytes() :: pos_integer()
  def max_total_bytes, do: @max_total_bytes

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

      documents |> Enum.map(&byte_size/1) |> Enum.sum() > @max_total_bytes ->
        {:error,
         ["the deployment's graph documents are more than #{@max_total_bytes} bytes in all"]}

      true ->
        with {:ok, read} <- read_each(application, documents),
             :ok <- one_for_each_domain(read.documents),
             :ok <- one_for_each_part(read.documents),
             {:ok, documents} <- placed(application, read.documents) do
          {:ok, %{documents: documents, skipped: read.skipped |> Enum.uniq() |> Enum.sort()}}
        end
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
          {:cont, %{set | documents: [{place, kept} | set.documents]}}

        {:skipped, version} ->
          {:cont, %{set | skipped: [version | set.skipped]}}

        {:error, reasons} ->
          {:halt, {:error, Enum.map(reasons, &cut("graph document #{place}: #{&1}"))}}
      end
    end)
    |> case do
      {:error, reasons} -> {:error, reasons}
      set -> {:ok, %{set | documents: Enum.reverse(set.documents)}}
    end
  end

  defp cut(reason), do: Ehos.Text.cut(reason, Document.max_reason_length())

  defp one_for_each_domain(documents) do
    domains = for {_place, %{kind: "domain"} = kept} <- documents, do: kept
    # A part names its domain by module, so a module a part names may come only once.
    named = for {_place, %{kind: kind, module: module}} <- documents, kind != "domain", do: module

    with :ok <-
           twice(
             Enum.map(domains, & &1.domain),
             &("#{&2} graph documents of version 1 describe the domain #{inspect(&1)}; " <>
                 "a deployment carries one for each domain")
           ) do
      twice(
        for(%{module: module} <- domains, module in named, do: module),
        &("#{&2} graph documents of version 1 describe a domain of the module #{inspect(&1)}, " <>
            "which a contract's or a process module's names; a deployment carries one")
      )
    end
  end

  # D-134: one document for each contract and each process module.
  defp one_for_each_part(documents) do
    twice(
      for({_place, %{kind: kind, name: name}} <- documents, kind != "domain", do: {kind, name}),
      fn {kind, name}, n ->
        "#{n} graph documents of version 1 describe the #{part(kind)} #{inspect(name)}; " <>
          "a deployment carries one for each"
      end
    )
  end

  defp twice(keys, reason) do
    case keys |> Enum.frequencies() |> Enum.filter(fn {_, n} -> n > 1 end) do
      [] ->
        :ok

      twice ->
        {:error,
         twice
         |> Enum.sort()
         |> Enum.take(Document.max_reasons())
         |> Enum.map(fn {key, n} -> cut(reason.(key, n)) end)}
    end
  end

  defp part("contract"), do: "contract"
  defp part("process"), do: "process module"

  # D-134: a contract's or a process module's document is drawn below its domain's, so the
  # deployment carries that domain's document, the domain's document names it, and it publishes
  # only when its domain is the one named as the application (D-123). The domain's name, which
  # such a document gives only as a module, is taken from there.
  defp placed(application, documents) do
    domains =
      for {_place, %{kind: "domain"} = kept} <- documents,
          into: %{},
          do: {kept.module, kept}

    {kept, reasons} =
      Enum.reduce(documents, {[], []}, fn
        {_place, %{kind: "domain"} = kept}, {kept_so_far, reasons} ->
          {[kept | kept_so_far], reasons}

        {place, kept}, {kept_so_far, reasons} ->
          case place_in(application, kept, Map.get(domains, kept.module)) do
            {:ok, domain} ->
              {[%{kept | domain: domain} | kept_so_far], reasons}

            {:error, reason} ->
              {kept_so_far, [cut("graph document #{place}: #{reason}") | reasons]}
          end
      end)

    case reasons do
      [] -> {:ok, Enum.reverse(kept)}
      reasons -> {:error, reasons |> Enum.reverse() |> Enum.take(Document.max_reasons())}
    end
  end

  defp place_in(_application, kept, nil),
    do:
      {:error,
       "the #{part(kept.kind)} #{inspect(kept.name)} is of the domain #{inspect(kept.module)}, " <>
         "whose graph document of version 1 the deployment does not carry"}

  defp place_in(application, kept, domain) do
    named = for %{"name" => name} <- domain.document["nodes"][kept.kind], do: name

    cond do
      kept.name not in named ->
        {:error,
         "the domain #{inspect(domain.domain)}'s graph document names no #{part(kept.kind)} " <>
           inspect(kept.name)}

      kept.publishes and domain.domain != application ->
        {:error,
         "the contract #{inspect(kept.name)} of the domain #{inspect(domain.domain)} publishes, " <>
           "and only the domain named as the application, #{inspect(application)}, may"}

      true ->
        {:ok, domain.domain}
    end
  end

  @doc """
  Keeps `set`'s documents with `deployment`, inside the transaction that records it: each
  document the application does not have yet under its digest, and the deployment naming each.
  """
  @spec keep(deployment(), set()) :: :ok
  def keep(%{id: _, application_id: _}, %{documents: []}), do: :ok

  def keep(%{id: id, application_id: application_id}, %{documents: documents}) do
    kept = stored(application_id, documents)
    {domains, parts} = Enum.split_with(documents, &(&1.kind == "domain"))

    :ok = link(@domains, :deployment_id, id, Enum.map(domains, &kept[&1.digest]))
    link(@parts, :deployment_id, id, Enum.map(parts, &kept[&1.digest]))
  end

  @doc """
  Keeps `set`'s documents with the build `build_id` of the application `application_id` (D-146),
  inside the transaction that registers it, as `keep/2` keeps a deployment's: each document once
  per application, and the build naming each.
  """
  @spec keep_for_build(Ecto.UUID.t(), Ecto.UUID.t(), set()) :: :ok
  def keep_for_build(_build_id, _application_id, %{documents: []}), do: :ok

  def keep_for_build(build_id, application_id, %{documents: documents}) do
    kept = stored(application_id, documents)

    link("build_graph_documents", :build_id, build_id, Enum.map(documents, &kept[&1.digest]))
  end

  @doc """
  Keeps with `deployment`, made from the build `build_id` (D-146), the documents that build
  brought, inside the transaction that records it: each is the application's already, and the
  deployment names each, a domain's apart from its contracts' and process modules', as `keep/2`
  names them. The build was taken first (`Ehos.Builds.take/1`), so its documents stay while it
  does; the documents' lock is shared all the same, as whatever else keeps them shares it.
  """
  @spec keep_built(deployment(), Ecto.UUID.t()) :: :ok
  def keep_built(%{id: id, application_id: application_id}, build_id) do
    :ok = documents_lock(application_id, :shared)

    for {table, kind} <- [
          {@domains, dynamic([_l, g], g.kind == "domain")},
          {@parts, dynamic([_l, g], g.kind != "domain")}
        ] do
      {_count, _} =
        Repo.insert_all(
          table,
          from(l in "build_graph_documents",
            join: g in GraphDocument,
            on: g.id == l.graph_document_id,
            where: l.build_id == type(^build_id, :binary_id),
            where: ^kind,
            select: %{
              deployment_id: type(^id, :binary_id),
              graph_document_id: l.graph_document_id
            }
          )
        )
    end

    :ok
  end

  # Each document the application does not have yet, inserted; the id of each, by digest.
  defp stored(application_id, documents) do
    # D-146: shared with whatever else keeps the application's documents, and exclusive to a
    # build's expiry removing them: one waits for the other's transaction, so a document is never
    # removed while it is being linked, and one removed first is not found and kept anew. A lock
    # of the application's alone, since the runtime role may lock no row of a document.
    :ok = documents_lock(application_id, :shared)
    # Only what the application does not have yet is sent, inside the decision's transaction: a
    # redeploy would otherwise send every document again for the conflict to discard (#774).
    had = ids(application_id, Enum.map(documents, & &1.digest))

    rows =
      for kept <- documents, not is_map_key(had, kept.digest) do
        %{
          id: Ecto.UUID.generate(),
          application_id: application_id,
          digest: kept.digest,
          kind: kept.kind,
          name: kept.name,
          domain: kept.domain,
          document: kept.document,
          names_kept: true,
          schema_digest: Document.schema_digest()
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

    # D-132: the names of each domain's document this transaction inserted, beside it; one another
    # transaction inserted first was named by that one. A contract's or a process module's gets
    # none, so the check at a promotion reads the domains' documents alone (D-134).
    :ok = name(rows, MapSet.new(inserted, & &1.id))

    added =
      if count == length(rows),
        do: Map.new(rows, &{&1.digest, &1.id}),
        else: ids(application_id, Enum.map(rows, & &1.digest))

    Map.merge(had, added)
  end

  defp name(rows, inserted) do
    names =
      for %{id: id, kind: "domain", document: document} <- rows,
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
  @spec carry(deployment(), deployment()) :: :ok
  def carry(%{id: from}, %{id: id}) do
    for table <- [@domains, @parts] do
      {_count, _} =
        Repo.insert_all(
          table,
          from(c in table,
            where: c.deployment_id == type(^from, :binary_id),
            select: %{
              deployment_id: type(^id, :binary_id),
              graph_document_id: c.graph_document_id
            }
          )
        )
    end

    :ok
  end

  defp link(_table, _column, _owner_id, []), do: :ok

  defp link(table, column, owner_id, ids) do
    {_count, _} =
      Repo.insert_all(
        table,
        for id <- ids do
          %{column => Ecto.UUID.dump!(owner_id), :graph_document_id => Ecto.UUID.dump!(id)}
        end
      )

    :ok
  end

  @doc "The documents `deployment` carried, by domain, each domain's before its contracts' and process modules'."
  @spec documents(deployment() | Ecto.UUID.t()) :: [GraphDocument.t()]
  def documents(%{id: id}), do: documents(id)

  def documents(deployment_id) when is_binary(deployment_id) do
    # The database answers ids in lowercase, so the one asked for is cast as it would be.
    id = Ecto.UUID.cast!(deployment_id)
    [id] |> carried(:all) |> Map.get(id, [])
  end

  @doc """
  The JSON text of each document `deployment_id` carried, the domains' before the contracts' and
  process modules': for a process that decodes them itself, within bounds of its own (D-EI).
  """
  @spec documents_json(Ecto.UUID.t()) :: [String.t()]
  def documents_json(deployment_id) do
    for table <- [@domains, @parts],
        json <-
          Repo.all(
            from c in table,
              join: g in GraphDocument,
              on: g.id == c.graph_document_id,
              where: c.deployment_id == type(^deployment_id, :binary_id),
              order_by: [g.kind, g.name, g.digest],
              select: fragment("?::text", g.document)
          ),
        do: json
  end

  @typedoc """
  What a deployment carried, without the documents themselves: each one's kind, its id (a
  contract's or a process module's; `nil` for a domain's), the name of its domain and its domain's
  module.
  """
  @type entry :: %{
          kind: String.t(),
          name: String.t() | nil,
          domain: String.t(),
          module: String.t()
        }

  @doc """
  The ids of the documents `deployment_id` carried, each with the digest of the schema it was
  pruned with, nil for one kept before EHOS recorded it, sorted by id: without reading any
  document, so that two deployments carrying the same documents are known as such (D-EI).
  """
  @spec document_ids(Ecto.UUID.t()) :: [{Ecto.UUID.t(), String.t() | nil}]
  def document_ids(deployment_id) do
    for table <- [@domains, @parts],
        row <-
          Repo.all(
            from c in table,
              join: g in GraphDocument,
              on: g.id == c.graph_document_id,
              where: c.deployment_id == type(^deployment_id, :binary_id),
              select: {g.id, g.schema_digest}
          ) do
      row
    end
    |> Enum.sort()
  end

  @doc "Whether `deployment_id` carried a domain's graph document (D-134)."
  @spec carried?(Ecto.UUID.t()) :: boolean()
  def carried?(deployment_id),
    do:
      Repo.exists?(from c in @domains, where: c.deployment_id == type(^deployment_id, :binary_id))

  @doc """
  What `deployment_id` carried, the domains' documents first, without reading any document whole
  (D-134): for a page that draws them one at a time, as the reader enters each.
  """
  @spec index(Ecto.UUID.t()) :: [entry()]
  def index(deployment_id) do
    domains = entries(@domains, deployment_id)
    named = Map.new(domains, &{&1.module, &1.domain})

    parts =
      for part <- entries(@parts, deployment_id),
          do: %{part | domain: Map.get(named, part.module, part.domain)}

    Enum.sort_by(domains ++ parts, &{&1.domain, &1.kind != "domain", &1.kind, &1.name})
  end

  defp entries(table, deployment_id) do
    Repo.all(
      from c in table,
        join: g in GraphDocument,
        on: g.id == c.graph_document_id,
        where: c.deployment_id == type(^deployment_id, :binary_id),
        select: %{
          kind: g.kind,
          name: g.name,
          domain: g.domain,
          module: g.module
        }
    )
  end

  @doc """
  The document `deployment_id` carried that `ref` names, as `EhosContract.GraphRenderer.Loader`
  names one: `{:domain, module}`, `{:contract, id}` or `{:process, id}`; `:error` for one it did
  not carry (D-134). As the JSON EHOS keeps, so that the API sends it as it is; `document/2` decodes
  it.
  """
  @spec document_json(Ecto.UUID.t(), {:domain | :contract | :process, String.t()}) ::
          {:ok, String.t()} | :error
  def document_json(deployment_id, {:domain, module}) when is_binary(module),
    do:
      one(
        from c in @domains,
          join: g in GraphDocument,
          on: g.id == c.graph_document_id,
          where: c.deployment_id == type(^deployment_id, :binary_id) and g.module == ^module,
          select: fragment("?::text", g.document)
      )

  def document_json(deployment_id, {kind, name})
      when kind in [:contract, :process] and is_binary(name),
      do:
        one(
          from c in @parts,
            join: g in GraphDocument,
            on: g.id == c.graph_document_id,
            where:
              c.deployment_id == type(^deployment_id, :binary_id) and
                g.kind == ^Atom.to_string(kind) and g.name == ^name,
            select: fragment("?::text", g.document)
        )

  def document_json(_deployment_id, _ref), do: :error

  @doc "`document_json/2`, decoded."
  @spec document(Ecto.UUID.t(), {:domain | :contract | :process, String.t()}) ::
          {:ok, map()} | :error
  def document(deployment_id, ref) do
    with {:ok, json} <- document_json(deployment_id, ref), do: {:ok, Jason.decode!(json)}
  end

  # A deployment carries at most one document of each domain's module, contract and process module
  # (`read/2`), so `limit: 1` only stops the read early.
  defp one(query) do
    case Repo.one(limit(query, 1)) do
      nil -> :error
      document -> {:ok, document}
    end
  end

  @doc """
  The documents each of `deployment_ids` carried, by deployment: the domains' alone (`:domains`),
  which a landscape joins (D-134), or every one (`:all`). A contract's or a process module's names
  its domain by module, and a document kept once is shared by deployments whose domain of that
  module may have had another name, so its domain is read from the domain's document the same
  deployment carried. It checks nothing: its caller passes only the deployments its reader may
  see (`Ehos.Deployments.landscape_of_environment/2`).
  """
  @spec carried([Ecto.UUID.t()], :domains | :all) :: %{Ecto.UUID.t() => [GraphDocument.t()]}
  def carried([], _which), do: %{}

  def carried(deployment_ids, :domains), do: carried_from(@domains, deployment_ids)

  def carried(deployment_ids, :all) do
    domains = carried_from(@domains, deployment_ids)
    parts = carried_from(@parts, deployment_ids)

    Map.new(Enum.uniq(Map.keys(domains) ++ Map.keys(parts)), fn id ->
      ours = Map.get(domains, id, [])
      named = Map.new(ours, &{&1.document["domain"], &1.domain})

      theirs =
        parts
        |> Map.get(id, [])
        |> Enum.map(&%{&1 | domain: Map.get(named, &1.document["domain"], &1.domain)})

      {id,
       Enum.sort_by(
         ours ++ theirs,
         &{&1.domain, &1.kind != "domain", &1.kind, &1.name, &1.digest}
       )}
    end)
  end

  defp carried_from(table, deployment_ids) do
    Repo.all(
      from c in table,
        join: g in GraphDocument,
        on: g.id == c.graph_document_id,
        where: c.deployment_id in type(^deployment_ids, {:array, :binary_id}),
        order_by: [g.domain, g.kind, g.name, g.digest],
        select: {type(c.deployment_id, :binary_id), g}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc """
  Removes, of the application `application_id`'s documents `ids`, each that no deployment and no
  build keeps, and with it its names (D-146): inside the transaction that removed a build, under
  the application's documents' lock, so a deployment or a build linking one meanwhile either kept
  it or finds it gone and keeps it anew. Returns how many were removed.
  """
  @spec remove_unkept(Ecto.UUID.t(), [Ecto.UUID.t()]) :: non_neg_integer()
  def remove_unkept(_application_id, []), do: 0

  def remove_unkept(application_id, ids) do
    # Every transaction keeping the application's documents has ended, or waits for this one: the
    # statement below, read after the lock, sees each link it made.
    :ok = documents_lock(application_id, :exclusive)

    {removed, _} =
      Repo.delete_all(
        from g in GraphDocument,
          as: :g,
          where: g.id in ^ids and g.application_id == ^application_id,
          where:
            not exists(
              from l in @domains, where: l.graph_document_id == parent_as(:g).id, select: 1
            ) and
              not exists(
                from l in @parts, where: l.graph_document_id == parent_as(:g).id, select: 1
              ) and
              not exists(
                from l in "build_graph_documents",
                  where: l.graph_document_id == parent_as(:g).id,
                  select: 1
              )
      )

    removed
  end

  # A transaction's advisory lock on the application's documents, released when it ends.
  defp documents_lock(application_id, :shared) do
    _ =
      Repo.query!("SELECT pg_advisory_xact_lock_shared(hashtextextended($1, 0))", [
        "graph_documents:" <> application_id
      ])

    :ok
  end

  defp documents_lock(application_id, :exclusive) do
    _ =
      Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
        "graph_documents:" <> application_id
      ])

    :ok
  end
end
