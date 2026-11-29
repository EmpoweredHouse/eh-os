defmodule Ehos.Applications.Manifest.Subscription do
  @moduledoc """
  An integration event of another application that an application subscribes to, in
  `needs.subscribes` from `ehos.manifest/v10` (D-41): its versioned name, and the engine consumers of
  the application that take it, each `<contract id>:inbox:<name>` (D-206). The name is authority,
  granted per environment; the consumers grant nothing and say how many durable consumers the
  transport keeps for it.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.Manifest.Strict

  @type t :: %__MODULE__{}

  @max_consumers 20
  @max_consumer 255
  # `<contract id>:inbox:<name>`, a contract id being a namespace and dotted snake_case segments.
  @consumer ~r/\A[a-z][a-z0-9-]*(\.[a-z][a-z0-9_]*)+:inbox:[a-z][a-z0-9_]*\z/

  @primary_key false
  embedded_schema do
    field :name, :string
    field :consumers, {:array, :string}
  end

  @doc "The most engine consumers a subscription may name."
  @spec max_consumers() :: pos_integer()
  def max_consumers, do: @max_consumers

  @doc false
  @spec changeset(t(), map(), String.t() | nil, String.t()) :: Ecto.Changeset.t()
  def changeset(subscription, params, application, schema) do
    subscription
    |> cast(params, [:name, :consumers])
    |> Strict.refuse_unknown(params, ~w(name consumers), schema)
    |> validate_required([:name, :consumers])
    |> Strict.validate_event_name(:name, nil)
    |> validate_not_own(application)
    |> validate_length(:consumers, min: 1, max: @max_consumers)
    # Past its bound, the list is refused by its length alone, not once for each of its entries.
    |> Strict.if_field_valid(:consumers, &validate_each_consumer(&1, application))
  end

  defp validate_each_consumer(changeset, application) do
    changeset
    |> Strict.refuse_null(:consumers)
    # Ecto casts null into a list of strings as nil, which `refuse_null/2` has refused.
    |> Strict.if_field_valid(
      :consumers,
      &Strict.validate_each_length(&1, :consumers, "a consumer", @max_consumer)
    )
    |> Strict.if_field_valid(:consumers, &validate_consumers(&1, application))
    |> Strict.validate_unique(:consumers)
  end

  # The publisher's side approves what leaves an application; a name of its own it already has.
  defp validate_not_own(changeset, application) when is_binary(application) do
    validate_change(changeset, :name, fn :name, name ->
      if Strict.event_namespace(name) == application,
        do: [name: "is the application's own: an application does not subscribe to itself"],
        else: []
    end)
  end

  defp validate_not_own(changeset, _application), do: changeset

  # A consumer is an inbox of one of the application's contracts, whose id is under its namespace.
  defp validate_consumers(changeset, application) when is_binary(application) do
    validate_change(changeset, :consumers, fn :consumers, consumers ->
      for consumer <- consumers,
          not (String.starts_with?(consumer, application <> ".") and consumer =~ @consumer),
          do:
            {:consumers,
             "#{consumer} is not <contract id>:inbox:<name>, with a contract id under " <>
               application}
    end)
  end

  defp validate_consumers(changeset, _application), do: changeset
end
