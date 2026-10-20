defmodule Ehos.Landscape do
  @moduledoc """
  The graph documents a deployment brings, read as one set and kept with it (D-123, #774).

  `read/2` reads a deployment's documents, each with `Ehos.Landscape.Document.read/2`, and bounds
  them as a set: at most `max_documents/0`, a skipped one counted as any other, and at most one of
  version 1 for each domain. `keep/2` keeps what was read with the deployment, inside the decision
  that records it; `carry/2` gives a deployment made from another, a promotion's or a rotation's,
  the documents that one carried. The versions a deployment skipped are its
  `graph_skipped_versions`, which the caller sets when it records the deployment.
  """

  import Ecto.Query

  alias Ehos.Deployments.Deployment
  alias Ehos.Landscape.{Document, GraphDocument}
  alias Ehos.Repo

  # An application is one domain that publishes and a few that subscribe, and a pipeline moving
  # between versions of the format may send each twice (#774).
  @max_documents 16

  @type set :: %{documents: [Document.kept()], skipped: [pos_integer()]}

  @doc "A deployment carries at most this many graph documents, skipped ones counted."
  @spec max_documents() :: pos_integer()
  def max_documents, do: @max_documents

  @doc "What a deployment that brings no documents keeps of them: nothing."
  @spec none() :: set()
  def none, do: %{documents: [], skipped: []}

  @doc """
  Reads `documents`, the bytes of each graph document a deployment of the application named
  `application` brings, in the order given. Returns what is kept of them and the versions skipped,
  each once, in ascending order; or the reasons the first refused document is refused, each naming
  it by its place, or why the set is.
  """
  @spec read(String.t(), [binary()]) :: {:ok, set()} | {:error, [String.t(), ...]}
  def read(_application, documents) when length(documents) > @max_documents,
    do:
      {:error,
       [
         "the deployment brings #{length(documents)} graph documents; " <>
           "at most #{@max_documents} are accepted"
       ]}

  def read(application, documents) when is_binary(application) and is_list(documents) do
    documents
    |> Enum.with_index(1)
    |> Enum.reduce_while(none(), fn {bytes, place}, set ->
      case Document.read(application, bytes) do
        {:ok, kept} ->
          {:cont, %{set | documents: [kept | set.documents]}}

        {:skipped, version} ->
          {:cont, %{set | skipped: [version | set.skipped]}}

        {:error, reasons} ->
          {:halt, {:error, Enum.map(reasons, &"graph document #{place}: #{&1}")}}
      end
    end)
    |> one_for_each_domain()
  end

  defp one_for_each_domain({:error, reasons}), do: {:error, reasons}

  defp one_for_each_domain(%{documents: documents, skipped: skipped}) do
    documents = Enum.reverse(documents)

    case documents |> Enum.frequencies_by(& &1.domain) |> Enum.filter(fn {_, n} -> n > 1 end) do
      [] ->
        {:ok, %{documents: documents, skipped: skipped |> Enum.uniq() |> Enum.sort()}}

      twice ->
        {:error,
         for {domain, n} <- Enum.sort(twice) do
           Ehos.Text.cut(
             "#{n} graph documents of version 1 describe the domain #{inspect(domain)}; " <>
               "a deployment carries one for each domain",
             Document.max_reason_length()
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
    # Deployments of one application are decided one after another, and two bringing one document
    # still keep it once.
    {_count, _} =
      Repo.insert_all(
        GraphDocument,
        for kept <- documents do
          %{
            id: Ecto.UUID.generate(),
            application_id: application_id,
            digest: kept.digest,
            domain: kept.domain,
            document: kept.document
          }
        end,
        on_conflict: :nothing,
        conflict_target: [:application_id, :digest]
      )

    digests = Enum.map(documents, & &1.digest)

    ids =
      Repo.all(
        from g in GraphDocument,
          where: g.application_id == ^application_id and g.digest in ^digests,
          select: g.id
      )

    link(id, ids)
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
    Repo.all(
      from g in GraphDocument,
        join: c in "deployment_graph_documents",
        on: c.graph_document_id == g.id,
        where: c.deployment_id == type(^deployment_id, :binary_id),
        order_by: [g.domain, g.digest]
    )
  end
end
