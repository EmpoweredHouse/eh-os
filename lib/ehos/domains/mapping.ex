defmodule Ehos.Domains.Mapping do
  @moduledoc """
  A domain of the company's own mapped to one public entry of an application in a production
  environment (D-155): the domain as `Ehos.Domains.Name` keeps it, the application, the
  environment and the entry, who mapped it, its state, and its DNS check.

  The states, as D-155 names them:

    * `:waiting_for_dns` — EHOS checks the DNS, with backoff, until it agrees;
    * `:issuing` — the DNS agrees, and the domain waits for its certificate;
    * `:switching` — the certificate is ready, and the application moves to the domain;
    * `:active` — the application answers at the domain alone;
    * `:failed` — no certificate was issued;
    * `:lost` — the DNS stopped agreeing after the mapping was switched.

  `check` is the last check as `Ehos.Domains.Check` gives it, kept as JSON; `next_check_at` when
  the next is due, and `disagreed` how many checks in a row did not agree.
  """

  use Ecto.Schema

  alias Ehos.Applications.Application
  alias Ehos.Authority.Principal
  alias Ehos.Environments.Environment

  @type state :: :waiting_for_dns | :issuing | :switching | :active | :failed | :lost

  @type t :: %__MODULE__{}

  @states [:waiting_for_dns, :issuing, :switching, :active, :failed, :lost]

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "domain_mappings" do
    field :name, :string
    belongs_to :application, Application
    belongs_to :environment, Environment
    field :entry, :string
    field :state, Ecto.Enum, values: @states
    belongs_to :mapped_by, Principal
    field :check, :map
    field :checked_at, :utc_datetime_usec
    field :next_check_at, :utc_datetime_usec
    field :disagreed, :integer, default: 0

    timestamps(type: :utc_datetime_usec)
  end

  @doc "Every state a mapping can be in, in the order D-155 names them."
  @spec states() :: [state()]
  def states, do: @states
end
