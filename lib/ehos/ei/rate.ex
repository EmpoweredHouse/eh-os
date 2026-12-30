defmodule Ehos.Ei.Rate do
  @moduledoc """
  The `ei` role's rate limit: how many requests one recipient makes in a minute. It is taken once
  the governance plane has named the recipient, never on a claim the role read itself, so a token
  the role cannot trust cannot spend another recipient's requests.

  Each replica counts in its own memory (`Ehos.RateLimit`), so with N replicas a recipient gets up
  to N times the limit, and a restart resets the counts, as D-145 says of the governance plane's;
  the governance plane bounds each recipient's reads too. The limit is a start option of the
  role: `requests:`, 600 a minute.
  """

  @window :timer.minutes(1)

  @typedoc "The limit a minute."
  @type limits :: [requests: pos_integer()]

  @doc "The limit the role takes when its start options name none."
  @spec defaults() :: limits()
  def defaults, do: [requests: 600]

  @doc """
  Counts one request of `recipient`, and answers `:ok` within `limits`, or the seconds to wait.
  """
  @spec hit(limits(), String.t()) :: :ok | {:retry_after, pos_integer()}
  def hit(limits, recipient) do
    limit = Keyword.fetch!(limits, :requests)

    case Ehos.RateLimit.current().hit("ei requests #{recipient}", @window, limit, 1) do
      {:allow, _count} -> :ok
      {:deny, retry_after} -> {:retry_after, max(div(retry_after + 999, 1000), 1)}
    end
  end
end
