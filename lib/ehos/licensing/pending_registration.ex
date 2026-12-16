defmodule Ehos.Licensing.PendingRegistration do
  @moduledoc """
  The registration an administrator started (D-212): the codes and the address the license server
  gave, when the installation polls next and how often, until when the code holds, and how it
  ended. One row, which a new registration replaces, so every governance node shows the same code.
  """

  use Ecto.Schema

  alias Ehos.Authority.Principal

  @type t :: %__MODULE__{}

  @primary_key {:id, :boolean, autogenerate: false}
  @foreign_key_type :binary_id
  schema "licensing_registration" do
    field :device_code, :string, redact: true
    field :user_code, :string
    field :verification_uri, :string
    field :verification_uri_complete, :string
    field :interval, :integer
    field :next_poll_at, :integer
    field :expires_at, :integer
    field :state, Ecto.Enum, values: [:pending, :registered, :denied, :expired, :failed]
    belongs_to :started_by, Principal
    field :started_at, :integer
  end
end
