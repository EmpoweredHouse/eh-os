defmodule Ehos.DeploymentIdentities.GitHubToken do
  @moduledoc """
  Verifies the OIDC token a GitHub Actions job asked for (D-110), and reads what it says.

  The cheap checks come first, on the unverified token: it parses, its header's `alg` is `RS256`,
  and its `iss` and `aud` are GitHub's and EHOS's issuer URL. Only then is its key looked up
  (`Ehos.DeploymentIdentities.GitHubKeys`) and its signature checked, with JOSE. Its `exp`, `nbf`
  and `iat` hold with sixty seconds' leeway. Every claim EHOS reads is then bounded and checked:
  an id is digits, and a string is at most 255 bytes of text with no control or formatting
  character, since a claim GitHub signed is still a string an outsider chose.
  """

  alias Ehos.Credentials
  alias Ehos.DeploymentIdentities.GitHubKeys

  @issuer "https://token.actions.githubusercontent.com"
  @alg "RS256"
  @leeway_seconds 60
  @max_bytes 255
  # A ref, and a workflow's `<owner/name>/<path>@<ref>`, may be long: they are matched whole, and
  # cut only where a row keeps them.
  @max_matched_bytes 1_024
  # PostgreSQL's bigint, which GitHub's ids fit.
  @max_id 9_223_372_036_854_775_807
  @max_token_bytes 16_384

  # What EHOS reads of a token, each a string GitHub always sends; `environment` only when the job
  # names one.
  @ids [:repository_id, :repository_owner_id, :actor_id, :run_id, :run_attempt]
  @strings [:jti, :repository, :event_name, :actor, :sha]
  @matched [:ref, :job_workflow_ref]

  @typedoc "What a token says, as EHOS reads it."
  @type claims :: %{
          jti: String.t(),
          exp: integer(),
          repository: String.t(),
          repository_id: pos_integer(),
          repository_owner_id: pos_integer(),
          ref: String.t(),
          ref_protected: boolean(),
          environment: String.t() | nil,
          event_name: String.t(),
          job_workflow_ref: String.t(),
          sha: String.t(),
          actor: String.t(),
          actor_id: pos_integer(),
          run_id: pos_integer(),
          run_attempt: pos_integer()
        }

  @typedoc "Why a token was not accepted, and the key id it named, when it named one."
  @type refusal ::
          :malformed
          | :wrong_issuer
          | :wrong_audience
          | :unknown_key
          | :keys_unavailable
          | :bad_signature
          | :expired

  @doc "How far past its expiry, or before its start, a token is still taken, in seconds."
  @spec leeway_seconds() :: pos_integer()
  def leeway_seconds, do: @leeway_seconds

  @doc "GitHub Actions' issuer."
  @spec issuer() :: String.t()
  def issuer, do: @issuer

  @doc """
  Verifies `token` at `now`, in Unix seconds. A refusal comes with the `kid` the token named, when
  it named one that fits a record, for the counted refusals (D-110, "What is recorded").
  """
  @spec verify(term(), integer(), GenServer.server()) ::
          {:ok, claims()} | {:error, refusal(), String.t() | nil}
  def verify(token, now \\ System.os_time(:second), keys \\ GitHubKeys)

  def verify(token, now, keys) when is_binary(token) and byte_size(token) <= @max_token_bytes do
    with {:ok, header, payload} <- peeked(token), do: verified(header, payload, token, now, keys)
  end

  def verify(_token, _now, _keys), do: {:error, :malformed, nil}

  defp verified(header, payload, token, now, keys) do
    kid = kid(header)

    case checked(header, payload, token, now, kid, keys) do
      {:ok, claims} -> {:ok, claims}
      {:error, reason} -> {:error, reason, kid}
    end
  end

  defp peeked(token) do
    with [_, _, _] <- String.split(token, "."),
         %JOSE.JWS{} = jws <- JOSE.JWT.peek_protected(token),
         {_, header} <- JOSE.JWS.to_map(jws),
         %JOSE.JWT{fields: payload} <- JOSE.JWT.peek_payload(token),
         true <- is_map(header) and is_map(payload) do
      {:ok, header, payload}
    else
      _ -> {:error, :malformed, nil}
    end
  rescue
    _exception -> {:error, :malformed, nil}
  end

  defp kid(%{"kid" => kid}) when is_binary(kid) and byte_size(kid) <= @max_bytes do
    if invisible?(kid), do: nil, else: kid
  end

  defp kid(_header), do: nil

  # The cheap checks, then the key, the signature, the time and the claims.
  defp checked(header, payload, token, now, kid, keys) do
    with :ok <- cheap(header, payload),
         {:ok, key} <- keys_key(kid, keys),
         :ok <- signed(key, token),
         :ok <- timely(payload, now) do
      read(payload)
    end
  end

  defp cheap(header, payload) do
    cond do
      header["alg"] != @alg -> {:error, :malformed}
      payload["iss"] != @issuer -> {:error, :wrong_issuer}
      payload["aud"] != Credentials.issuer() -> {:error, :wrong_audience}
      not is_binary(header["kid"]) -> {:error, :malformed}
      true -> :ok
    end
  end

  defp keys_key(nil, _keys), do: {:error, :malformed}
  defp keys_key(kid, keys), do: GitHubKeys.key(kid, keys)

  defp signed(key, token) do
    case JOSE.JWS.verify_strict(key, [@alg], token) do
      {true, _payload, _jws} -> :ok
      _refused -> {:error, :bad_signature}
    end
  rescue
    _exception -> {:error, :bad_signature}
  end

  defp timely(%{"exp" => exp, "iat" => iat} = payload, now)
       when is_integer(exp) and is_integer(iat) do
    nbf = Map.get(payload, "nbf", iat)

    cond do
      not is_integer(nbf) -> {:error, :malformed}
      exp + @leeway_seconds < now -> {:error, :expired}
      nbf - @leeway_seconds > now or iat - @leeway_seconds > now -> {:error, :expired}
      true -> :ok
    end
  end

  defp timely(_payload, _now), do: {:error, :malformed}

  defp read(payload) do
    with {:ok, ids} <- each(@ids, payload, &id/1),
         {:ok, strings} <- each(@strings, payload, &text(&1, @max_bytes)),
         {:ok, matched} <- each(@matched, payload, &text(&1, @max_matched_bytes)),
         {:ok, environment} <- optional_text(payload["environment"]),
         {:ok, protected} <- protected(payload["ref_protected"]) do
      {:ok,
       ids
       |> Map.merge(strings)
       |> Map.merge(matched)
       |> Map.merge(%{exp: payload["exp"], environment: environment, ref_protected: protected})}
    end
  end

  defp each(names, payload, read) do
    Enum.reduce_while(names, {:ok, %{}}, fn name, {:ok, read_so_far} ->
      case read.(payload[Atom.to_string(name)]) do
        {:ok, value} -> {:cont, {:ok, Map.put(read_so_far, name, value)}}
        :error -> {:halt, {:error, :malformed}}
      end
    end)
  end

  # GitHub sends its ids as strings of digits.
  defp id(value) when is_binary(value) and byte_size(value) in 1..19 do
    case Integer.parse(value) do
      {id, ""} when id > 0 and id <= @max_id -> {:ok, id}
      _not_an_id -> :error
    end
  end

  defp id(value) when is_integer(value) and value > 0 and value <= @max_id, do: {:ok, value}
  defp id(_value), do: :error

  defp text(value, max_bytes)
       when is_binary(value) and byte_size(value) > 0 and byte_size(value) <= max_bytes do
    if String.valid?(value) and not invisible?(value),
      do: {:ok, value},
      else: :error
  end

  defp text(_value, _max_bytes), do: :error

  defp optional_text(nil), do: {:ok, nil}
  defp optional_text(""), do: {:ok, nil}

  defp optional_text(value) do
    case text(value, @max_bytes) do
      {:ok, value} -> {:ok, value}
      :error -> {:error, :malformed}
    end
  end

  defp protected(value) when value in ["true", true], do: {:ok, true}
  defp protected(value) when value in ["false", false, nil], do: {:ok, false}
  defp protected(_value), do: {:error, :malformed}

  # A tab or a line feed, or a character a person may not see (`Ehos.Text.hidden?/1`), would let
  # one name read as another.
  defp invisible?(text), do: String.contains?(text, ["\t", "\n"]) or Ehos.Text.hidden?(text)
end
