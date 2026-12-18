defmodule Ehos.Licensing.StoredEnterpriseRequest do
  @moduledoc """
  The installation's Enterprise request (D-251): what an administrator last asked with, when, by
  whom and how the call ended, and the state of the last request as the license server last said
  it. One row.
  """

  use Ecto.Schema

  alias Ehos.Authority.Principal

  @type t :: %__MODULE__{}

  @primary_key {:id, :boolean, autogenerate: false}
  @foreign_key_type :binary_id
  schema "licensing_enterprise_request" do
    field :legal_name, :string
    field :country, :string
    field :contact, :string
    field :sent_at, :integer
    field :result, :string
    field :sent_request_id, :string
    belongs_to :sent_by, Principal
    field :request_id, :string
    field :state, Ecto.Enum, values: [:waiting, :accepted, :licensed, :closed]
    field :asked_at, :integer
    field :decide_by, :integer
    field :license_by, :integer
    field :license, :string
    field :reason, :string
    field :state_known_at, :integer
  end
end
