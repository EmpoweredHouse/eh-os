defmodule Ehos.Licensing.Messages do
  @moduledoc """
  What the installation signs for the license server with its own key (D-212,
  `docs/licensing-protocol.md`): the assertion each request of the registration carries
  (RFC 7523, with the public key in `cnf.jwk`, RFC 7800), the report, and the token that opens the
  license server's page to ask for Enterprise (D-251). Each carries `iat`, an `aud` of the server,
  and a new `jti`, so the server refuses one that is old, sent elsewhere or seen before.
  """

  @alg "Ed25519"
  # How long an assertion holds: the protocol allows 300 seconds, and a poll needs far less.
  @assertion_seconds 60
  # D-251, amended on 20 December 2026: how long the page's token holds, the most the protocol
  # allows. A person opens the page within it, once.
  @page_seconds 600

  @typedoc "The installation's identity (`t:Ehos.Licensing.Store.identity/0`)."
  @type identity :: %{kid: String.t(), jwk: JOSE.JWK.t()}

  @typedoc """
  What a report says beyond who sends it and to whom: the license in force's `jti`, EHOS's
  version, the digest of its image and its commit (D-249), and, in the full report only, the
  counts and the features in use.
  """
  @type report_claims :: %{
          required(:license) => String.t(),
          required(:version) => String.t(),
          required(:image) => String.t() | nil,
          required(:commit) => String.t() | nil,
          optional(:applications) => non_neg_integer(),
          optional(:utility_services) => non_neg_integer(),
          optional(:environments) => non_neg_integer(),
          optional(:features_in_use) => [String.t()]
        }

  @doc """
  The assertion of the installation `identity` for the license server `server`, signed at `now`
  (seconds since the Unix epoch), with a new `jti`.
  """
  @spec assertion(identity(), String.t(), integer()) :: String.t()
  def assertion(identity, server, now) do
    {_modules, public} = JOSE.JWK.to_public_map(identity.jwk)

    sign(identity, "ehos-registration+jwt", %{
      "iss" => identity.kid,
      "sub" => identity.kid,
      "aud" => server,
      "iat" => now,
      "exp" => now + @assertion_seconds,
      "jti" => Ecto.UUID.generate(),
      "cnf" => %{"jwk" => Map.take(public, ["kty", "crv", "x"])}
    })
  end

  @doc """
  The report of the installation `identity` to `server`, signed at `now` with a new `jti`:
  exactly the claims `claims` give and those that say who sends it to whom.
  """
  @spec report(identity(), String.t(), integer(), report_claims()) :: String.t()
  def report(identity, server, now, claims) do
    claims =
      claims
      |> Map.new(fn {name, value} -> {Atom.to_string(name), value} end)
      |> Map.merge(%{
        "iss" => identity.kid,
        "aud" => server,
        "iat" => now,
        "jti" => Ecto.UUID.generate()
      })

    sign(identity, "ehos-report+jwt", claims)
  end

  @doc """
  The address of the Enterprise page of `server` (D-251) for the installation `identity`, with the
  token that opens it in its fragment, signed at `now` with a new `jti`, and the token's `jti` and
  `exp`, #{@page_seconds} seconds later. The token's `aud` is the page's address,
  `page_address/1`, so no other message of the protocol is taken for it.
  """
  @spec enterprise_page(identity(), String.t(), integer()) ::
          %{url: String.t(), jti: String.t(), exp: integer()}
  def enterprise_page(identity, server, now) do
    jti = Ecto.UUID.generate()
    exp = now + @page_seconds

    token =
      sign(identity, "ehos-enterprise-page+jwt", %{
        "iss" => identity.kid,
        "aud" => page_address(server),
        "iat" => now,
        "exp" => exp,
        "jti" => jti
      })

    %{url: page_address(server) <> "#" <> token, jti: jti, exp: exp}
  end

  @doc "The address of the Enterprise page of `server`: its address followed by `/enterprise`."
  @spec page_address(String.t()) :: String.t()
  def page_address(server), do: server <> "/enterprise"

  defp sign(identity, typ, claims) do
    header = %{"alg" => @alg, "typ" => typ, "kid" => identity.kid}

    {_modules, token} =
      identity.jwk
      |> JOSE.JWS.sign(Jason.encode!(claims), header)
      |> JOSE.JWS.compact()

    # JOSE's spec allows iodata; a compact token is one binary.
    IO.iodata_to_binary(token)
  end
end
