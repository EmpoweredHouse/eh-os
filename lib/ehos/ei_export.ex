defmodule Ehos.EiExport do
  @moduledoc """
  What of each application's read models leaves for the `ei` role (D-EI): its export document,
  `ehos.ei_export/v1`, read with the deployment that brings it, and kept with it.

  `read/2` reads a document against the application the manifest deploys
  (`Ehos.EiExport.Document`). `keep/2` keeps it once per application, by its digest, inside the
  decision that records the deployment, which then names it; a promotion's deployment and a
  rotation name the one they were made from. A document refused does not refuse the deployment:
  the deployment keeps the reasons, and its export is paused. The export of an application in an
  environment is that of the deployment in force there (`export_state/1`).

  A build carries no export document, and a deployment is never removed, so a document is never
  removed either.
  """

  use Boundary,
    deps: [Ehos.Applications, Ehos.Landscape, Ehos.Repo, Ehos.Text],
    exports: [Document, ExportDocument]

  import Ecto.Query

  alias Ehos.EiExport.{Document, ExportDocument}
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
  The export of a deployment, from what it keeps: `ei_export_document_id` and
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
  Keeps `kept` as the application `application_id`'s, inside the transaction that records the
  deployment that brought it, and returns its id: one the application has under its digest
  already is the same row.
  """
  @spec keep(Ecto.UUID.t(), Document.kept()) :: Ecto.UUID.t()
  def keep(application_id, %{document: document, digest: digest}) do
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

  @doc "How many views leave of each document kept under `ids`, by id, without the documents."
  @spec exported_views([Ecto.UUID.t()]) :: %{Ecto.UUID.t() => pos_integer()}
  def exported_views([]), do: %{}

  def exported_views(ids) do
    Repo.all(from e in ExportDocument, where: e.id in ^ids, select: {e.id, e.exported_views})
    |> Map.new()
  end
end
