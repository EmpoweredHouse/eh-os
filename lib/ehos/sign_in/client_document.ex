defmodule Ehos.SignIn.ClientDocument do
  @moduledoc """
  The fetch of an AI assistant's Client ID Metadata Document from the URL the installation lists
  (D-214), and of the JWK Set at the `jwks_uri` such a document names (D-219), as a way out, so
  the tests of `Ehos.SignIn.AssistantClients` say what a client's host answers
  (`Ehos.SignIn.ClientDocumentMock`, D-160). The implementation is
  `Ehos.SignIn.ClientDocumentImpl`, chosen at compile time with
  `config :ehos, Ehos.SignIn.ClientDocument, impl: …`.
  """

  @typedoc "Why a document was not fetched: its status, a body too large or not JSON, or the network."
  @type failure :: {:status, pos_integer()} | :too_large | :not_json | :unreachable

  @doc """
  Fetches the document, or the JWK Set, at `url` once: the decoded JSON object, and how long it
  may be kept, in milliseconds. `opts` take `connect_options: [proxy: …]`, the egress proxy
  (D-125), as `Ehos.EgressProxy.request_options/1` gives them.
  """
  @callback fetch(url :: String.t(), opts :: keyword()) ::
              {:ok, map(), pos_integer()} | {:error, failure()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.SignIn.ClientDocumentImpl do
  @moduledoc """
  Fetches a client's document or its keys through `Ehos.EgressProxy.request/3`: HTTPS with TLS
  verified, no redirect, no retry, five seconds to connect, ten seconds in all, and a body of at
  most 5 KiB, as the Client ID Metadata Document draft suggests; a JWK Set of a few RSA keys
  fits. It may be kept for as long as its `Cache-Control: max-age` says, between a minute and a
  day; an hour without one.

  `fetch/2` takes, beside the proxy, Req.Test's `plug:` and a shorter `deadline_ms:` for its own
  test, and nothing that lifts a bound.
  """

  @behaviour Ehos.SignIn.ClientDocument

  alias Ehos.EgressProxy

  @max_body_bytes 5_120
  @default_ms :timer.hours(1)
  @min_ms :timer.minutes(1)
  @max_ms :timer.hours(24)

  @impl true
  def fetch(url, opts) do
    request = [url: url, headers: [accept: "application/json"]]

    case EgressProxy.request(request, @max_body_bytes, opts) do
      {:ok, %Req.Response{status: 200, body: body} = response} -> document(body, response)
      {:ok, %Req.Response{status: status}} -> {:error, {:status, status}}
      {:error, :too_large} -> {:error, :too_large}
      {:error, _timeout_or_transport} -> {:error, :unreachable}
    end
  end

  defp document(body, response) do
    case Jason.decode(body) do
      {:ok, %{} = document} -> {:ok, document, max_age(response)}
      _not_an_object -> {:error, :not_json}
    end
  end

  # `Cache-Control: max-age`, clamped between a minute and a day (D-214); an hour without one.
  defp max_age(response) do
    response
    |> Req.Response.get_header("cache-control")
    |> Enum.find_value(&max_age_seconds/1)
    |> clamped()
  end

  defp max_age_seconds(value) do
    case Regex.run(~r/max-age=(\d{1,9})/, value) do
      [_, seconds] -> String.to_integer(seconds)
      nil -> nil
    end
  end

  defp clamped(nil), do: @default_ms
  defp clamped(seconds), do: seconds |> :timer.seconds() |> max(@min_ms) |> min(@max_ms)
end
