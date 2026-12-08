defmodule Ehos.Mcp.Settings do
  @moduledoc """
  What the chart gives the `mcp` role (D-214, D-215), read from `EHOS_MCP`, a JSON object:

    * `governance` — the governance plane's internal listener, `https://<host>:<port>`;
    * `governanceCa` — the file of the CA that certified that listener;
    * `tokenFile` — the projected service-account token the role presents there;
    * `issuer` — EHOS's issuer, `https://<host>`, whose sign-in the role names to an assistant;
      the role's own addresses are on `mcp.<host>`;
    * `requestStateKeyFile` — the file of the key, at least 64 bytes, every replica shares to
      encrypt what a call carries over to the next one under the protocol of 2026-07-28;
    * optionally `applicationsCa`, the file of the CA that certified the applications' addresses,
      where they are not certified by a public one; `origins` ([]), the browser origins that may
      call the role, which the chart sets to the MCP Inspector's `http://127.0.0.1:6274` while
      it turns `mcp-inspector` on; `port` (8080), `healthPort` (4001), `maxCredentials` (5000)
      and `maxViews` (1000), the entries of the two caches.
  """

  # Each key `EHOS_MCP` may leave out, and the field it sets.
  @optional [
    {"applicationsCa", :applications_ca},
    {"origins", :origins},
    {"port", :port},
    {"healthPort", :health_port},
    {"maxCredentials", :max_credentials},
    {"maxViews", :max_views}
  ]

  @enforce_keys [:governance, :governance_ca, :token_file, :issuer, :request_state_key_file]
  defstruct [
    :governance,
    :governance_ca,
    :token_file,
    :issuer,
    :request_state_key_file,
    :applications_ca,
    origins: [],
    port: 8080,
    health_port: 4001,
    max_credentials: 5_000,
    max_views: 1_000
  ]

  @type t :: %__MODULE__{
          governance: String.t(),
          governance_ca: Path.t(),
          token_file: Path.t(),
          issuer: String.t(),
          request_state_key_file: Path.t(),
          applications_ca: Path.t() | nil,
          origins: [String.t()],
          port: :inet.port_number(),
          health_port: :inet.port_number(),
          max_credentials: pos_integer(),
          max_views: pos_integer()
        }

  @doc """
  The settings `env` gives, or why they cannot be read; nothing here reads a file, which the role
  does when it uses one.
  """
  @spec from_env(%{String.t() => String.t()}) :: {:ok, t()} | {:error, String.t()}
  def from_env(env) do
    with {:ok, given} <- decoded(env["EHOS_MCP"]), do: settings(given)
  end

  @doc "The host of the role's addresses: `mcp.` and the issuer's host."
  @spec host(t()) :: String.t()
  def host(%__MODULE__{issuer: issuer}), do: "mcp." <> URI.parse(issuer).host

  defp decoded(nil), do: {:error, "EHOS_MCP is not set"}

  defp decoded(value) do
    case Jason.decode(value) do
      {:ok, %{} = given} -> {:ok, given}
      _other -> {:error, "EHOS_MCP is not a JSON object"}
    end
  end

  defp settings(
         %{
           "governance" => "https://" <> _ = governance,
           "governanceCa" => governance_ca,
           "tokenFile" => token_file,
           "issuer" => issuer,
           "requestStateKeyFile" => request_state_key_file
         } = given
       )
       when is_binary(governance_ca) and is_binary(token_file) and is_binary(issuer) and
              is_binary(request_state_key_file) do
    # The struct's own fields are the defaults of what `given` leaves out.
    given_optional =
      for {key, field} <- @optional, Map.has_key?(given, key), do: {field, given[key]}

    settings =
      struct!(
        __MODULE__,
        [
          governance: governance,
          governance_ca: governance_ca,
          token_file: token_file,
          issuer: issuer,
          request_state_key_file: request_state_key_file
        ] ++ given_optional
      )

    if valid?(settings),
      do: {:ok, settings},
      else:
        {:error,
         "EHOS_MCP: issuer is https://<host> alone, applicationsCa a file, origins a list of origins, " <>
           "port and healthPort ports, maxCredentials 1 to 50000 and maxViews 1 to 10000"}
  end

  defp settings(_given) do
    {:error,
     "EHOS_MCP needs governance (an https:// URL), governanceCa, tokenFile, issuer and requestStateKeyFile"}
  end

  defp valid?(settings) do
    issuer?(settings.issuer) and
      (is_nil(settings.applications_ca) or is_binary(settings.applications_ca)) and
      origins?(settings.origins) and port?(settings.port) and port?(settings.health_port) and
      in?(settings.max_credentials, 1..50_000) and in?(settings.max_views, 1..10_000)
  end

  defp issuer?(issuer) do
    match?(
      %URI{scheme: "https", host: host, path: nil, query: nil, fragment: nil, userinfo: nil}
      when is_binary(host) and host != "",
      URI.parse(issuer)
    )
  end

  defp origins?(origins) when is_list(origins),
    do: Enum.all?(origins, &(is_binary(&1) and String.starts_with?(&1, ["http://", "https://"])))

  defp origins?(_origins), do: false

  defp port?(value), do: in?(value, 1..65_535)
  defp in?(value, range), do: is_integer(value) and value in range
end
