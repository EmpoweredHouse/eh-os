defmodule Ehos.Licensing.Keys do
  @moduledoc """
  The public keys that may sign a license, and what the release revokes, as the release carries
  them in `priv/licensing/keys.json` (D-212). A pull request changes the file: a revoked `kid`
  stays in it for good, and a revoked EE license's `jti` stays until a day after its `exp`.

  The file is a JSON object: `keys`, a list of Ed25519 public keys as JWKs, each with its `kid`,
  the key's RFC 7638 thumbprint; `revoked_kids`, a list of `kid`s; `revoked_jtis`, a list of
  `{"jti", "exp"}`. It is read once, as the governance plane starts, and kept in
  `:persistent_term`; a file that does not read stops the node, since the release is broken.
  """

  @enforce_keys [:keys, :revoked_kids, :revoked_jtis]
  defstruct @enforce_keys

  @typedoc """
  The trusted public keys, by `kid`; the revoked `kid`s; and the revoked `jti`s, each with the
  `exp` of its license.
  """
  @type t :: %__MODULE__{
          keys: %{optional(String.t()) => JOSE.JWK.t()},
          revoked_kids: MapSet.t(String.t()),
          revoked_jtis: %{optional(String.t()) => integer()}
        }

  @doc "The file the release carries."
  @spec path() :: Path.t()
  def path, do: Application.app_dir(:ehos, "priv/licensing/keys.json")

  @doc """
  Loads the file `opts` names as `path:`, by default the release's, and keeps it for `get/0`.
  Started as a child of the governance plane's supervisor, it returns `:ignore` once it is kept.
  """
  @spec start_link(keyword()) :: :ignore
  def start_link(opts) do
    path = Keyword.get_lazy(opts, :path, &path/0)

    keys =
      case path |> File.read!() |> parse() do
        {:ok, keys} -> keys
        {:error, reason} -> raise ArgumentError, "cannot read #{path}: #{reason}"
      end

    :persistent_term.put(__MODULE__, keys)
    :ignore
  end

  @doc false
  @spec child_spec(keyword()) :: Supervisor.child_spec()
  def child_spec(opts), do: %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}}

  @doc "The keys this node loaded at start."
  @spec get() :: t()
  def get, do: :persistent_term.get(__MODULE__)

  @doc """
  Reads the file's content. Refuses a key that is not an Ed25519 public key, holds private
  material, or whose `kid` is not its thumbprint, and lists that are not of their shape.
  """
  @spec parse(binary()) :: {:ok, t()} | {:error, String.t()}
  def parse(content) do
    with {:ok, %{"keys" => keys, "revoked_kids" => kids, "revoked_jtis" => jtis}}
         when is_list(keys) and is_list(kids) and is_list(jtis) <- Jason.decode(content),
         {:ok, keys} <- public_keys(keys),
         {:ok, kids} <- strings(kids),
         {:ok, jtis} <- revoked_jtis(jtis) do
      {:ok, %__MODULE__{keys: keys, revoked_kids: MapSet.new(kids), revoked_jtis: jtis}}
    else
      {:error, reason} when is_binary(reason) -> {:error, reason}
      _other -> {:error, "not an object of keys, revoked_kids and revoked_jtis"}
    end
  end

  @doc "A key set with `public` keys alone, each a JOSE key, and nothing revoked."
  @spec new([JOSE.JWK.t()]) :: t()
  def new(public) do
    %__MODULE__{
      keys: Map.new(public, &{JOSE.JWK.thumbprint(&1), JOSE.JWK.to_public(&1)}),
      revoked_kids: MapSet.new(),
      revoked_jtis: %{}
    }
  end

  defp public_keys(keys) do
    Enum.reduce_while(keys, {:ok, %{}}, fn key, {:ok, acc} ->
      case public_key(key) do
        {:ok, kid, jwk} when not is_map_key(acc, kid) -> {:cont, {:ok, Map.put(acc, kid, jwk)}}
        {:ok, kid, _jwk} -> {:halt, {:error, "the key #{kid} is listed twice"}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp public_key(%{"kty" => "OKP", "crv" => "Ed25519", "x" => x, "kid" => kid} = key)
       when is_binary(x) and is_binary(kid) and not is_map_key(key, "d") do
    jwk = JOSE.JWK.from_map(%{"kty" => "OKP", "crv" => "Ed25519", "x" => x})

    if JOSE.JWK.thumbprint(jwk) == kid,
      do: {:ok, kid, jwk},
      else: {:error, "the kid #{kid} is not its key's thumbprint"}
  rescue
    _ -> {:error, "a key is not an Ed25519 public key"}
  end

  defp public_key(_key), do: {:error, "a key is not an Ed25519 public key with its kid"}

  defp strings(list) do
    if Enum.all?(list, &is_binary/1),
      do: {:ok, list},
      else: {:error, "revoked_kids holds something other than a kid"}
  end

  defp revoked_jtis(list) do
    Enum.reduce_while(list, {:ok, %{}}, fn
      %{"jti" => jti, "exp" => exp}, {:ok, acc} when is_binary(jti) and is_integer(exp) ->
        {:cont, {:ok, Map.put(acc, jti, exp)}}

      _other, _acc ->
        {:halt, {:error, "revoked_jtis holds something other than a jti with its exp"}}
    end)
  end
end
