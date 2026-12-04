defmodule Ehos.Mcp.Applications do
  @moduledoc """
  The `mcp` role's calls to an application, at its own address and route, with the person's
  credential to it, as `ehosctl` calls them (D-214): the application's engine decides each call.

  A behaviour, so the role's tests need no application (`Ehos.Mcp.ApplicationsMock`); the
  implementation is `Ehos.Mcp.ApplicationsImpl`, chosen at compile time with
  `config :ehos, Ehos.Mcp.Applications, impl: …` (D-160). A call is `{:error, :unavailable}` when
  it waits more than 15 seconds for the next part of an answer, or is still reading the answer
  after 30 seconds.
  """

  alias Ehos.Mcp.Settings

  @typedoc "A query's arguments, as the application reads them from the query string."
  @type pairs :: [{String.t(), String.t()}]

  @doc """
  Runs the query `capability` of the application at `address` with `pairs`, and answers the
  application's status and body.
  """
  @callback query(
              Settings.t(),
              address :: String.t(),
              capability :: String.t(),
              pairs(),
              credential :: String.t()
            ) :: {:ok, pos_integer(), term()} | {:error, :unavailable}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Mcp.ApplicationsImpl do
  @moduledoc "`Ehos.Mcp.Applications` over HTTPS with `Req`."

  @behaviour Ehos.Mcp.Applications

  @timeout 15_000
  # An answer sent a little at a time is still read for no longer than this.
  @deadline 30_000
  # What the role reads of one answer; the model reads less (`Ehos.Mcp.Tools`).
  @max_body 1_048_576

  @impl true
  def query(settings, address, capability, pairs, credential) do
    url = address <> "/api/queries/" <> URI.encode(capability, &URI.char_unreserved?/1)

    case Req.get(url,
           params: pairs,
           auth: {:bearer, credential},
           receive_timeout: @timeout,
           connect_options: [timeout: @timeout, transport_opts: transport(settings)],
           redirect: false,
           retry: false,
           decode_body: false,
           into: bounded(System.monotonic_time(:millisecond) + @deadline)
         ) do
      {:ok, %Req.Response{status: status, body: body}} -> decoded(status, body)
      {:error, _reason} -> {:error, :unavailable}
    end
  end

  defp transport(%{applications_ca: nil}), do: []
  defp transport(%{applications_ca: file}), do: [cacertfile: file]

  # Stops reading past the bound or the deadline, so an application cannot fill the role's memory
  # or hold a call.
  defp bounded(deadline) do
    fn {:data, data}, {request, response} ->
      body = response.body <> data

      cond do
        byte_size(body) > @max_body ->
          {:halt, {request, %{response | body: :unread}}}

        System.monotonic_time(:millisecond) > deadline ->
          {:halt, {request, %{response | body: :unread}}}

        true ->
          {:cont, {request, %{response | body: body}}}
      end
    end
  end

  defp decoded(_status, :unread), do: {:error, :unavailable}

  defp decoded(status, body) do
    case Jason.decode(body) do
      {:ok, answer} -> {:ok, status, answer}
      {:error, _not_json} -> {:error, :unavailable}
    end
  end
end
