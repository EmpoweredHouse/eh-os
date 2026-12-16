defmodule Ehos.ChannelBinding do
  @moduledoc """
  Whether a database login of EHOS must be bound to its TLS channel (D-240), read from the
  variable or the value that sets it: the governance plane's and a workload's
  `DATABASE_CHANNEL_BINDING`, a Job's `PGCHANNELBINDING`, an entry's `channelBinding` in the
  operator's settings.

  A login bound to the channel (SCRAM-SHA-256-PLUS) cannot be passed on by a server that holds a
  trusted certificate but is not the database, and such a server cannot ask for the password in
  clear. The installer lowers the rule only for a database outside the installation, or for
  EHOS's own database that it names: `prefer` binds when the server offers it, `disable` never
  binds. No value requires binding.

  A boundary of its own, so that the governance plane's `Ehos.Repo` and the operator
  (`Ehos.Operator`), which may call nothing else of EHOS's, read the value the same way.
  """

  use Boundary, top_level?: true, deps: []

  @values %{"require" => :require, "prefer" => :prefer, "disable" => :disable}

  @typedoc "Postgrex's `:channel_binding` option."
  @type t() :: :require | :prefer | :disable

  @doc """
  Postgrex's `:channel_binding` for the variable `name` of `env` (`System.get_env/0`'s map, or a
  Job's variables). An unset or empty variable gives `:require`. Raises `ArgumentError` for any
  other value than `require`, `prefer` or `disable`, naming the variable and not its value.

      iex> Ehos.ChannelBinding.from_env!(%{"PGCHANNELBINDING" => "prefer"}, "PGCHANNELBINDING")
      :prefer

      iex> Ehos.ChannelBinding.from_env!(%{}, "DATABASE_CHANNEL_BINDING")
      :require
  """
  @spec from_env!(%{optional(String.t()) => String.t()}, String.t()) :: t()
  def from_env!(env, name) do
    case parse(env[name]) do
      {:ok, binding} ->
        binding

      :error ->
        raise ArgumentError,
              "#{name} is not require, prefer or disable. " <>
                "Set it to one of these values, or unset it to require channel binding."
    end
  end

  @doc """
  Postgrex's `:channel_binding` for `value`, as `from_env!/2` reads a variable: nil or `""` gives
  `:require`, and any value other than `require`, `prefer` or `disable` gives `:error`.

      iex> Ehos.ChannelBinding.parse("disable")
      {:ok, :disable}

      iex> Ehos.ChannelBinding.parse("REQUIRE")
      :error
  """
  @spec parse(term()) :: {:ok, t()} | :error
  def parse(value) when value in [nil, ""], do: {:ok, :require}
  def parse(value) when is_map_key(@values, value), do: {:ok, Map.fetch!(@values, value)}
  def parse(_value), do: :error

  @doc """
  The value as a variable carries it.

      iex> Ehos.ChannelBinding.to_variable(:require)
      "require"
  """
  @spec to_variable(t()) :: String.t()
  def to_variable(binding) when binding in [:require, :prefer, :disable],
    do: Atom.to_string(binding)
end
