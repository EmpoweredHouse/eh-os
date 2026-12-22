defmodule Ehos.DomainFeed.Item do
  @moduledoc """
  What the feed serves of an activation (D-EI): its kind, `"full"` or `"change"`, the versions it
  is counted from and to, the renderer that wrote it and when, and its parts, in order. It is
  never changed.
  """
  use Ecto.Schema

  alias Ehos.DomainFeed.Part

  @type t :: %__MODULE__{}

  @primary_key {:activation_id, :id, autogenerate: false}

  schema "domain_feed_items" do
    field :kind, :string
    field :from_version, :string
    field :to_version, :string
    field :since, :string
    field :renderer, :string
    field :published_at, :utc_datetime_usec, read_after_writes: true

    has_many :parts, Part,
      foreign_key: :activation_id,
      references: :activation_id,
      preload_order: [asc: :position]
  end
end
