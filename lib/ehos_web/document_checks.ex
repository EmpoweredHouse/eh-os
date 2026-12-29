defmodule EhosWeb.DocumentChecks do
  @moduledoc """
  How often a person has EHOS validate a document, an `ehos.yaml` or an application manifest: at
  most 60 times a minute (#1388). A document costs its validation, up to a second of a CPU, and
  every person who may sign in to the console may send one. The API's two routes, which count
  through `EhosWeb.Plugs.RateLimit`, and the console's checking page share the count.
  """

  @name :document_checks
  @limit 60
  @window_ms 60_000

  @doc "What the router gives `EhosWeb.Plugs.RateLimit` for the API's routes."
  @spec plug_opts() :: keyword()
  def plug_opts, do: [name: @name, limit: @limit, window_ms: @window_ms]

  @doc "Counts a check that the person with the id `person_id` makes in the console."
  @spec hit(String.t()) :: :ok | {:error, retry_after_ms :: non_neg_integer()}
  def hit(person_id) do
    case Ehos.RateLimit.current().hit("#{@name}:#{person_id}", @window_ms, @limit, 1) do
      {:allow, _count} -> :ok
      {:deny, retry_after_ms} -> {:error, retry_after_ms}
    end
  end
end
