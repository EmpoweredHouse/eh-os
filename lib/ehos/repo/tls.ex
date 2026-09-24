defmodule Ehos.Repo.TLS do
  @moduledoc """
  How the governance plane encrypts its connection to the database, in production (D-30).

  Encrypted and verified unless the installer says otherwise:

    * with a CA certificate (`DATABASE_CA_CERT_FILE`; the chart mounts CloudNativePG's, or the one
      the installer names), the server's certificate and host name are verified against it;
    * without one, against the operating system's trust store, which covers managed databases
      whose certificates chain to a public CA;
    * only `DATABASE_TLS=disable` connects without encryption.

  A server that offers no TLS is therefore refused, not reached in the clear: a missing setting
  must not send the database's password and the governance data unencrypted.

  Both variables are read in `config/runtime.exs`. Postgrex adds the rest: `verify: :verify_peer`
  and the host name check, for a CA file as for the trust store.
  """

  @doc """
  Returns the repository's `:ssl` option for the values of `DATABASE_TLS` and
  `DATABASE_CA_CERT_FILE`. An empty value counts as unset.

      iex> Ehos.Repo.TLS.from_env(nil, "/etc/ehos/database-ca/ca.crt")
      [cacertfile: "/etc/ehos/database-ca/ca.crt"]

      iex> Ehos.Repo.TLS.from_env(nil, nil)
      true

      iex> Ehos.Repo.TLS.from_env("disable", nil)
      false

  Raises `ArgumentError` for an unknown value, and for `disable` together with a CA certificate,
  which asks for two contradictory things.
  """
  @spec from_env(String.t() | nil, String.t() | nil) :: boolean() | keyword()
  def from_env(tls, ca_cert_file) do
    case {blank_to_nil(tls), blank_to_nil(ca_cert_file)} do
      {mode, nil} when mode in [nil, "verify"] ->
        true

      {mode, file} when mode in [nil, "verify"] ->
        [cacertfile: file]

      {"disable", nil} ->
        false

      {"disable", _file} ->
        raise ArgumentError,
              "DATABASE_TLS=disable and DATABASE_CA_CERT_FILE contradict each other; unset one"

      {mode, _file} ->
        raise ArgumentError,
              "DATABASE_TLS must be one of: disable, verify; got #{inspect(mode)}"
    end
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value
end
