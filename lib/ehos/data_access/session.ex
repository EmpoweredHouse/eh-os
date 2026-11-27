defmodule Ehos.DataAccess.Session do
  @moduledoc """
  A person's database session on one application in one environment, as the governance plane
  decided and recorded it (D-116, D-171): who, where, at which level, the role's name on the
  instance, the verifier of the password the person's client made while the session lasts, never
  the password, and when it opened, was applied, expires, ended and why.

  `gone_at` is when its `EhosSession` was gone from the cluster: until then it counts in its
  instance's sessions' share (D-149).

  `ends_with_role_binding` says that its end is the end of the role binding it is held through,
  less the clock margin, earlier than what it asked or the session maximum (D-203).
  """

  use Ecto.Schema

  alias Ehos.Applications.Application
  alias Ehos.Authority.Principal
  alias Ehos.Environments.Environment
  alias Ehos.Resources.Resource

  @typedoc "Why a session ended."
  @type end_reason ::
          :ended
          | :expired
          | :not_applied
          | :refused
          | :deployment
          | :gone
          | :revoked

  @type t :: %__MODULE__{}

  @end_reasons [:ended, :expired, :not_applied, :refused, :deployment, :gone, :revoked]

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "data_sessions" do
    belongs_to :person, Principal
    belongs_to :application, Application
    belongs_to :environment, Environment
    belongs_to :resource, Resource
    field :level, Ecto.Enum, values: [:read, :write]
    field :role, :string
    field :verifier, :string, redact: true
    field :public_key, :string
    field :opened_at, :utc_datetime_usec
    field :applied_at, :utc_datetime_usec
    field :expires_at, :utc_datetime_usec
    field :ends_with_role_binding, :boolean, default: false
    field :ended_at, :utc_datetime_usec
    field :end_reason, Ecto.Enum, values: @end_reasons
    belongs_to :ended_by, Principal
    field :gone_at, :utc_datetime_usec

    timestamps(type: :utc_datetime_usec)
  end

  @doc "The reasons a session ends for."
  @spec end_reasons() :: [end_reason()]
  def end_reasons, do: @end_reasons

  @doc "Where a session stands: `:opening` until its role is applied, `:open`, then `:ended`."
  @spec state(t()) :: :opening | :open | :ended
  def state(%__MODULE__{ended_at: %DateTime{}}), do: :ended
  def state(%__MODULE__{applied_at: nil}), do: :opening
  def state(%__MODULE__{}), do: :open

  @doc "The name of a session's `EhosSession`: its role's, `-` for `_` (D-171)."
  @spec object_name(t() | String.t()) :: String.t()
  def object_name(%__MODULE__{role: role}), do: object_name(role)
  def object_name(role) when is_binary(role), do: String.replace(role, "_", "-")
end
