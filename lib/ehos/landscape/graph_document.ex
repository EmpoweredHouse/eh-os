defmodule Ehos.Landscape.GraphDocument do
  @moduledoc """
  A graph document as EHOS keeps it (D-123): what `Ehos.Landscape.Document.read/2` kept of one a
  deployment brought, once per application by `digest`, the digest EHOS computed over it, never
  the document's own. It is never changed; each deployment that carried it names it.

  `kind` is `"domain"`, or, since D-134, `"contract"` or `"process"`, whose `name` is the
  contract's or the process module's id; `domain` is the name of the domain it is of.
  """

  use Ecto.Schema

  alias Ehos.Applications.Application

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "graph_documents" do
    belongs_to :application, Application
    field :digest, :string
    field :kind, :string, default: "domain"
    field :name, :string
    # D-134: its domain's module, as the document names it; the database writes it.
    field :module, :string, read_after_writes: true
    field :domain, :string
    field :document, :map
    # D-132: whether its names are kept beside it; false for one an older EHOS kept during an
    # upgrade, whose names are read from it.
    field :names_kept, :boolean, default: true

    # D-EI: the digest of the schema it was pruned with (`Ehos.Landscape.Document.schema_digest/0`);
    # nil for one kept before EHOS recorded it.
    field :schema_digest, :string
    field :inserted_at, :utc_datetime_usec, read_after_writes: true
  end
end
