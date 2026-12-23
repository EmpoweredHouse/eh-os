defmodule Ehos.DomainFeed.Part do
  @moduledoc """
  One part of an item (D-EI), its fields as `EhosContract.GraphRenderer.Business.Part` gave
  them, and its `position` in the item. `part` is the part's id. It is never changed. `words` is
  nil for a part kept before EHOS stored it.
  """
  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key false

  schema "domain_feed_parts" do
    field :activation_id, :id, primary_key: true
    field :position, :integer, primary_key: true
    field :part, :string
    field :scope, :string
    field :key, :string
    field :heading, :string
    field :index, :integer
    field :count, :integer
    field :markdown, :string
    field :rules, :integer
    field :words, :integer
    field :bytes, :integer
    field :over_budget, :boolean
  end
end
