defmodule Ehos.Repo.ChannelBinding do
  @moduledoc """
  Whether a database login of EHOS must be bound to its TLS channel, read from the variable that
  sets it (D-240): the governance plane's `DATABASE_CHANNEL_BINDING`, a Job's `PGCHANNELBINDING`.

  A login bound to the channel (SCRAM-SHA-256-PLUS) cannot be passed on by a server that holds a
  trusted certificate but is not the database, and such a server cannot ask for the password in
  clear. The installer lowers the rule only for a database outside the installation, or for
  EHOS's own database that it names: `prefer` binds when the server offers it, `disable` never
  binds. No value requires binding.
  """

  @values %{"require" => :require, "prefer" => :prefer, "disable" => :disable}

  @typedoc "Postgrex's `:channel_binding` option."
  @type t() :: :require | :prefer | :disable

  @doc """
  Postgrex's `:channel_binding` for the variable `name` of `env` (`System.get_env/0`'s map, or a
  Job's variables). An unset or empty variable gives `:require`. Raises `ArgumentError` for any
  other value than `require`, `prefer` or `disable`, naming the variable and not its value.

      iex> Ehos.Repo.ChannelBinding.from_env!(%{"PGCHANNELBINDING" => "prefer"}, "PGCHANNELBINDING")
      :prefer

      iex> Ehos.Repo.ChannelBinding.from_env!(%{}, "DATABASE_CHANNEL_BINDING")
      :require
  """
  @spec from_env!(%{optional(String.t()) => String.t()}, String.t()) :: t()
  def from_env!(env, name), do: value!(env[name], name)

  defp value!(value, _name) when value in [nil, ""], do: :require

  defp value!(value, _name) when is_map_key(@values, value), do: Map.fetch!(@values, value)

  defp value!(_value, name) do
    raise ArgumentError,
          "#{name} is not require, prefer or disable. " <>
            "Set it to one of these values, or unset it to require channel binding."
  end
end
