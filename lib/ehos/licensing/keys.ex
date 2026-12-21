defmodule Ehos.Licensing.Keys do
  @moduledoc """
  The public keys that may sign a license, and what the release revokes, as the release carries
  them in `priv/licensing/keys.json` (D-212). A pull request changes the file: a revoked `kid`
  stays in it for good, and a revoked EE license's `jti` stays until a day after its `exp`.

  The file is a JSON object: `keys`, a list of Ed25519 public keys as JWKs, each with its `kid`,
  the key's RFC 7638 thumbprint; its `role`, one of D-254's five, which fixes the edition whose
  licenses it may sign as `Ehos.Licensing.License` says; and `online`, `true` for a key the
  license server may hold, which `Ehos.Licensing.License` holds to the rules of a key marked
  online; `revoked_kids`, a list of `kid`s; `revoked_jtis`, a list of `{"jti", "exp"}`. Besides
  the revoked keys, the file holds exactly one recovery key of each edition, the only key that may
  sign a statement that a key of its edition is revoked. Another role may have two keys, the old
  and the new of a planned rotation, until a later release lists the old `kid` as revoked. It is
  read once, as the governance plane starts, and kept in `:persistent_term`; a file that does not
  read stops the node, since the release is broken.
  """

  @enforce_keys [:keys, :revoked_kids, :revoked_jtis]
  defstruct @enforce_keys

  @typedoc """
  The trusted public keys, by `kid`, each with its role, edition and mark; the revoked `kid`s; and the
  revoked `jti`s, each with the `exp` of its license.
  """
  @type t :: %__MODULE__{
          keys: %{optional(String.t()) => key()},
          revoked_kids: MapSet.t(String.t()),
          revoked_jtis: %{optional(String.t()) => integer()}
        }

  @typedoc """
  A trusted public key: its role (D-254), the edition whose licenses the role signs, and whether
  it is marked online.
  """
  @type key :: %{jwk: JOSE.JWK.t(), role: role(), edition: :ce | :ee, online: boolean()}

  @typedoc "A key's role (D-254)."
  @type role ::
          :community | :enterprise | :closed_network | :community_recovery | :enterprise_recovery

  @doc "The file the release carries."
  @spec path() :: Path.t()
  def path, do: Application.app_dir(:ehos, "priv/licensing/keys.json")

  @doc """
  Loads the file `opts` names as `path:`, by default the release's, and keeps it for `get/0`.
  Started as a child of the governance plane's supervisor, it returns `:ignore` once it is kept.
  """
  @spec start_link(keyword()) :: :ignore
  # sobelow_skip ["Traversal.FileModule"]
  # The path is the release's own file, or one the supervisor's code names: no input reaches it.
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
  material, has no known role or no `online` mark, or whose `kid` is not its thumbprint; lists
  that are not of their shape; and a file without exactly one recovery key of each edition that is
  not revoked.
  """
  @spec parse(binary()) :: {:ok, t()} | {:error, String.t()}
  def parse(content) do
    with {:ok, %{"keys" => keys, "revoked_kids" => kids, "revoked_jtis" => jtis}}
         when is_list(keys) and is_list(kids) and is_list(jtis) <- Jason.decode(content),
         {:ok, keys} <- public_keys(keys),
         {:ok, kids} <- strings(kids),
         {:ok, jtis} <- revoked_jtis(jtis),
         :ok <- one_recovery_key_each(keys, kids) do
      {:ok, %__MODULE__{keys: keys, revoked_kids: MapSet.new(kids), revoked_jtis: jtis}}
    else
      {:error, reason} when is_binary(reason) -> {:error, reason}
      _other -> {:error, "not an object of keys, revoked_kids and revoked_jtis"}
    end
  end

  @doc """
  A key set of `keys`, each a JOSE key under its role, marked online as D-254's table marks the
  role, with nothing revoked.
  """
  @spec new([{role(), JOSE.JWK.t()}]) :: t()
  def new(keys) do
    %__MODULE__{
      keys:
        Map.new(keys, fn {role, jwk} ->
          {JOSE.JWK.thumbprint(jwk),
           trusted(JOSE.JWK.to_public(jwk), role, role != :closed_network)}
        end),
      revoked_kids: MapSet.new(),
      revoked_jtis: %{}
    }
  end

  @doc "Whether `role` is a recovery key's, the only role that signs a key's revocation."
  @spec recovery?(role()) :: boolean()
  def recovery?(role), do: role in [:community_recovery, :enterprise_recovery]

  # A fixed map, not String.to_existing_atom/1: the application reads the file as it starts,
  # before the modules that name these atoms are loaded, outside a release.
  @roles %{
    "community" => :community,
    "enterprise" => :enterprise,
    "closed_network" => :closed_network,
    "community_recovery" => :community_recovery,
    "enterprise_recovery" => :enterprise_recovery
  }
  @editions %{
    community: :ce,
    community_recovery: :ce,
    enterprise: :ee,
    closed_network: :ee,
    enterprise_recovery: :ee
  }

  defp trusted(jwk, role, online),
    do: %{jwk: jwk, role: role, edition: Map.fetch!(@editions, role), online: online}

  defp public_keys(keys) do
    Enum.reduce_while(keys, {:ok, %{}}, fn key, {:ok, acc} ->
      case public_key(key) do
        {:ok, kid, key} when not is_map_key(acc, kid) -> {:cont, {:ok, Map.put(acc, kid, key)}}
        {:ok, kid, _key} -> {:halt, {:error, "the key #{kid} is listed twice"}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp public_key(
         %{
           "kty" => "OKP",
           "crv" => "Ed25519",
           "x" => x,
           "kid" => kid,
           "role" => role,
           "online" => online
         } = key
       )
       when is_binary(x) and is_binary(kid) and is_map_key(@roles, role) and is_boolean(online) and
              not is_map_key(key, "d") do
    jwk = JOSE.JWK.from_map(%{"kty" => "OKP", "crv" => "Ed25519", "x" => x})
    trusted = trusted(jwk, Map.fetch!(@roles, role), online)

    if JOSE.JWK.thumbprint(jwk) == kid,
      do: {:ok, kid, trusted},
      else: {:error, "the kid #{kid} is not its key's thumbprint"}
  rescue
    _ -> {:error, "a key is not an Ed25519 public key"}
  end

  defp public_key(_key),
    do:
      {:error,
       "a key is not an Ed25519 public key with its kid, its role (community, enterprise, " <>
         "closed_network, community_recovery or enterprise_recovery) and its online mark"}

  # D-254: a statement that revokes a key is signed by the recovery key of its edition, so each
  # edition has exactly one in force.
  defp one_recovery_key_each(keys, revoked) do
    counts =
      for {kid, %{role: role}} <- keys, kid not in revoked, recovery?(role), reduce: %{} do
        acc -> Map.update(acc, role, 1, &(&1 + 1))
      end

    if counts == %{community_recovery: 1, enterprise_recovery: 1},
      do: :ok,
      else: {:error, "the file does not hold exactly one recovery key of each edition"}
  end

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
