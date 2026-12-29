defmodule Ehos.EiExport do
  @moduledoc """
  What of each application's read models leaves for the `ei` role (D-EI): its export document,
  `ehos.ei_export/v1`, read with the deployment or the build that brings it, and kept with it.

  `read/2` reads a document against the application the manifest deploys
  (`Ehos.EiExport.Document`). `keep/2` keeps it once per application, by its digest, inside the
  decision that records the deployment or the build, which then names it; a promotion's
  deployment, a rotation and a build's deployment name the one they were made from. A document
  refused refuses neither the deployment nor the build: each keeps the reasons, and the export is
  paused. The export of an application in an environment is that of the deployment in force there
  (`export_state/1`).

  A deployment is never removed. A build that expires is, and with it each document it named that
  no deployment and no other build names (`remove_unkept/2`), under the application's export
  documents' lock, which `keep/2` takes shared.

  A promotion's review shows what the candidate's document lets out that production's does not,
  and what stops leaving, value by value (`changes/3`). One that starts to let out a personal value,
  or lets any value out as it is where it was a pseudonym, widens authority (`personal_started/3`,
  D-119).
  """

  use Boundary,
    deps: [Ehos.Applications, Ehos.Landscape, Ehos.Repo, Ehos.Text],
    exports: [Changes, Document, ExportDocument]

  import Ecto.Query

  alias Ehos.EiExport.{Changes, Document, ExportDocument}
  alias Ehos.Repo

  @typedoc """
  An application's export in an environment: `exported` with the document its deployment in force
  carries, `paused` with the reasons EHOS refused the document that deployment brought, or `none`
  for a deployment that brought none, as when its contracts mark no read model for EI. Only while it
  is `exported` does a view of the application or the description of its business leave. The role's
  catalog names one that is `paused`, without the reasons, and does not name one that is `none`.
  """
  @type state :: {:exported, Ecto.UUID.t()} | {:paused, [String.t(), ...]} | :none

  @doc "An export document is at most this many bytes."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: Document.max_bytes()

  @doc """
  Reads `bytes`, an export document sent with a manifest of the application named `application`:
  what EHOS keeps of it, or why it is refused, each reason naming the document.
  """
  @spec read(binary(), String.t()) :: {:ok, Document.kept()} | {:error, [String.t(), ...]}
  defdelegate read(bytes, application), to: Document

  @doc """
  The export of a deployment or a build, from what it keeps: `ei_export_document_id` and
  `ei_export_refusal` (`t:state/0`).
  """
  @spec export_state(%{
          required(:ei_export_document_id) => Ecto.UUID.t() | nil,
          required(:ei_export_refusal) => [String.t()] | nil,
          optional(atom()) => term()
        }) :: state()
  def export_state(%{ei_export_document_id: id}) when is_binary(id), do: {:exported, id}
  def export_state(%{ei_export_refusal: [_ | _] = reasons}), do: {:paused, reasons}
  def export_state(_none), do: :none

  @doc """
  The export of a deployment or a build as EHOS's API and the console show it: `state`, one of
  `exported`, `paused` and `none`, and the reasons of a refusal, else none; for no deployment,
  `none`.
  """
  @spec shown(map() | nil) :: %{state: String.t(), reasons: [String.t()]}
  def shown(nil), do: %{state: "none", reasons: []}

  def shown(kept) do
    case export_state(kept) do
      {:exported, _id} -> %{state: "exported", reasons: []}
      {:paused, reasons} -> %{state: "paused", reasons: reasons}
      :none -> %{state: "none", reasons: []}
    end
  end

  @doc """
  What `to`, the candidate's export document, lets out that `from`, production's, does not, and
  what stops leaving, each decoded as kept, or nil for none (`Ehos.EiExport.Changes.changes/3`).
  `let_out` holds the other documents whose pseudonyms recipients have.
  """
  @spec changes(map() | nil, map() | nil, [map()]) :: Changes.t()
  defdelegate changes(from, to, let_out \\ []), to: Changes

  @doc """
  The fields, as `view.field`, of the personal values that `to` starts to let out, and of the values
  it lets out as they are where they were pseudonyms for recipients
  (`Ehos.EiExport.Changes.personal_started/3`): a promotion that does widens authority (D-119).
  """
  @spec personal_started(map() | nil, map() | nil, [map()]) :: [String.t()]
  defdelegate personal_started(from, to, let_out \\ []), to: Changes

  @doc """
  Keeps `kept` as the application `application_id`'s, inside the transaction that records the
  deployment or the build that brought it, and returns its id: one the application has under its
  digest already is the same row. It takes the application's export documents' lock shared, after
  the assistant documents', in the order Ehos.Deployments.Locks gives, so a removal waits for the
  row that names it.
  """
  @spec keep(Ecto.UUID.t(), Document.kept()) :: Ecto.UUID.t()
  def keep(application_id, %{document: document, digest: digest}) do
    :ok = documents_lock(application_id, :shared)

    # on_conflict decides against a deployment keeping the same document at the same time.
    {_count, _} =
      Repo.insert_all(
        ExportDocument,
        [
          %{
            id: Ecto.UUID.generate(),
            application_id: application_id,
            digest: digest,
            document: document,
            exported_views: Document.exported_views(document)
          }
        ],
        on_conflict: :nothing,
        conflict_target: [:application_id, :digest]
      )

    Repo.one!(
      from e in ExportDocument,
        where: e.application_id == ^application_id and e.digest == ^digest,
        select: e.id
    )
  end

  @doc "The document kept under `id`, as decoded; nil for none."
  @spec document(Ecto.UUID.t() | nil) :: map() | nil
  def document(nil), do: nil

  def document(id),
    do: Repo.one(from e in ExportDocument, where: e.id == ^id, select: e.document)

  @doc "The documents kept under `ids`, as decoded, by id, in one query."
  @spec documents([Ecto.UUID.t()]) :: %{Ecto.UUID.t() => map()}
  def documents([]), do: %{}

  def documents(ids) do
    Repo.all(from e in ExportDocument, where: e.id in ^ids, select: {e.id, e.document})
    |> Map.new()
  end

  @doc "How many views leave of each document kept under `ids`, by id, without the documents."
  @spec exported_views([Ecto.UUID.t()]) :: %{Ecto.UUID.t() => pos_integer()}
  def exported_views([]), do: %{}

  def exported_views(ids) do
    Repo.all(from e in ExportDocument, where: e.id in ^ids, select: {e.id, e.exported_views})
    |> Map.new()
  end

  @doc """
  Takes the application's export documents' lock for a removal, before the row that names a
  document is deleted: a registration takes it shared before it writes its build, so it waits here
  rather than on a build row that a removal has deleted and still holds.
  """
  @spec lock_for_removal(Ecto.UUID.t()) :: :ok
  def lock_for_removal(application_id), do: documents_lock(application_id, :exclusive)

  @doc """
  Removes, of the application `application_id`'s documents `ids`, each that no deployment and no
  build names: inside the transaction that removed a build, under the documents' lock. Returns how
  many were removed.
  """
  @spec remove_unkept(Ecto.UUID.t(), [Ecto.UUID.t()]) :: non_neg_integer()
  def remove_unkept(_application_id, []), do: 0

  def remove_unkept(application_id, ids) do
    :ok = documents_lock(application_id, :exclusive)

    {removed, _} =
      Repo.delete_all(
        from e in ExportDocument,
          as: :e,
          where: e.id in ^ids and e.application_id == ^application_id,
          where:
            not exists(
              from d in "deployments",
                where: d.ei_export_document_id == parent_as(:e).id,
                select: 1
            ) and
              not exists(
                from b in "application_builds",
                  where: b.ei_export_document_id == parent_as(:e).id,
                  select: 1
              )
      )

    removed
  end

  # A transaction's advisory lock on the application's export documents, released when it ends.
  defp documents_lock(application_id, :shared) do
    _ =
      Repo.query!("SELECT pg_advisory_xact_lock_shared(hashtextextended($1, 0))", [
        "ei_export_documents:" <> application_id
      ])

    :ok
  end

  defp documents_lock(application_id, :exclusive) do
    _ =
      Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
        "ei_export_documents:" <> application_id
      ])

    :ok
  end
end
