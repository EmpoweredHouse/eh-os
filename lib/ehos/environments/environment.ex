defmodule Ehos.Environments.Environment do
  @moduledoc """
  An environment: a separate instance of the platform, with its own data, credentials and
  policies (docs/architecture/operation/environments.md). Its row in the governance database is
  what a binding's scope and a credential's audience name.

  The name is a DNS label, because it is also the `EhosEnvironment`'s `metadata.name` and part of
  a credential's audience, `<application>/<environment>`, and at most 54 characters, since the
  operator makes the namespace `ehos-env-<name>` (D-55). The type is one of the `EhosEnvironment`
  types.

  A removed environment keeps its row, with `removed_at`, because the audit record names it (D-58).

  An ephemeral environment that an application's member made names the application it belongs to,
  the template it was made from, who made it and when it expires; one the release command made
  may lack them. A production environment has none of these, which the database checks too. `Ehos.EnvironmentLifecycle` sets them, never cast from a
  request.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Cluster.Quota
  alias Ehos.Environments.Quotas

  @type t :: %__MODULE__{}

  @max_name_length 54

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "environments" do
    field :name, :string
    field :type, Ecto.Enum, values: [:production, :ephemeral]
    field :removed_at, :utc_datetime

    # D-98: an ephemeral environment's owner, template, maker and expiry.
    belongs_to :application, Ehos.Applications.Application
    belongs_to :template, Ehos.Environments.Template
    belongs_to :created_by, Ehos.Authority.Principal
    field :expires_at, :utc_datetime
    # #2369: when a person last extended it; nil until then, its life counted from `inserted_at`.
    field :extended_at, :utc_datetime
    # D-98: the quota and limits an ephemeral environment got when it was made, from its template
    # over the chart's. D-143: any other's own, set through EHOS, merged over the chart's; nil for
    # the chart's alone.
    field :quota, :map
    field :limits, {:array, :map}
    # D-98: the seed profile an ephemeral environment's applications are seeded with, as its
    # template named it when it was made; nil when it named none, and for production.
    field :seed_profile, :string
    # D-161, rule 8: whether an ephemeral environment takes its template's role entries and people
    # agreement, chosen when it is made; true for production, which has no template.
    field :template_entries, :boolean, default: true
    # D-161, rule 3: when it got its template's role entries as role bindings, once its first
    # version was in force; nil until then, and always for production.
    field :template_role_bindings_at, :utc_datetime

    # The database's clock writes it, as it writes an audit event's time, which is compared with it.
    field :inserted_at, :utc_datetime, read_after_writes: true
    timestamps(type: :utc_datetime, inserted_at: false)
  end

  @doc "The longest name an environment may have: 63 characters of a namespace less `ehos-env-`."
  @spec max_name_length() :: pos_integer()
  def max_name_length, do: @max_name_length

  @doc "A changeset that creates an environment."
  @spec create_changeset(t(), map()) :: Ecto.Changeset.t()
  def create_changeset(environment, attrs) do
    environment
    |> cast(attrs, [:name, :type])
    |> validate_required([:name, :type])
    |> validate_length(:name, max: @max_name_length)
    |> validate_format(:name, ~r/\A[a-z0-9]([-a-z0-9]*[a-z0-9])?\z/,
      message:
        "must be lowercase letters, digits and dashes, starting and ending with a letter or digit"
    )
    |> unique_constraint(:name, message: "is already an environment's name")
    |> check_constraint(:name, name: :name_is_a_dns_label)
    |> check_constraint(:name, name: :name_fits_a_namespace)
    |> check_constraint(:type, name: :production_is_nobodys)
    |> check_constraint(:application_id, name: :owned_is_ephemeral_and_expires)
  end

  @doc """
  `changeset` of an ephemeral environment with whether it takes its template's role entries and
  people agreement (D-161, rule 8): `template_entries` in `attrs`, true when it is not given.
  """
  @spec template_entries_changeset(Ecto.Changeset.t(), map()) :: Ecto.Changeset.t()
  def template_entries_changeset(changeset, attrs) do
    changeset
    |> cast(attrs, [:template_entries])
    |> validate_required([:template_entries])
  end

  @doc """
  A changeset that sets, changes or clears an environment's own `quota` and `limits` (D-143):
  normalized as a `ResourceQuota` writes them, an empty one nil, and both held to the
  installation's ceiling when the change gives either (`Ehos.Environments.Quotas.check_own/2`).
  """
  @spec quota_changeset(t(), map()) :: Ecto.Changeset.t()
  def quota_changeset(environment, attrs) do
    environment
    |> cast(attrs, [:quota, :limits])
    |> update_change(:quota, &empty_as_nil(Quota.normalized(&1)))
    |> update_change(:limits, &empty_as_nil(Quota.normalized_limits(&1)))
    |> held_to_ceiling()
  end

  defp held_to_ceiling(%Ecto.Changeset{valid?: false} = changeset), do: changeset

  defp held_to_ceiling(changeset) do
    if changed?(changeset, :quota) or changed?(changeset, :limits) do
      case Quotas.check_own(get_field(changeset, :quota), get_field(changeset, :limits)) do
        :ok -> changeset
        {:error, field, why} -> add_error(changeset, field, why)
      end
    else
      changeset
    end
  end

  defp empty_as_nil(empty) when empty in [%{}, []], do: nil
  defp empty_as_nil(given), do: given
end
