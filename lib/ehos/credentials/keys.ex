defmodule Ehos.Credentials.Keys do
  @moduledoc """
  The keys EHOS signs credentials with (D-33).

  In the cluster they are files in a directory the chart mounts read-only into the governance
  plane: `current.pem`, which signs, and during a rotation `previous.pem`, which no longer signs
  but whose credentials still verify until they expire. Both are Ed25519 private keys in PEM, as
  Helm's `genPrivateKey "ed25519"` writes them. A key's id is its RFC 7638 thumbprint, so nobody
  configures one.

  The set is read once, when the governance plane starts, and kept in `:persistent_term`: a
  rotation is a rollout (the chart's README), so a running node never sees its keys change. In
  development and in tests no directory is named, and a key is generated at start that lives in
  memory only.
  """

  @enforce_keys [:current, :all]
  defstruct [:current, :all]

  @typedoc """
  A key: its id, the JOSE key, whose private half signs, and the Joken signer made from it once,
  which signs with the `kid` in the header and verifies with Ed25519 only.
  """
  @type key :: %{kid: String.t(), jwk: JOSE.JWK.t(), signer: Joken.Signer.t()}

  @typedoc "The key that signs, and every key that verifies, the current one first."
  @type t :: %__MODULE__{current: key(), all: [key(), ...]}

  @doc """
  Loads the keys `opts` name as `keys:`, by default those configured for `Ehos.Credentials`
  (`:generate` or `{:directory, path}`), and keeps them for `get/0`.

  Started as a child of the governance plane's supervisor, it returns `:ignore` once the keys are
  kept, and fails the start when they cannot be read: EHOS does not serve without a signing key.
  """
  @spec start_link(keyword()) :: :ignore
  def start_link(opts) do
    keys =
      case Keyword.get_lazy(opts, :keys, &configured/0) do
        {:directory, nil} ->
          raise ArgumentError,
                "SIGNING_KEYS_DIR is not set: the directory holding current.pem, the key EHOS " <>
                  "signs credentials with (D-33)"

        {:directory, directory} ->
          loaded!(directory)

        _generate ->
          generate()
      end

    :ok = put(keys)
    :ignore
  end

  defp loaded!(directory) do
    case load(directory) do
      {:ok, keys} -> keys
      {:error, reason} -> raise ArgumentError, "cannot load the signing keys: #{reason}"
    end
  end

  defp configured, do: :ehos |> Application.fetch_env!(Ehos.Credentials) |> Keyword.fetch!(:keys)

  @doc false
  @spec child_spec(keyword()) :: Supervisor.child_spec()
  def child_spec(opts), do: %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}}

  @doc """
  Reads `current.pem` and, when present, `previous.pem` from `directory`.

  `current.pem` is required. A file that is not an Ed25519 private key is refused, and so are two
  files holding the same key.
  """
  @spec load(Path.t()) :: {:ok, t()} | {:error, String.t()}
  def load(directory) do
    current = Path.join(directory, "current.pem")
    previous = Path.join(directory, "previous.pem")

    with {:ok, current} <- read(current, required: true),
         {:ok, previous} <- read(previous, required: false) do
      key_set(current, previous)
    end
  end

  defp key_set(current, nil), do: {:ok, %__MODULE__{current: current, all: [current]}}

  defp key_set(%{kid: kid}, %{kid: kid}), do: {:error, "previous.pem is current.pem"}

  defp key_set(current, previous),
    do: {:ok, %__MODULE__{current: current, all: [current, previous]}}

  # The path is the chart's mount (SIGNING_KEYS_DIR), never a request's input.
  # sobelow_skip ["Traversal.FileModule"]
  defp read(path, required: required) do
    cond do
      File.regular?(path) -> path |> File.read!() |> from_pem(Path.basename(path))
      required -> {:error, "#{path} is missing"}
      true -> {:ok, nil}
    end
  end

  @doc "A key set with one new key, for development and tests."
  @spec generate() :: t()
  def generate do
    current = key(JOSE.JWK.generate_key({:okp, :Ed25519}))
    %__MODULE__{current: current, all: [current]}
  end

  @doc """
  A key set made from Ed25519 private keys in PEM, the first of which signs. For tests of a
  rotation.
  """
  @spec from_pems([String.t(), ...]) :: t()
  def from_pems([_ | _] = pems) do
    [current | _] =
      all =
      Enum.map(pems, fn pem ->
        {:ok, key} = from_pem(pem, "PEM")
        key
      end)

    %__MODULE__{current: current, all: all}
  end

  @doc "The key as PEM, for a test that writes a key file."
  @spec to_pem(key()) :: String.t()
  def to_pem(%{jwk: jwk}) do
    {_modules, pem} = JOSE.JWK.to_pem(jwk)
    pem
  end

  @doc "Keeps `keys` as the node's key set."
  @spec put(t()) :: :ok
  def put(%__MODULE__{} = keys), do: :persistent_term.put(__MODULE__, keys)

  @doc "The node's key set. Raises when the governance plane has not loaded one."
  @spec get() :: t()
  def get, do: :persistent_term.get(__MODULE__)

  @doc """
  The public half of every key, as a JSON Web Key Set (RFC 7517), with each key's id, algorithm
  and use.
  """
  @spec jwks(t()) :: %{String.t() => [map()]}
  def jwks(%__MODULE__{all: all}) do
    %{
      "keys" =>
        for %{kid: kid, jwk: jwk} <- all do
          {_modules, public} = JOSE.JWK.to_public_map(jwk)
          Map.merge(public, %{"kid" => kid, "alg" => "Ed25519", "use" => "sig"})
        end
    }
  end

  # JOSE holds an Ed25519 private key as 64 bytes, the seed and the public key; a public key alone
  # is 32 bytes and cannot sign. A PEM JOSE cannot read raises, and anything else is not a key.
  defp from_pem(pem, file) do
    case JOSE.JWK.from_pem(pem) do
      %JOSE.JWK{kty: {:jose_jwk_kty_okp_ed25519, <<_::binary-size(64)>>}} = jwk ->
        {:ok, key(jwk)}

      _other ->
        {:error, "#{file} is not an Ed25519 private key"}
    end
  rescue
    _ -> {:error, "#{file} is not an Ed25519 private key"}
  end

  defp key(jwk) do
    kid = JOSE.JWK.thumbprint(jwk)
    {_modules, map} = JOSE.JWK.to_map(jwk)
    %{kid: kid, jwk: jwk, signer: Joken.Signer.create("Ed25519", map, %{"kid" => kid})}
  end
end
