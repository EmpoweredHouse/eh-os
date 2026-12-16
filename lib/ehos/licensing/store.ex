defmodule Ehos.Licensing.Store do
  @moduledoc """
  What the installation keeps of its licenses in its database (D-212): its key pair, the licenses
  it holds, what its answers revoked, and the version every write raises in the same transaction,
  which a node reads to learn cheaply whether anything changed.
  """

  import Ecto.Query, only: [from: 2]

  alias Ehos.Licensing.{InstallationKey, License, Revocation, StoredLicense}
  alias Ehos.Repo

  @typedoc "The installation's identity: its identifier and its private key."
  @type identity :: %{kid: String.t(), jwk: JOSE.JWK.t()}

  @doc """
  The installation's key pair, made the first time it is asked for. Nodes that ask together make
  one: the first insert wins, and every node reads it.
  """
  @spec identity() :: identity()
  def identity do
    key = Repo.get(InstallationKey, true) || inserted_key()
    %{kid: key.kid, jwk: JOSE.JWK.from_map(key.private_jwk)}
  end

  defp inserted_key do
    jwk = JOSE.JWK.generate_key({:okp, :Ed25519})
    {_modules, private} = JOSE.JWK.to_map(jwk)

    # One row: of two nodes starting together, one inserts and both read it.
    {_count, _rows} =
      Repo.insert_all(
        InstallationKey,
        [%{id: true, kid: JOSE.JWK.thumbprint(jwk), private_jwk: private}],
        on_conflict: :nothing,
        conflict_target: [:id]
      )

    Repo.get!(InstallationKey, true)
  end

  @doc "The version, which every write of licenses or revocations raises."
  @spec version() :: non_neg_integer()
  def version, do: Repo.one!(from v in "licensing_version", select: v.version)

  @doc "The licenses the installation holds, as they were stored."
  @spec licenses() :: [StoredLicense.t()]
  def licenses, do: Repo.all(from l in StoredLicense, order_by: l.jti)

  @doc "The `kid`s and `jti`s the installation's answers revoked."
  @spec revocations() :: %{kids: MapSet.t(String.t()), jtis: MapSet.t(String.t())}
  def revocations do
    rows = Repo.all(from r in Revocation, select: {r.kind, r.value})

    %{
      kids: for({"kid", kid} <- rows, into: MapSet.new(), do: kid),
      jtis: for({"jti", jti} <- rows, into: MapSet.new(), do: jti)
    }
  end

  @doc """
  Keeps `license`, installed by the principal `installed_by`, and drops every stored license that
  `held`, the licenses now held with it, no longer names; then raises the version. Run in the
  transaction of the decision. A license stored already under the same `jti` takes the new token.
  """
  @spec put(License.t(), [License.t()], Ecto.UUID.t()) :: :ok
  def put(%License{} = license, held, installed_by) do
    {_count, _rows} =
      Repo.insert_all(
        StoredLicense,
        [
          %{
            jti: license.jti,
            token: license.token,
            edition: Atom.to_string(license.edition),
            iat: license.iat,
            nbf: license.nbf,
            exp: license.exp,
            installed_by_id: installed_by
          }
        ],
        # The same license signed again, by the standby key after a key is revoked, keeps its
        # jti and its claims and replaces the token signed before.
        on_conflict: {:replace, [:token]},
        conflict_target: [:jti]
      )

    kept = Enum.map(held, & &1.jti)
    {_count, _rows} = Repo.delete_all(from l in StoredLicense, where: l.jti not in ^kept)
    raised()
  end

  @doc """
  Records that the key `kid`, or the license `jti`, is revoked, deletes a revoked license, and
  raises the version. `exp` is a revoked EE license's end, `nil` otherwise.
  """
  @spec revoke(:kid | :jti, String.t(), integer() | nil) :: :ok
  def revoke(kind, value, exp \\ nil) when kind in [:kid, :jti] and is_binary(value) do
    {:ok, :ok} =
      Repo.transact(fn ->
        {_count, _rows} =
          Repo.insert_all(
            Revocation,
            [%{kind: Atom.to_string(kind), value: value, exp: exp}],
            on_conflict: :nothing,
            conflict_target: [:kind, :value]
          )

        {_count, _rows} = deleted(kind, value)
        {:ok, raised()}
      end)

    :ok
  end

  defp deleted(:jti, jti), do: Repo.delete_all(from l in StoredLicense, where: l.jti == ^jti)
  defp deleted(:kid, _kid), do: {0, nil}

  defp raised do
    {1, _rows} = Repo.update_all("licensing_version", inc: [version: 1])
    :ok
  end
end
