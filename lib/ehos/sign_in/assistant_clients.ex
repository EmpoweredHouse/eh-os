defmodule Ehos.SignIn.AssistantClients do
  @moduledoc """
  The AI assistants' clients an installation lists (D-214): who lists and removes one, and the
  client a listed URL is, from the Client ID Metadata Document at that URL.

  - `list/1`, `add/2` and `remove/2` are what the console's page and EHOS's API do, each needing
    `ehos.assistant_client.manage` at the platform. Listing and removing are decisions in the audit
    record, allowed or refused; reading is recorded only when refused.
  - A URL is listed only when it is a Client ID Metadata Document's URL, on port 443, on a host the
    chart names (`c:Ehos.SignIn.Settings.assistant_client_hosts/0`), since the egress proxy reaches
    no other (D-125). It may be marked as a program on the person's computer, such as Claude Code.
    An assistant EHOS knows (`Ehos.SignIn.KnownAssistants`) is listed by its name, which gives both
    (D-219); `known/1` says which of them are listed, and which the chart allows.
  - Removing one deletes it and ends every sign-in of its client (`Ehos.SignInSessions.end_client/1`);
    `listed?/1` then refuses its exchanges and views.
  - `client/2` is the client a listed URL is: EHOS fetches its document through the egress proxy
    (`Ehos.SignIn.ClientDocument`), checks it on every fetch (`check/3`), and keeps the document or
    its refusal on this node for what the fetch says, at most a day, counted on the node's
    monotonic clock. Sign-ins that find it due at once wait for one fetch. A URL not listed is
    never fetched. A client whose document names `private_key_jwt` proves itself with a key at the
    document's `jwks_uri`, on the same host, which EHOS fetches the same way and keeps no longer
    (D-219).
  """

  import Ecto.Query, only: [from: 2]

  alias Attesto.ClientIdMetadata
  alias Attesto.JWS
  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Clock
  alias Ehos.EgressProxy
  alias Ehos.Principals
  alias Ehos.Repo
  alias Ehos.SignIn.{AssistantClient, Client, ClientDocument, KnownAssistants, Settings, Token}
  alias Ehos.SignInSessions

  @manage "ehos.assistant_client.manage"
  # What the cache holds at most, each entry also dropped at its end.
  @documents_limit 256
  # A fetch that failed is kept this long, so a client that is down is not asked at each request.
  @failure_ms :timer.minutes(1)
  @max_url_length 2_000
  @loopback_hosts ["127.0.0.1", "::1"]
  # D-219: the algorithms of the keys EHOS keeps for an assistant's client, Ed25519 and RS256.
  @kept_algs ["Ed25519", "RS256"]

  @typedoc "A listed client as the console and EHOS's API show it."
  @type reading :: %{
          id: Ecto.UUID.t(),
          url: String.t(),
          on_computer: boolean(),
          listed_by: String.t() | nil,
          listed_at: DateTime.t()
        }

  @typedoc "A known assistant (`Ehos.SignIn.KnownAssistants`) as the console and EHOS's API show it."
  @type known :: %{
          name: String.t(),
          title: String.t(),
          url: String.t(),
          host: String.t(),
          on_computer: boolean(),
          host_named: boolean(),
          listed: boolean(),
          listed_as_other_kind: boolean()
        }

  @typedoc """
  Why listing or removing a URL was refused; each is recorded:

    * `:forbidden` — the caller does not hold `ehos.assistant_client.manage` at the platform;
    * `:invalid_url` — not the URL of a Client ID Metadata Document: `https`, a path, no fragment,
      userinfo or dot segments, and at most 2,000 characters;
    * `:port` — a port other than 443, which the egress proxy does not reach;
    * `:host_not_named` — a host the chart does not name in `governance.assistants.clientHosts`;
    * `:taken` — the URL is listed already;
    * `:listed_as_web_client`, `:listed_on_computer` — the URL is listed already as the other
      kind of client, which must be removed before the URL is listed as this kind;
    * `:unknown_assistant` — a name that names no known assistant;
    * `:not_found` — no listed client of that id.
  """
  @type refusal ::
          :forbidden
          | :invalid_url
          | :port
          | :host_not_named
          | :taken
          | :listed_as_web_client
          | :listed_on_computer
          | :unknown_assistant
          | :not_found

  @typedoc """
  Why a client's document is refused: what `Attesto.ClientIdMetadata.validate_document/2` refuses,
  a method other than `none` and `private_key_jwt` (`:auth_method`), `private_key_jwt` with no
  `jwks_uri` on the document's host (`:jwks_uri`), keys that are no JWK Set, hold private or
  symmetric material, or hold no well-formed key for signing with Ed25519 or `RS256` over 2048
  bits, as attesto checks a key at the token request (`:jwks`),
  no redirect URI that EHOS allows, or a fetch of the document or its keys that failed.
  """
  @type document_refusal ::
          ClientIdMetadata.document_error()
          | :auth_method
          | :jwks_uri
          | :jwks
          | :redirect_uri
          | ClientDocument.failure()

  @doc """
  The cache of fetched documents and the fetches under way, which the governance plane starts.
  Options: `name:`, which `client/2` is given, `#{inspect(__MODULE__)}` by default; `proxy:`, the
  egress proxy each fetch goes through, `Ehos.EgressProxy.configured/0` by default.
  """
  @spec child_spec(keyword()) :: Supervisor.child_spec()
  def child_spec(opts) do
    import Cachex.Spec, only: [hook: 1]

    opts = Keyword.validate!(opts, [:proxy, name: __MODULE__])
    name = opts[:name]
    proxy = Keyword.get_lazy(opts, :proxy, &EgressProxy.configured/0)
    hooks = [hook(module: Cachex.Limit.Evented, args: {@documents_limit, []})]

    children = [
      {Cachex, [documents(name), [hooks: hooks, transactions: true]]},
      {Task.Supervisor, name: tasks(name)},
      # Keeps the request options with the fetches, so a caller reads them without a call.
      {Registry,
       keys: :unique,
       name: fetches(name),
       meta: [request_options: EgressProxy.request_options(proxy)]}
    ]

    %{
      id: name,
      start: {Supervisor, :start_link, [children, [strategy: :one_for_all, name: name]]},
      type: :supervisor
    }
  end

  defp documents(name), do: Module.concat(name, Documents)
  defp fetches(name), do: Module.concat(name, Fetches)
  defp tasks(name), do: Module.concat(name, Tasks)

  @doc "The listed clients, for `scope`, by URL."
  @spec list(Scope.t() | nil) :: {:ok, [reading()]} | {:error, :forbidden}
  def list(scope) do
    if allowed?(scope) do
      {:ok, readings(Repo.all(from c in AssistantClient, order_by: c.url))}
    else
      _ = Audit.refused(scope, "assistant_client.read", :missing_capability, capability: @manage)
      {:error, :forbidden}
    end
  end

  @doc """
  The URL of each listed client and whether it is a program on the person's computer, by URL: what
  anyone signed in may know, since it is what they may sign in from. Who listed each, and when,
  stays with `list/1`.
  """
  @spec listed_clients() :: [%{url: String.t(), on_computer: boolean()}]
  def listed_clients,
    do:
      Repo.all(
        from c in AssistantClient,
          order_by: c.url,
          select: %{url: c.url, on_computer: c.on_computer}
      )

  @doc "The hosts the chart names, on which a URL may be listed, for the console's form."
  @spec hosts() :: [String.t()]
  def hosts, do: Settings.current().assistant_client_hosts()

  @doc """
  The known assistants (`Ehos.SignIn.KnownAssistants`), each with whether one of `listed`, the
  readings `list/1` gave, is its URL listed as its kind of client, or as the other kind, which
  must be removed before it is allowed, and whether the chart names its host.
  """
  @spec known([reading()]) :: [known()]
  def known(listed) do
    # A URL listed as the other kind of client is not this assistant: its redirect URIs differ.
    entries = MapSet.new(listed, &{&1.url, &1.on_computer})
    hosts = hosts()

    for assistant <- KnownAssistants.all() do
      Map.merge(assistant, %{
        host_named: assistant.host in hosts,
        listed: MapSet.member?(entries, {assistant.url, assistant.on_computer}),
        listed_as_other_kind: MapSet.member?(entries, {assistant.url, not assistant.on_computer})
      })
    end
  end

  @doc "Whether `scope` holds `ehos.assistant_client.manage` at the platform, for a page's link."
  @spec manages?(Scope.t() | nil) :: boolean()
  def manages?(scope), do: allowed?(scope)

  @doc """
  Lists, as a decision of `scope`, the URL `"url"` from `params`, marked as a program on the
  person's computer when `"on_computer"` is `true` or `"true"`; or, given `"known"`, the URL of the
  known assistant of that name, marked as its entry says (D-219). Nothing is fetched: the document
  is checked at each sign-in.
  """
  @spec add(Scope.t() | nil, map()) :: {:ok, reading()} | {:error, refusal()}
  def add(scope, %{"known" => name}) do
    case KnownAssistants.fetch(name) do
      {:ok, assistant} ->
        decide_add(
          scope,
          {:ok, assistant.url, assistant.on_computer},
          %{"known" => name, "url" => assistant.url, "on_computer" => assistant.on_computer}
        )

      :error ->
        decide_add(scope, {:error, :unknown_assistant}, %{"known" => given(name)})
    end
  end

  def add(scope, params) when is_map(params) do
    url = params["url"]
    on_computer = params["on_computer"] in [true, "true"]

    decide_add(scope, {:ok, url, on_computer}, %{
      "url" => given(url),
      "on_computer" => on_computer
    })
  end

  # `target` is what is listed, or why nothing can be; the capability is checked before either.
  defp decide_add(scope, target, asked) do
    Audit.decide(
      scope,
      "assistant_client.add",
      [capability: @manage, scope: :platform, details: asked],
      fn ->
        # D-47: first, before the capability is checked and any row is locked.
        :ok = Authority.lock_bindings(:shared)

        with :ok <- allowed(scope),
             {:ok, url, on_computer} <- target,
             {:ok, url} <- listable(url),
             :ok <- not_listed_as_other_kind(url, on_computer),
             {:ok, client} <- inserted(scope, url, on_computer) do
          [reading] = readings([client])
          {:ok, reading, []}
        end
      end
    )
  end

  @doc """
  Removes, as a decision of `scope`, the listed client `id`, and ends every sign-in of its client.
  """
  @spec remove(Scope.t() | nil, term()) :: {:ok, reading()} | {:error, refusal()}
  def remove(scope, id) do
    Audit.decide(
      scope,
      "assistant_client.remove",
      [capability: @manage, scope: :platform, details: %{"id" => given(id)}],
      fn ->
        # D-47: first, before the capability is checked and any row is locked.
        :ok = Authority.lock_bindings(:shared)

        with :ok <- allowed(scope),
             {:ok, id} <- found(Ecto.UUID.cast(id)),
             %AssistantClient{} = client <- locked(id) || {:error, :not_found} do
          [reading] = readings([client])
          _deleted = Repo.delete!(client)
          # Codes first, as SignInSessions.end_subject/2 does: a code being exchanged now is then
          # flagged, or its family is there for end_client to find. The other order leaves a
          # family that listing the URL again would bring back.
          _deleted = SignInSessions.cut_off_codes(client_id: client.url)
          :ok = SignInSessions.end_client(client.url)
          {:ok, reading, details: %{"url" => client.url, "on_computer" => client.on_computer}}
        end
      end
    )
  end

  defp found({:ok, id}), do: {:ok, id}
  defp found(:error), do: {:error, :not_found}

  defp locked(id),
    do: Repo.one(from c in AssistantClient, where: c.id == ^id, lock: "FOR UPDATE")

  @doc """
  Whether `client_id` is shaped as a Client ID Metadata Document's URL, which only a listed client
  may be; it checks nothing else, and reads nothing.
  """
  @spec url?(term()) :: boolean()
  def url?(client_id), do: ClientIdMetadata.client_id_url?(client_id)

  @doc """
  Whether `client_id` may still exchange its assistant token: a built-in client, or a URL that is
  listed. One that was removed may not, whatever its sign-ins (D-214).
  """
  @spec listed?(String.t()) :: boolean()
  def listed?(client_id) when is_binary(client_id) do
    if url?(client_id),
      do: Repo.exists?(from c in AssistantClient, where: c.url == ^client_id),
      else: true
  end

  @doc """
  The client the listed URL `url` is, from its document, as the cache `server` keeps it:
  `{:error, :unlisted}` without a fetch when it is not listed, and `{:error, reason}` when its
  document is refused or could not be fetched.
  """
  @spec client(String.t(), atom()) ::
          {:ok, Client.t()} | {:error, :unlisted | document_refusal()}
  def client(url, server \\ __MODULE__) when is_binary(url) do
    case Repo.one(from c in AssistantClient, where: c.url == ^url) do
      nil -> {:error, :unlisted}
      %AssistantClient{url: url, on_computer: on_computer} -> document(server, {url, on_computer})
    end
  end

  # The decision on the document and its keys as this node last made it, while it holds; else
  # fetched and decided again, once for all who ask at the time. A client listed again with the
  # other mark is decided anew.
  defp document(server, key) do
    case kept(server, key) do
      {:ok, decision} -> decision
      :due -> coalesced(server, key)
    end
  end

  # The deadline is the node's monotonic time, so a step of the wall clock keeps nothing longer;
  # Cachex's own expiry, on the wall clock, only frees the memory.
  defp kept(server, key) do
    now = now()

    case Cachex.get(documents(server), key) do
      {:ok, {decision, until}} when until > now -> {:ok, decision}
      _missing_or_past -> :due
    end
  end

  # One fetch per document on this node: a task of the caller's registers under the key and
  # fetches; a caller whose task finds the key taken waits for that fetch to end, then reads what
  # it kept. The task runs for the caller, as its `$callers`, so it reaches what the caller may.
  # The fetches are bounded (`Ehos.SignIn.ClientDocument`), so the waits are. A fetch that crashed
  # kept nothing: its caller keeps the client unreachable, as long as a failed fetch, and those who
  # waited for it are told so, rather than each fetching again in turn.
  defp coalesced(server, key) do
    task = Task.Supervisor.async_nolink(tasks(server), fn -> registered_fetch(server, key) end)

    case Task.yield(task, :infinity) do
      {:ok, {:fetched, decision}} -> decision
      {:ok, {:taken, fetcher}} -> waited(server, key, fetcher)
      {:exit, _crashed} -> crashed(server, key)
    end
  end

  defp registered_fetch(server, key) do
    case Registry.register(fetches(server), key, nil) do
      {:ok, _owner} -> {:fetched, kept_or_fetched(server, key)}
      {:error, {:already_registered, fetcher}} -> {:taken, fetcher}
    end
  end

  # A fetch that ended between this caller's read and its register kept its decision already.
  defp kept_or_fetched(server, key) do
    case kept(server, key) do
      {:ok, decision} -> decision
      :due -> fetched(server, key)
    end
  end

  defp waited(server, key, fetcher) do
    ref = Process.monitor(fetcher)
    receive do: ({:DOWN, ^ref, :process, ^fetcher, reason} -> after_fetch(server, key, reason))
  end

  # `:noproc`: the fetch ended before the wait began. A crash seen so, between the register and
  # the monitor, costs this caller one fetch of its own.
  defp after_fetch(server, key, reason) when reason in [:normal, :noproc],
    do: document(server, key)

  defp after_fetch(_server, _key, _crashed), do: {:error, :unreachable}

  defp fetched(server, {url, on_computer} = key) do
    {:ok, request_options} = Registry.meta(fetches(server), :request_options)
    now = now()

    {decision, kept_ms} =
      url |> fetch(request_options) |> decided(url, on_computer, request_options)

    {:ok, true} =
      Cachex.put(documents(server), key, {decision, now + kept_ms}, expire: kept_ms)

    decision
  end

  # The key was freed when the fetch crashed, so another caller may have fetched since: its
  # decision stays. The crash is kept a minute from now, and a cache that refuses it changes
  # nothing for this caller. The cache is transactional, so no put lands between the read and
  # the write.
  defp crashed(server, key) do
    now = now()
    refused = {{:error, :unreachable}, now + @failure_ms}

    _kept_or_refused =
      Cachex.transaction(documents(server), [key], fn cache ->
        case Cachex.get(cache, key) do
          {:ok, {_decision, until}} when until > now -> :kept
          _missing_or_past -> Cachex.put(cache, key, refused, expire: @failure_ms)
        end
      end)

    {:error, :unreachable}
  end

  defp now, do: Clock.current().monotonic_ms()

  # D-125: through the egress proxy, which reaches only the hosts the chart names.
  defp fetch(url, request_options), do: ClientDocument.current().fetch(url, request_options)

  defp decided({:error, failure}, _url, _on_computer, _request_options),
    do: {{:error, failure}, @failure_ms}

  defp decided({:ok, document, kept_ms}, url, on_computer, request_options) do
    url
    |> check(document, on_computer)
    |> with_keys({url, on_computer, kept_ms}, request_options)
  end

  defp with_keys({:ok, redirect_uris, :none}, {url, on_computer, kept_ms}, _request_options),
    do: {{:ok, Client.listed(url, redirect_uris, on_computer)}, kept_ms}

  # D-219: the keys are fetched only for a document that passed, from its own host, and the
  # decision is kept no longer than either answer allows.
  defp with_keys(
         {:ok, redirect_uris, {:private_key_jwt, jwks_uri}},
         {url, on_computer, kept_ms},
         request_options
       ) do
    case fetch(jwks_uri, request_options) do
      {:ok, jwks, keys_ms} ->
        client = jwks |> usable_keys() |> keyed(url, redirect_uris, on_computer, jwks_uri)
        {client, min(kept_ms, keys_ms)}

      {:error, failure} ->
        {{:error, failure}, @failure_ms}
    end
  end

  defp with_keys({:error, reason}, {_url, _on_computer, kept_ms}, _request_options),
    do: {{:error, reason}, kept_ms}

  # D-219: a set with private or symmetric material is refused whole, as the draft says. Of the
  # others, a key is kept only when attesto builds a candidate from it alone, as the token request
  # does (`Attesto.JWS.verify_trusted/4`, there with `malformed_key: :reject_set`), for one of the
  # algorithms an assistant's assertion may name: a key that is malformed, for encryption, of
  # another type, or RSA below 2048 bits is dropped. A set with none left is refused before a person
  # consents, and a malformed key beside a good one no longer empties the set at the token request.
  defp usable_keys(jwks) do
    {_methods, presented} = Token.authentication()

    with :ok <- ClientIdMetadata.validate_public_jwks(jwks),
         [_ | _] = keys <- Enum.filter(jwks["keys"], &verifiable?(&1, presented)) do
      {:ok, %{"keys" => keys}}
    else
      _refused -> {:error, :jwks}
    end
  end

  # A key with no `alg` is tried with each algorithm an assertion's header may name, as the token
  # request tries it; a key with one is held to it. Only Ed25519 and RS256 are accepted here: the
  # token request also accepts `EdDSA`, which would keep an Ed448 key, and D-219 keeps Ed25519.
  # `Attesto.JWS` is attesto's own module, pinned with it: the tests hold this filter to the token
  # request at each upgrade.
  defp verifiable?(key, presented),
    do:
      Enum.any?(presented, fn alg ->
        JWS.verification_candidates([key],
          accepted_algs: @kept_algs,
          presented_alg: alg,
          malformed_key: :reject_set
        ) != []
      end)

  defp keyed({:ok, jwks}, url, redirect_uris, on_computer, jwks_uri),
    do: {:ok, Client.listed(url, redirect_uris, on_computer, {:private_key_jwt, jwks_uri, jwks})}

  defp keyed({:error, reason}, _url, _redirect_uris, _on_computer, _jwks_uri),
    do: {:error, reason}

  @doc """
  Checks the document fetched from `url` (D-214, D-217, D-219): what
  `Attesto.ClientIdMetadata.validate_document/2` checks, its `client_id` equal to `url` first;
  how the client proves itself, as its `token_endpoint_auth_method` says, else `none` when it
  says nothing or lists `none` among its methods, and `private_key_jwt` when it lists that and not
  `none`; and at least one
  redirect URI `https`, or `http` on `127.0.0.1` or `[::1]` when `on_computer`, with no userinfo and no fragment. Answers those redirect URIs, the others
  dropped, and `:none`, or `{:private_key_jwt, jwks_uri}` for a client that proves itself with a
  key at its `jwks_uri`, which must be `https` on `url`'s host and port 443, the one host the
  egress proxy is known to reach for it; keys in the document itself are not taken. Or why the
  whole document is refused: Attesto refuses it whole when any redirect URI has userinfo or a
  fragment (D-217).

      iex> Ehos.SignIn.AssistantClients.check("https://a.example/c", %{"client_id" => "https://a.example/c", "redirect_uris" => ["https://a.example/cb"]}, false)
      {:ok, ["https://a.example/cb"], :none}
      iex> Ehos.SignIn.AssistantClients.check("https://a.example/c", %{"client_id" => "https://a.example/c", "redirect_uris" => ["https://a.example/cb"], "token_endpoint_auth_method" => "private_key_jwt", "jwks_uri" => "https://a.example/jwks.json"}, false)
      {:ok, ["https://a.example/cb"], {:private_key_jwt, "https://a.example/jwks.json"}}
      iex> Ehos.SignIn.AssistantClients.check("https://a.example/c", %{"client_id" => "https://a.example/c", "redirect_uris" => ["https://a.example/cb"], "token_endpoint_auth_methods_supported" => ["private_key_jwt"], "jwks_uri" => "https://a.example/jwks.json"}, false)
      {:ok, ["https://a.example/cb"], {:private_key_jwt, "https://a.example/jwks.json"}}
      iex> Ehos.SignIn.AssistantClients.check("https://a.example/c", %{"client_id" => "https://a.example/c", "redirect_uris" => ["https://a.example/cb"], "token_endpoint_auth_methods_supported" => ["private_key_jwt", "none"], "jwks_uri" => "https://a.example/jwks.json"}, false)
      {:ok, ["https://a.example/cb"], :none}
      iex> Ehos.SignIn.AssistantClients.check("https://a.example/c", %{"client_id" => "https://a.example/c", "redirect_uris" => ["https://a.example/cb"], "token_endpoint_auth_method" => "private_key_jwt", "jwks_uri" => "https://b.example/jwks.json"}, false)
      {:error, :jwks_uri}
      iex> Ehos.SignIn.AssistantClients.check("https://a.example/c", %{"client_id" => "https://a.example/c", "redirect_uris" => ["http://127.0.0.1/cb"]}, false)
      {:error, :redirect_uri}
      iex> Ehos.SignIn.AssistantClients.check("https://a.example/c", %{"client_id" => "https://a.example/c", "redirect_uris" => ["http://127.0.0.1/cb"]}, true)
      {:ok, ["http://127.0.0.1/cb"], :none}
      iex> Ehos.SignIn.AssistantClients.check("https://a.example/c", %{"client_id" => "https://a.example/c", "redirect_uris" => ["http://localhost/cb", "http://127.0.0.1/cb"]}, true)
      {:ok, ["http://127.0.0.1/cb"], :none}
      iex> Ehos.SignIn.AssistantClients.check("https://a.example/c", %{"client_id" => "https://a.example/c", "redirect_uris" => ["http://[::1]/cb"]}, true)
      {:ok, ["http://[::1]/cb"], :none}
      iex> Ehos.SignIn.AssistantClients.check("https://a.example/c", %{"client_id" => "https://a.example/c", "redirect_uris" => ["https://u@a.example/cb", "https://a.example/cb"]}, false)
      {:error, :invalid_redirect_uris}
      iex> Ehos.SignIn.AssistantClients.check("https://a.example/c", %{"client_id" => "https://a.example/c", "redirect_uris" => ["https://a.example/cb#", "https://a.example/cb"]}, false)
      {:error, :invalid_redirect_uris}
      iex> Ehos.SignIn.AssistantClients.check("https://a.example/c", %{"client_id" => "https://a.example/c", "grant_types" => ["client_credentials"]}, false)
      {:error, :redirect_uri}
  """
  @spec check(String.t(), map(), boolean()) ::
          {:ok, [String.t()], :none | {:private_key_jwt, String.t()}}
          | {:error, document_refusal()}
  def check(url, document, on_computer) do
    with {:ok, metadata} <- ClientIdMetadata.validate_document(url, document),
         {:ok, auth} <- authentication(url, auth_method(metadata), metadata["jwks_uri"]),
         {:ok, redirect_uris} <- allowed_redirects(metadata["redirect_uris"], on_computer) do
      {:ok, redirect_uris, auth}
    end
  end

  # The method the document prefers, `token_endpoint_auth_method`, which ChatGPT's names; else,
  # from those it lists, `none` before `private_key_jwt`: a client that may be public stays public,
  # as before D-219, and only one that lists no other method has to prove itself with a key.
  defp auth_method(%{"token_endpoint_auth_method" => method}), do: method

  defp auth_method(metadata) do
    methods = ClientIdMetadata.auth_methods(metadata)

    cond do
      "none" in methods -> "none"
      "private_key_jwt" in methods -> "private_key_jwt"
      true -> hd(methods)
    end
  end

  defp authentication(_url, "none", _jwks_uri), do: {:ok, :none}

  defp authentication(url, "private_key_jwt", jwks_uri) when is_binary(jwks_uri) do
    if same_host?(URI.new(url), URI.new(jwks_uri)),
      do: {:ok, {:private_key_jwt, jwks_uri}},
      else: {:error, :jwks_uri}
  end

  defp authentication(_url, "private_key_jwt", _keys_in_the_document), do: {:error, :jwks_uri}
  defp authentication(_url, _method, _jwks_uri), do: {:error, :auth_method}

  # D-219: the keys' URL on the listed URL's host, as the chart names it, which is all the egress
  # proxy is known to reach; `https` on port 443, with no userinfo and no fragment.
  defp same_host?(
         {:ok, %URI{host: host}},
         {:ok, %URI{scheme: "https", host: host, port: 443, userinfo: nil, fragment: nil}}
       )
       when is_binary(host),
       do: host != ""

  defp same_host?(_url, _jwks_uri), do: false

  # Only the redirect URIs EHOS allows are kept: Claude Code's document lists `http://localhost`
  # beside `http://127.0.0.1`. A document with none left, or with none at all, which the draft
  # accepts where the grants need none, is no client a person signs in from.
  defp allowed_redirects(uris, on_computer) when is_list(uris) do
    case Enum.filter(uris, &allowed_redirect?(&1, on_computer)) do
      [] -> {:error, :redirect_uri}
      allowed -> {:ok, allowed}
    end
  end

  defp allowed_redirects(_none, _on_computer), do: {:error, :redirect_uri}

  # RFC 9700 §2.6, RFC 6749 §3.1.2: `https` anywhere; `http` only on a loopback address, only for a
  # program on the person's computer, never `localhost` (RFC 8252 §8.3); no userinfo or fragment.
  defp allowed_redirect?(uri, on_computer) do
    case URI.new(uri) do
      {:ok, %URI{userinfo: nil, fragment: nil, host: host} = parsed}
      when is_binary(host) and host != "" ->
        allowed_scheme?(parsed, on_computer)

      _other ->
        false
    end
  end

  defp allowed_scheme?(%URI{scheme: "https"}, _on_computer), do: true

  defp allowed_scheme?(%URI{scheme: "http", host: host, port: port}, true),
    do: host in @loopback_hosts and port in 1..65_535

  defp allowed_scheme?(%URI{}, _on_computer), do: false

  defp listable(url) do
    with {:ok, uri} <- document_url(url),
         :ok <- port_443(uri),
         :ok <- named_host(uri) do
      {:ok, url}
    end
  end

  # The scheme as written `https`: the queries that find an assistant's sign-ins look for a client
  # id that starts with `https://`, and a sign-in's client id equals a listed URL.
  defp document_url(url) when is_binary(url) do
    with true <- String.length(url) <= @max_url_length,
         true <- String.starts_with?(url, "https://"),
         {:ok, %URI{} = uri} <- ClientIdMetadata.validate_client_id(url) do
      {:ok, uri}
    else
      _not_a_url -> {:error, :invalid_url}
    end
  end

  defp document_url(_url), do: {:error, :invalid_url}

  defp port_443(%URI{port: 443}), do: :ok
  defp port_443(%URI{}), do: {:error, :port}

  defp named_host(%URI{host: host}),
    do: if(host in hosts(), do: :ok, else: {:error, :host_not_named})

  # A URL listed as the other kind would answer `:taken`, which does not say that the listed client
  # must be removed first; the unique index still decides a race.
  defp not_listed_as_other_kind(url, on_computer) do
    case Repo.one(from c in AssistantClient, where: c.url == ^url, select: c.on_computer) do
      listed when is_boolean(listed) and listed != on_computer -> {:error, other_kind(listed)}
      _not_listed_or_same_kind -> :ok
    end
  end

  defp other_kind(true), do: :listed_on_computer
  defp other_kind(false), do: :listed_as_web_client

  defp inserted(scope, url, on_computer) do
    %AssistantClient{url: url, on_computer: on_computer, listed_by_id: scope.person.id}
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.unique_constraint(:url, name: :assistant_clients_url_index)
    |> Repo.insert()
    |> case do
      {:ok, client} -> {:ok, client}
      {:error, %Ecto.Changeset{}} -> {:error, :taken}
    end
  end

  defp readings(clients) do
    labels = clients |> Enum.map(& &1.listed_by_id) |> Principals.labels()

    for client <- clients do
      %{
        id: client.id,
        url: client.url,
        on_computer: client.on_computer,
        listed_by: get_in(labels, [client.listed_by_id, :label]),
        listed_at: client.inserted_at
      }
    end
  end

  defp allowed(scope), do: if(allowed?(scope), do: :ok, else: {:error, :forbidden})

  defp allowed?(scope), do: Authority.allowed?(scope && scope.person, @manage, :platform)

  defp given(value) when is_binary(value), do: Audit.given(value)
  defp given(_value), do: nil
end
