defmodule Ehos.Mcp.Access do
  @moduledoc """
  What the `mcp` role holds for a person, and for how long (D-214): their view of the environment
  and their credentials to its applications, each cached in memory by a hash of the assistant
  token, never past the token, and never past the credential.

  The role holds no key, so it verifies an assistant token by asking EHOS for the view it opens
  (`Ehos.Mcp.Governance`): a token EHOS answers is EHOS's, live, and for the environment it names.
  The role then reads the token's own claims, and refuses it for another address than the one it
  was sent to (D-215).

  A view is cached with each application's assistant document kept once, under a digest of the
  document, however many views carry it: the people of one role, and each token of one person,
  share it. Each entry, a view or a document, is kept compressed, as a binary whose size is the
  memory it takes; a view with an entry larger than 64 KiB is not cached, and is read from EHOS at
  each call instead. So the views cache takes at most its `maxViews` entries of 64 KiB each.

  `opts` names, for every call: `settings:`, the role's `Ehos.Mcp.Settings`; `views:` and
  `credentials:`, the two caches the role started (`Ehos.Mcp`).
  """

  alias Ehos.Mcp.Governance

  # A view is read again at least this often: a role binding removed, a sign-in ended or a
  # capability hidden shows within it, where nothing else asks EHOS.
  @view_lifetime :timer.minutes(1)
  @credential_margin 5
  # The largest entry the views cache keeps, so its `maxViews` entries bound its memory (#2100).
  @max_entry 65_536
  @packing [:deterministic, compressed: 6]

  @typedoc "What `opts` names: the settings and the caches."
  @type opts :: keyword()

  @doc """
  Verifies `token` for the address `audience`, as attesto's `:verify` callback (`Ehos.Mcp.Endpoint`):
  the token's claims once EHOS answers its view, and the address its audience names is `audience`.
  `{:error, {:temporarily_unavailable, _}}` while EHOS does not answer, which attesto answers 503.
  """
  @spec verify(term(), String.t(), keyword(), opts()) :: {:ok, map()} | {:error, term()}
  def verify(_config, token, verify_opts, opts) do
    audiences = Keyword.get(verify_opts, :trusted_audiences, [])

    with {:ok, claims} <- claims(token),
         :ok <- unexpired(claims),
         :ok <- audience(claims, audiences),
         :ok <- checked(view(token, opts)) do
      {:ok, claims}
    else
      {:error, :unavailable} -> {:error, {:temporarily_unavailable, :governance}}
      {:error, _refused} -> {:error, :invalid_token}
    end
  end

  # EHOS checked the token, then found its view too large to answer: each call says so.
  defp checked({:ok, _view}), do: :ok
  defp checked({:error, :view_too_large}), do: :ok
  defp checked({:error, _refused} = refused), do: refused

  # Refused here, so a token already ended costs EHOS nothing.
  defp unexpired(%{"exp" => exp}) do
    if exp > System.os_time(:second), do: :ok, else: {:error, :expired}
  end

  defp audience(%{"aud" => audience}, audiences) do
    if audience in audiences, do: :ok, else: {:error, :invalid_audience}
  end

  @doc """
  The person's view of the environment `token` names, from the cache while it holds one, read
  from EHOS otherwise. `fresh: true` reads it from EHOS whatever the cache holds, as a call to an
  application does, so a capability a deployment has just hidden is refused (D-214).
  """
  @spec view(String.t(), opts(), keyword()) :: {:ok, Governance.view()} | {:error, term()}
  def view(token, opts, read \\ []) do
    key = digest(token)

    case cached(views(opts), key, Keyword.get(read, :fresh, false)) do
      {:ok, %{} = view} -> {:ok, view}
      _none -> read_view(token, key, opts)
    end
  end

  defp cached(_cache, _key, true = _fresh), do: :none

  defp cached(cache, key, false = _fresh) do
    with {:ok, packed} when is_binary(packed) <- Cachex.get(cache, key),
         %{"applications" => applications} = view <-
           Plug.Crypto.non_executable_binary_to_term(packed, [:safe]),
         {:ok, applications} <- documents(cache, applications) do
      {:ok, %{view | "applications" => applications}}
    end
  end

  # A view's documents, from the cache; a document dropped before its view drops the view too.
  defp documents(cache, applications, found \\ [])

  defp documents(_cache, [], found), do: {:ok, Enum.reverse(found)}

  defp documents(cache, [application | rest], found) do
    case Cachex.get(cache, application["document"]) do
      {:ok, packed} when is_binary(packed) ->
        document = Plug.Crypto.non_executable_binary_to_term(packed, [:safe])
        documents(cache, rest, [Map.put(application, "document", document) | found])

      _dropped ->
        :none
    end
  end

  defp read_view(token, key, opts) do
    case Governance.current().view(settings(opts), token) do
      {:ok, view} ->
        # EHOS has just answered for the token, so the view is good for this call even when the
        # token ended since; it is kept only while time is left.
        _cached = keep_view(views(opts), key, view, lifetime(token, @view_lifetime))
        {:ok, view}

      # EHOS said nothing about the token: a view kept before stays.
      {:error, :unavailable} = unavailable ->
        unavailable

      # EHOS refused the token: a view kept before no longer answers for it.
      {:error, _refusal} = refused ->
        _dropped = Cachex.del(views(opts), key)
        refused
    end
  end

  # The view, each application's document replaced by its digest, and each document under its
  # digest. A document lives the view's whole minute whichever token wrote it last: it is found
  # only through a live view that names it.
  defp keep_view(_cache, _key, _view, lifetime) when lifetime <= 0, do: :not_kept

  defp keep_view(cache, key, %{"applications" => applications} = view, lifetime) do
    with {:ok, shared, documents} <- shared(applications, [], []),
         {:ok, packed} <- packed(%{view | "applications" => shared}) do
      _documents = Cachex.put_many(cache, documents, expire: @view_lifetime)
      Cachex.put(cache, key, packed, expire: lifetime)
    else
      # A fresh read too large to keep drops the view kept before it, which is no longer current.
      {:error, :too_large} -> Cachex.del(cache, key)
    end
  end

  defp shared([], shared, documents), do: {:ok, Enum.reverse(shared), documents}

  defp shared([application | rest], shared, documents) do
    with {:ok, packed} <- packed(application["document"]) do
      digest = {:document, :crypto.hash(:sha256, packed)}
      application = Map.put(application, "document", digest)
      shared(rest, [application | shared], [{digest, packed} | documents])
    end
  end

  # A binary of its own, not a part of the governance plane's answer, which a decoded string
  # refers to; refused past the bound before anything is hashed or kept.
  defp packed(term) do
    packed = :erlang.term_to_binary(term, @packing)
    if byte_size(packed) <= @max_entry, do: {:ok, packed}, else: {:error, :too_large}
  end

  @doc """
  A credential to the application at `address` for the person `token` names: from the cache while
  it holds one, exchanged at EHOS otherwise, and kept until it ends.
  """
  @spec credential(String.t(), String.t(), opts()) :: {:ok, String.t()} | {:error, term()}
  def credential(token, address, opts) do
    key = {digest(token), address}

    case Cachex.get(credentials(opts), key) do
      {:ok, credential} when is_binary(credential) -> {:ok, credential}
      _none -> exchange(token, address, key, opts)
    end
  end

  defp exchange(token, address, key, opts) do
    asked = System.monotonic_time(:millisecond)

    with {:ok, %{token: credential, expires_in: seconds}} <-
           Governance.current().exchange(settings(opts), token, address) do
      # `expires_in` counts from when EHOS issued it, at most the call's time ago; dropped a little
      # before it ends besides, so a call made with it does not reach the application late.
      taken = System.monotonic_time(:millisecond) - asked
      lifetime = lifetime(token, :timer.seconds(seconds - @credential_margin) - taken)
      usable(credentials(opts), key, credential, lifetime)
    end
  end

  # A credential that ends, or whose token ends, before a call could use it is not used.
  defp usable(_cache, _key, _credential, lifetime) when lifetime <= 0, do: {:error, :unavailable}

  defp usable(cache, key, credential, lifetime) do
    _cached = keep(cache, key, credential, lifetime)
    {:ok, credential}
  end

  defp keep(_cache, _key, _value, lifetime) when lifetime <= 0, do: :not_kept
  defp keep(cache, key, value, lifetime), do: Cachex.put(cache, key, value, expire: lifetime)

  @doc "The claims of `token`, read without verifying it: only once EHOS has answered for it."
  @spec claims(String.t()) :: {:ok, map()} | {:error, :malformed}
  def claims(token) do
    case Joken.peek_claims(token) do
      {:ok, %{"aud" => audience, "exp" => exp} = claims}
      when is_binary(audience) and is_integer(exp) ->
        {:ok, claims}

      _malformed ->
        {:error, :malformed}
    end
  rescue
    _malformed -> {:error, :malformed}
  end

  # Never past the token: a cached entry ends with it, however long it would otherwise live. Zero
  # or less when no time is left.
  defp lifetime(token, at_most) do
    {:ok, %{"exp" => exp}} = claims(token)
    min(:timer.seconds(exp) - System.os_time(:millisecond), at_most)
  end

  defp digest(token), do: :crypto.hash(:sha256, token)

  defp settings(opts), do: Keyword.fetch!(opts, :settings)
  defp views(opts), do: Keyword.fetch!(opts, :views)
  defp credentials(opts), do: Keyword.fetch!(opts, :credentials)
end
