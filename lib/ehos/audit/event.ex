defmodule Ehos.Audit.Event do
  @moduledoc """
  One decision the platform made, allowed or refused (D-39). Rows are only ever inserted: the
  runtime role may not change them, and a trigger refuses it to everyone else.
  """

  use Ecto.Schema

  alias Ehos.Applications.Application
  alias Ehos.Authority.Principal
  alias Ehos.Environments.Environment

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "audit_events" do
    field :occurred_at, :utc_datetime_usec, read_after_writes: true
    belongs_to :actor, Principal
    field :via, Ecto.Enum, values: [:console, :release, :api, :governance, :ei]
    field :action, :string
    field :capability, :string
    field :outcome, Ecto.Enum, values: [:allowed, :refused]
    field :reason, :string
    belongs_to :application, Application
    belongs_to :environment, Environment
    belongs_to :subject, Principal
    field :details, :map, default: %{}
  end
end
