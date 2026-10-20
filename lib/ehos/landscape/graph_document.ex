defmodule Ehos.Landscape.GraphDocument do
  @moduledoc """
  A domain's graph document as EHOS keeps it (D-123): what `Ehos.Landscape.Document.read/2` kept
  of one a deployment brought, once per application by `digest`, the digest EHOS computed over it,
  never the document's own. It is never changed; each deployment that carried it names it.
  """

  use Ecto.Schema

  alias Ehos.Applications.Application

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "graph_documents" do
    belongs_to :application, Application
    field :digest, :string
    field :domain, :string
    field :document, :map
    field :inserted_at, :utc_datetime_usec, read_after_writes: true
  end
end
