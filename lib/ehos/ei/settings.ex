defmodule Ehos.Ei.Settings do
  @moduledoc """
  What the chart gives the `ei` role, read from `EHOS_EI`, a JSON object:

    * `governance` — the governance plane's internal listener, `https://<host>:<port>` (D-149);
    * `governanceCa` — the file of the CA that certified that listener;
    * `tokenFile` — the projected service-account token the role presents there;
    * `issuer` — EHOS's issuer, `https://<host>`; the role's own address is `https://ei.<host>/`;
    * `pseudonymKeyFile` — the file of the key, at least 32 bytes, from which each recipient's
      pseudonyms are derived (`Ehos.Ei.Pseudonyms`);
    * `cursorKeyFile` — the file of the key, at least 32 bytes, that seals the cursors the role
      gives;
    * optionally `applicationsCa`, the file of the CA that certified the applications' addresses,
      where a public one does not, and `port` (8080) and `healthPort` (4001), as the `mcp` role's
      (D-214).
  """

  # Each key `EHOS_EI` may leave out, and the field it sets.
  @optional [
    {"applicationsCa", :applications_ca},
    {"port", :port},
    {"healthPort", :health_port}
  ]

  @enforce_keys [
    :governance,
    :governance_ca,
    :token_file,
    :issuer,
    :pseudonym_key_file,
    :cursor_key_file
  ]
  defstruct [
    :governance,
    :governance_ca,
    :token_file,
    :issuer,
    :pseudonym_key_file,
    :cursor_key_file,
    :applications_ca,
    port: 8080,
    health_port: 4001
  ]

  @type t :: %__MODULE__{
          governance: String.t(),
          governance_ca: Path.t(),
          token_file: Path.t(),
          issuer: String.t(),
          pseudonym_key_file: Path.t(),
          cursor_key_file: Path.t(),
          applications_ca: Path.t() | nil,
          port: :inet.port_number(),
          health_port: :inet.port_number()
        }

  @doc """
  The settings `env` gives, or why they cannot be read; nothing here reads a file, which the role
  does as it starts (`Ehos.Ei.preflight/1`).
  """
  @spec from_env(%{String.t() => String.t()}) :: {:ok, t()} | {:error, String.t()}
  def from_env(env) do
    with {:ok, given} <- decoded(env["EHOS_EI"]), do: settings(given)
  end

  @doc "The role's own address: `https://ei.` and the issuer's host, with its trailing slash."
  @spec address(t()) :: String.t()
  def address(%__MODULE__{issuer: issuer}), do: "https://ei." <> URI.parse(issuer).host <> "/"

  defp decoded(nil), do: {:error, "EHOS_EI is not set"}

  defp decoded(value) do
    case Jason.decode(value) do
      {:ok, %{} = given} -> {:ok, given}
      _other -> {:error, "EHOS_EI is not a JSON object"}
    end
  end

  defp settings(
         %{
           "governance" => "https://" <> _ = governance,
           "governanceCa" => governance_ca,
           "tokenFile" => token_file,
           "issuer" => issuer,
           "pseudonymKeyFile" => pseudonym_key_file,
           "cursorKeyFile" => cursor_key_file
         } = given
       )
       when is_binary(governance_ca) and is_binary(token_file) and is_binary(issuer) and
              is_binary(pseudonym_key_file) and is_binary(cursor_key_file) do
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
          pseudonym_key_file: pseudonym_key_file,
          cursor_key_file: cursor_key_file
        ] ++ given_optional
      )

    if valid?(settings),
      do: {:ok, settings},
      else:
        {:error,
         "EHOS_EI: issuer is https://<host> alone, applicationsCa a file, and port and " <>
           "healthPort ports"}
  end

  defp settings(_given) do
    {:error,
     "EHOS_EI needs governance (an https:// URL), governanceCa, tokenFile, issuer, " <>
       "pseudonymKeyFile and cursorKeyFile"}
  end

  defp valid?(settings) do
    issuer?(settings.issuer) and
      (is_nil(settings.applications_ca) or is_binary(settings.applications_ca)) and
      port?(settings.port) and port?(settings.health_port)
  end

  defp issuer?(issuer) do
    match?(
      %URI{scheme: "https", host: host, path: nil, query: nil, fragment: nil, userinfo: nil}
      when is_binary(host) and host != "",
      URI.parse(issuer)
    )
  end

  defp port?(value), do: is_integer(value) and value in 1..65_535
end
