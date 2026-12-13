defmodule Ehos.Assistants do
  @moduledoc """
  What each application opens to an AI assistant (D-214): its assistant document, `ehos.assistant/v1`,
  read with the deployment or the build that brings it, and kept with them.

  `read/2` reads a document against the manifest it came with (`Ehos.Assistants.Document`).
  `keep/2` keeps it once per application, by its digest, inside the decision that records a
  deployment or registers a build, which then names it; a promotion's deployment, a rotation and a
  build's deployment name the one they were made from. The document in force in an environment is
  the one the deployment in force there names (`Ehos.Deployments.assistant_document_in_force/2`);
  none, and the application opens nothing there. An assistant is served it as
  `Ehos.Assistants.Document.served/1` gives it (`Ehos.Deployments.assistants_in_force/2`), with
  what the rules of today refuse in its texts and labels left out. One a build brought is removed with it once no
  deployment and no other build names it (`remove_unkept/2`).

  What one document opens that the one in force hides is `Ehos.Applications.opened/2`: a
  deployment or a promotion that opens any capability more needs `ehos.application.register`, as
  one that puts another authority in force does.
  """

  use Boundary,
    deps: [Ehos.Applications, Ehos.Landscape, Ehos.Repo, Ehos.Text],
    exports: [AssistantDocument, Document]

  import Ecto.Query

  alias Ehos.Assistants.{AssistantDocument, Document}
  alias Ehos.Repo

  @doc "An assistant document is at most this many bytes."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: Document.max_bytes()

  @doc """
  Reads `bytes`, an assistant document sent with the manifest whose canonical or authority form is
  `manifest`: what EHOS keeps of it, or why it is refused, each reason naming the document.
  """
  @spec read(binary(), map()) :: {:ok, Document.kept()} | {:error, [String.t(), ...]}
  defdelegate read(bytes, manifest), to: Document

  @doc """
  Keeps `kept` as the application `application_id`'s, inside the transaction that records the
  deployment or registers the build that brought it, and returns its id: one the application has
  under its digest already is the same row.
  """
  @spec keep(Ecto.UUID.t(), Document.kept()) :: Ecto.UUID.t()
  def keep(application_id, %{document: document, digest: digest}) do
    # Shared with whatever else keeps the application's documents, exclusive to a build's expiry
    # removing them: a document is never removed while it is being named.
    :ok = documents_lock(application_id, :shared)

    {_count, _} =
      Repo.insert_all(
        AssistantDocument,
        [
          %{
            id: Ecto.UUID.generate(),
            application_id: application_id,
            digest: digest,
            document: document
          }
        ],
        on_conflict: :nothing,
        conflict_target: [:application_id, :digest]
      )

    Repo.one!(
      from a in AssistantDocument,
        where: a.application_id == ^application_id and a.digest == ^digest,
        select: a.id
    )
  end

  @doc "The document kept under `id`, as decoded; nil for none."
  @spec document(Ecto.UUID.t() | nil) :: map() | nil
  def document(nil), do: nil

  def document(id),
    do: Repo.one(from a in AssistantDocument, where: a.id == ^id, select: a.document)

  @doc "The documents kept under `ids`, as decoded, by id, in one query."
  @spec documents([Ecto.UUID.t()]) :: %{Ecto.UUID.t() => map()}
  def documents(ids) do
    Repo.all(from a in AssistantDocument, where: a.id in ^ids, select: {a.id, a.document})
    |> Map.new()
  end

  @doc """
  Takes the application's assistant documents' lock for a removal, before the row that names a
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
        from a in AssistantDocument,
          as: :a,
          where: a.id in ^ids and a.application_id == ^application_id,
          where:
            not exists(
              from d in "deployments",
                where: d.assistant_document_id == parent_as(:a).id,
                select: 1
            ) and
              not exists(
                from b in "application_builds",
                  where: b.assistant_document_id == parent_as(:a).id,
                  select: 1
              )
      )

    removed
  end

  # A transaction's advisory lock on the application's assistant documents, released when it ends.
  defp documents_lock(application_id, :shared) do
    _ =
      Repo.query!("SELECT pg_advisory_xact_lock_shared(hashtextextended($1, 0))", [
        "assistant_documents:" <> application_id
      ])

    :ok
  end

  defp documents_lock(application_id, :exclusive) do
    _ =
      Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
        "assistant_documents:" <> application_id
      ])

    :ok
  end
end
