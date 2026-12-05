defmodule Ehos.Mcp.Rate do
  @moduledoc """
  The `mcp` role's rate limit (D-214): how many tool calls one person makes through one client in
  a minute, and how many of them send a command or a recording to an application. It is taken
  once the token is checked and before a tool reads the person's view again or exchanges a
  credential, so a model in a loop is stopped at the role, not at EHOS or the applications.

  Each replica counts in its own memory (`Ehos.RateLimit`), so with N replicas a person gets up to
  N times the limit, and a restart resets the counts, as D-145 says of the governance plane's.
  The limits are start options of the role: `calls:` and `commands:`, 120 and 30 a minute.
  """

  @window :timer.minutes(1)

  @typedoc "The limits a minute: every tool call, and those that send a command or a recording."
  @type limits :: [calls: pos_integer(), commands: pos_integer()]

  @doc "The limits the role takes when its start options name none."
  @spec defaults() :: limits()
  def defaults, do: [calls: 120, commands: 30]

  @doc """
  Counts one tool call of the person and client the assistant token's `claims` name, and answers
  `:ok` within `limits`, or the message the model reads.
  """
  @spec call(limits(), map()) :: :ok | {:error, String.t()}
  def call(limits, claims), do: hit("calls", Keyword.fetch!(limits, :calls), claims, "calls")

  @doc """
  Counts one command or recording that the person and client of `claims` send to an application,
  and answers `:ok` within `limits`, or the message the model reads.
  """
  @spec command(limits(), map()) :: :ok | {:error, String.t()}
  def command(limits, claims),
    do: hit("commands", Keyword.fetch!(limits, :commands), claims, "commands and recordings")

  defp hit(counter, limit, %{"sub" => person, "client_id" => client}, what) do
    case Ehos.RateLimit.current().hit("mcp #{counter} #{person} #{client}", @window, limit, 1) do
      {:allow, _count} ->
        :ok

      {:deny, retry_after} ->
        {:error,
         "You sent more than #{limit} #{what} in 1 minute through this connector. " <>
           "Try again in #{max(div(retry_after + 999, 1000), 1)} seconds."}
    end
  end
end
