defmodule Ehos.Resources.Resource do
  @moduledoc """
  Something real that satisfies a kind of need (D-54): a PostgreSQL instance EHOS
  manages as a CloudNativePG `Cluster` in `ehos-data`, which the chart installs, or a PostgreSQL
  database outside the installation, which the chart lists (D-170). EHOS registers each when it
  starts.

  `provider` says which: `cloudnativepg` or `external`. Only an `external` one has a `host`, a
  `port` and a `database`, the one database EHOS is given there; none of them is secret.

  `session_connections` is how many connections people's database sessions may take on it
  (D-149), as the chart says.

  `listed` says whether the chart's list, as the last install or upgrade registered it, still
  names the resource. One it no longer names stays registered for the bindings that name it, and is
  bound nowhere new: a person's bind is refused, and an environment template's default, which a new
  ephemeral environment copies as it is, gives a first deployment no schema there.

  `gone` says whether the chart marks a database outside the installation gone for good (D-192),
  as the last install or upgrade registered it. Nothing new is bound to one: a person's bind is
  refused, and a new ephemeral environment does not copy its template's default there.

  `serves` says whether it serves production environments or non-production ones (D-57). It is
  nil until a person sets it, once, and a resource whose class is not set is bound nowhere.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  @typedoc "The class of environments a resource serves (D-57)."
  @type serves :: :production | :non_production

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "resources" do
    field :name, :string
    field :kind, :string
    field :provider, :string
    field :version, :integer
    field :host, :string
    field :port, :integer
    field :database, :string
    field :session_connections, :integer, default: 10
    field :listed, :boolean, default: true
    field :gone, :boolean, default: false
    field :serves, Ecto.Enum, values: [:production, :non_production]
    field :serves_set_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end
end
