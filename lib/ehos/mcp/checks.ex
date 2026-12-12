defmodule Ehos.Mcp.Checks do
  @moduledoc """
  How many checks of a call's arguments one person runs at the same time in a replica of the `mcp`
  role: at most 2. A check of an application's schema can last up to 2 seconds
  (`Ehos.Mcp.Catalogue`), and its call holds one of the replica's 8 connections meanwhile, so one
  person's slow checks hold at most 2 of them, whatever the rate limit (`Ehos.Mcp.Rate`) lets
  through.

  The checks are counted in a `Registry` of duplicate keys, one entry for each check under the
  person's subject, so a process that ends, as it is killed or crashes, is no longer counted.
  """

  @per_person 2

  @doc "The registry the checks are counted in, under `name`."
  @spec child_spec(atom()) :: Supervisor.child_spec()
  def child_spec(name),
    do: Supervisor.child_spec({Registry, keys: :duplicate, name: name}, id: name)

  @doc """
  Runs `check`, counted in `registry` for `person`, and answers what it answers; or the message the
  model reads, without running it, when `person` already has #{@per_person} checks running.
  """
  @spec run(atom(), String.t(), (-> result)) :: result | {:error, String.t()} when result: term()
  def run(registry, person, check) do
    {:ok, _owner} = Registry.register(registry, person, nil)

    try do
      within(length(Registry.lookup(registry, person)), check)
    after
      Registry.unregister(registry, person)
    end
  end

  @doc "What the model reads of a check refused for the person's checks running."
  @spec refusal() :: String.t()
  def refusal do
    "#{@per_person} of your calls are being checked against their capabilities' schemas already. " <>
      "Try again once one of them has an answer."
  end

  # Counted after its own entry: two checks that arrive at once at the bound may both be refused,
  # never both run past it.
  defp within(running, check) when running <= @per_person, do: check.()

  defp within(_running, _check), do: {:error, refusal()}
end
