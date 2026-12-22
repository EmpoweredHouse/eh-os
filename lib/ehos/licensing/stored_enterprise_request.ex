defmodule Ehos.Licensing.StoredEnterpriseRequest do
  @moduledoc """
  The installation's Enterprise request (D-251): the state of the last request as the license
  server last said it in the answer to a report, when that was known, and when a person last opened
  the license server's page to ask for one. One row.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key {:id, :boolean, autogenerate: false}
  schema "licensing_enterprise_request" do
    field :request_id, :string
    field :state, Ecto.Enum, values: [:waiting, :accepted, :licensed, :closed]
    field :asked_at, :integer
    field :terms_agreed, :boolean
    field :decide_by, :integer
    field :license_by, :integer
    field :license, :string
    field :reason, :string
    field :state_known_at, :integer
    field :page_opened_at, :integer
  end
end
