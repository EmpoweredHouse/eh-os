defmodule Ehos.Mail.Agreement do
  @moduledoc """
  An agreement that an application's workload in an environment may send mail through EHOS
  (D-140): to the company's people only (`:internal`) or to any address as well (`:external`),
  with reply addresses in the domains it names. Given by someone who holds `ehos.mail.manage`, only
  while a deployment of the application in force there asks, at a level no wider and for domains
  among those it names; it holds across the application's deployments there until it is changed
  or withdrawn, and sends only as far as the active one still asks.
  """

  use Ecto.Schema

  alias Ehos.Accounts.Principal
  alias Ehos.Applications.Application
  alias Ehos.Environments.Environment

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "mail_agreements" do
    belongs_to :application, Application
    belongs_to :environment, Environment
    field :level, Ecto.Enum, values: [:internal, :external]
    field :reply_domains, {:array, :string}, default: []
    belongs_to :agreed_by, Principal

    timestamps(type: :utc_datetime_usec)
  end
end
