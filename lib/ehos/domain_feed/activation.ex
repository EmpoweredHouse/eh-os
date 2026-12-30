defmodule Ehos.DomainFeed.Activation do
  @moduledoc """
  A deployment that became active in a production environment (D-EI), recorded in the transaction
  that made it active, or by the backfill for one active before the feed was: `activated_at` is
  nil and `backfilled` true for those. `id` numbers the activations in the order they commit, and
  orders the feed. `graph` says whether the deployment carried a domain's graph document. It is
  never changed.
  """
  use Ecto.Schema

  @type t :: %__MODULE__{}

  @foreign_key_type :binary_id

  schema "domain_activations" do
    field :deployment_id, :binary_id
    field :application_id, :binary_id
    field :environment_id, :binary_id
    field :image, :string
    field :activated_at, :utc_datetime_usec
    field :backfilled, :boolean, default: false
    field :graph, :boolean
    field :inserted_at, :utc_datetime_usec, read_after_writes: true
  end
end
