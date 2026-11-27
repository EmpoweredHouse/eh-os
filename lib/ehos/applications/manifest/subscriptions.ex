defmodule Ehos.Applications.Manifest.Subscriptions do
  @moduledoc """
  The key of a manifest's `needs` that the contracts add, not `ehos.yaml`: `subscribes`, the
  integration events of other applications the application subscribes to, from
  `ehos.manifest/v10` (D-41). It is read here, beside `ehos.yaml`'s keys, so that its refusals name
  `needs.subscribes`.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.Manifest.{Strict, Subscription}

  @type t :: %__MODULE__{}

  @max_subscriptions 100

  @primary_key false
  embedded_schema do
    embeds_many :subscribes, Subscription
  end

  @doc "The most integration events a manifest may subscribe to."
  @spec max_subscriptions() :: pos_integer()
  def max_subscriptions, do: @max_subscriptions

  @doc """
  Reads `needs.subscribes` of the manifest `params`, which is a v10 or later's, of `application`
  (nil when its name is refused), a utility service's when `service?`. A utility service subscribes
  to nothing (D-175): its list is left out or empty, and one that holds anything is refused whole.
  """
  @spec changeset(map(), String.t() | nil, String.t(), boolean()) :: Ecto.Changeset.t()
  def changeset(needs, application, schema, service?) do
    params = Strict.as_the_schema_has_them(needs, arrays: ~w(subscribes), objects: [])

    %__MODULE__{}
    |> cast(params, [])
    |> cast_subscriptions(params, application, schema, service?)
  end

  defp cast_subscriptions(changeset, params, _application, _schema, true = _service?) do
    if params["subscribes"] in [nil, []],
      do: changeset,
      else:
        add_error(
          changeset,
          :subscribes,
          "is not for a utility service, which subscribes to no event: remove it"
        )
  end

  defp cast_subscriptions(changeset, _params, application, schema, false = _service?) do
    changeset
    |> cast_embed(:subscribes, with: &Subscription.changeset(&1, &2, application, schema))
    |> Strict.validate_unique_names(:subscribes)
    |> validate_count()
  end

  defp validate_count(changeset) do
    case changeset |> get_field(:subscribes) |> length() do
      count when count > @max_subscriptions ->
        add_error(
          changeset,
          :subscribes,
          "lists #{count} subscriptions; at most #{@max_subscriptions} are accepted"
        )

      _count ->
        changeset
    end
  end
end
