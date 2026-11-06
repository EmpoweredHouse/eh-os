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

  import Ecto.Changeset

  alias Ehos.Applications.Application
  alias Ehos.Authority.Principal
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

  @doc """
  The level and the reply domains a person agrees to, from `agreed` (`:level`, `:reply_domains`):
  a level of `:internal` or `:external`, and at most 8 reply domains, each text of at most 253
  bytes, kept once each and sorted. Whether a deployment asks for them is the
  decision's to check (`Ehos.Mail.Agreements.agree/4`).
  """
  @spec changeset(map()) :: Ecto.Changeset.t()
  def changeset(agreed) when is_map(agreed) do
    # Both read from the keys the decision documents, so no other key holds one of them.
    %__MODULE__{}
    |> cast(%{level: Map.get(agreed, :level)}, [:level])
    |> validate_required([:level])
    |> domains(Map.get(agreed, :reply_domains, []))
  end

  # At most 8 domains, each text of at most 253 bytes: bounded before any of them is read, as a
  # request decoded from JSON may hold any number of anything.
  defp domains(changeset, domains) when is_list(domains) and length(domains) <= 8 do
    if Enum.all?(domains, &(is_binary(&1) and byte_size(&1) <= 253)),
      # Each domain as given, a blank one included: the decision refuses it as not asked for.
      do:
        cast(changeset, %{reply_domains: domains |> Enum.uniq() |> Enum.sort()}, [:reply_domains],
          empty_values: []
        ),
      else: add_error(changeset, :reply_domains, "is not a list of domains")
  end

  defp domains(changeset, _domains),
    do: add_error(changeset, :reply_domains, "is not a list of at most 8 domains")
end
