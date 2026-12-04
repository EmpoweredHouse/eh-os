defmodule Ehos.SignIn.AssistantClient do
  @moduledoc """
  An AI assistant's client that the installation lists (D-214): the URL of its Client ID Metadata
  Document, which is its `client_id`, whether it is a program on the person's computer, such as
  Claude Code, and who listed it.
  """

  use Ecto.Schema

  alias Ehos.Authority.Principal

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "assistant_clients" do
    field :url, :string
    field :on_computer, :boolean, default: false
    belongs_to :listed_by, Principal
    field :inserted_at, :utc_datetime_usec, read_after_writes: true
  end
end
