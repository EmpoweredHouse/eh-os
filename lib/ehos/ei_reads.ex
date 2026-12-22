defmodule Ehos.EiReads do
  @moduledoc """
  What a recipient of the `ei` role reads, decided by the governance plane at each request the
  role relays on the internal listener (D-EI). The role holds no authority of its own: it passes
  on the recipient's credential and the fingerprint of its pseudonym key, and answers what this
  module decides.

  `catalog/2` checks, in this order, and stops at the first that fails:

    1. the request: the credential, a fingerprint of 64 lowercase hex digits, and an environment
       and an application both or neither;
    2. the credential: signed by EHOS for the role's address, not expired, naming its recipient
       and the key it was issued for, both still live, so a removal stops the next read;
    3. the recipient's bound, 600 reads a minute, apart from the role's own limit;
    4. the pseudonym key: its fingerprint must be the one pinned, and the first read pins it;
    5. what is read: the catalog of the applications in force in production environments, or one
       application's export, which no application has before export documents exist.

  Every request decided after its credential is verified is recorded as `ei.read`, as the
  recipient's, refusals within D-145's bound.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Audit,
      Ehos.Credentials,
      Ehos.Deployments,
      Ehos.DomainFeed,
      Ehos.EiRecipients,
      Ehos.RateLimit,
      Ehos.Repo
    ],
    exports: [PseudonymFingerprint]

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Credentials
  alias Ehos.Deployments
  alias Ehos.DomainFeed
  alias Ehos.EiReads.PseudonymFingerprint
  alias Ehos.EiRecipients
  alias Ehos.EiRecipients.Settings
  alias Ehos.Repo

  @fingerprint ~r/\A[0-9a-f]{64}\z/
  # The role's `ItemName`: an environment's name, an application's, and a deployment's id.
  @item ~r/\A[a-z0-9]([-a-z0-9]*[a-z0-9])?\/[a-z]([-a-z0-9]{0,61}[a-z0-9])?\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/

  # D-EI: the governance plane's own bound of one recipient's reads, so a role that skips its own
  # limit cannot read faster.
  @reads_window_ms 60_000
  @reads_limit 600

  @typedoc """
  Why a read is refused:
    * `:invalid_request` — the body is not the request described above;
    * `:invalid_token` — the credential is not EHOS's for the role, has expired, or its recipient or
      key is removed or past its end;
    * `{:rate_limited, seconds}` — the recipient read past its bound; it may read again after so
      many seconds;
    * `:pseudonym_key_changed` — the role offers a pseudonym key other than the one pinned;
    * `:not_exported` — the environment is no production one, the application is not in force
      there, or it exports nothing.
  """
  @type refusal ::
          :invalid_request
          | :invalid_token
          | {:rate_limited, pos_integer()}
          | :pseudonym_key_changed
          | :not_exported
          | :unknown_item
          | :no_document
          | :rendering
          | :unavailable

  @typedoc "A recipient as the role shows it."
  @type recipient :: %{id: Ecto.UUID.t(), name: String.t(), pseudonymGeneration: pos_integer()}

  @doc """
  Decides a recipient's request for the catalog, or, naming an environment and an application,
  for that application's export, from `params` as the role sent them: `subjectToken`,
  `keyFingerprint`, and `environment` and `application`. Answers the recipient and the role's
  answer, the catalog as the role's API describes it. `opts`' `repo` is the pool it runs on, the
  internal listener's for `ei`, or the default.
  """
  @spec catalog(map(), keyword()) ::
          {:ok, %{recipient: recipient(), answer: map()}} | {:error, refusal()}
  def catalog(params, opts \\ []) when is_map(params) do
    Repo.on_pool(Keyword.get(opts, :repo), fn ->
      with {:ok, asked} <- asked(params),
           {:ok, recipient} <- recipient(asked.token) do
        decide(recipient, asked)
      end
    end)
  end

  @doc """
  Decides a recipient's request for a page of an application's domain feed in a production
  environment (`Ehos.DomainFeed.page/3`), from `params`: `subjectToken`, `keyFingerprint`,
  `environment`, `application`, `after`, an item's name or nil, and `limit`, 1 to 50. Checks as
  `catalog/2` does; the feed is `:not_exported` only when no such application is in force in such
  an environment, and an `after` it does not hold is `:unknown_item`.
  """
  @spec feed(map(), keyword()) ::
          {:ok, %{recipient: recipient(), answer: map()}} | {:error, refusal()}
  def feed(params, opts \\ []) when is_map(params), do: read(:feed, params, opts)

  @doc """
  Decides a recipient's request for the whole domain description of an application in a production
  environment (`Ehos.DomainFeed.current/2`), from `params`: `subjectToken`, `keyFingerprint`,
  `environment` and `application`. Checks as `feed/2` does; `:no_document` before the feed has an
  item, `:rendering` while it is rendered.
  """
  @spec current(map(), keyword()) ::
          {:ok, %{recipient: recipient(), answer: map()}} | {:error, refusal()}
  def current(params, opts \\ []) when is_map(params), do: read(:current, params, opts)

  defp read(kind, params, opts) do
    Repo.on_pool(Keyword.get(opts, :repo), fn ->
      with {:ok, asked} <- asked(params),
           {:ok, target} <- domain_target(kind, params),
           {:ok, recipient} <- recipient(asked.token) do
        decide(recipient, %{asked | target: target})
      end
    end)
  end

  defp domain_target(kind, %{"environment" => environment, "application" => application} = params)
       when is_binary(environment) and is_binary(application) do
    case {kind, params["after"], params["limit"]} do
      {:current, nil, nil} ->
        {:ok, {:current, environment, application}}

      {:feed, after_item, limit}
      when (is_nil(after_item) or is_binary(after_item)) and is_integer(limit) and limit in 1..50 ->
        feed_target(environment, application, after_item, limit)

      _malformed ->
        {:error, :invalid_request}
    end
  end

  defp domain_target(_kind, _params), do: {:error, :invalid_request}

  defp feed_target(environment, application, after_item, limit) do
    if is_nil(after_item) or Regex.match?(@item, after_item),
      do: {:ok, {:feed, environment, application, after_item, limit}},
      else: {:error, :invalid_request}
  end

  @doc "The fingerprint pinned of the role's pseudonym key, or nil before the role's first read."
  @spec pinned_fingerprint() :: String.t() | nil
  def pinned_fingerprint do
    Repo.one(
      from f in PseudonymFingerprint,
        order_by: [desc: f.inserted_at, desc: f.id],
        limit: 1,
        select: f.fingerprint
    )
  end

  defp asked(%{"subjectToken" => token, "keyFingerprint" => fingerprint} = params)
       when is_binary(token) and is_binary(fingerprint) do
    with true <- Regex.match?(@fingerprint, fingerprint),
         {:ok, target} <- target(params["environment"], params["application"]) do
      {:ok, %{token: token, fingerprint: fingerprint, target: target}}
    else
      _malformed -> {:error, :invalid_request}
    end
  end

  defp asked(_params), do: {:error, :invalid_request}

  defp target(nil, nil), do: {:ok, :catalog}

  defp target(environment, application) when is_binary(environment) and is_binary(application),
    do: {:ok, {environment, application}}

  defp target(_environment, _application), do: :error

  # A credential EHOS signed for the role's address, of a recipient and a key both live now.
  defp recipient(token) do
    with address when is_binary(address) <- Settings.current().address(),
         {:ok, %{"sub" => id, "client_id" => client_id, "ehos_key" => kid}} when is_binary(kid) <-
           Credentials.verify(token, address),
         true <- client_id == "recipient:" <> id do
      live(id, kid)
    else
      _not_verified -> {:error, :invalid_token}
    end
  end

  defp live(id, kid) do
    case EiRecipients.live(id, kid) do
      {:ok, recipient} -> {:ok, recipient}
      :error -> revoked(id, kid)
    end
  end

  # A credential EHOS issued, whose recipient or key was removed or ended since: recorded, so the
  # record shows a reader that goes on with a key taken from it.
  defp revoked(id, kid) do
    scope = Scope.recipient(%{id: id})

    _ =
      if Audit.recordable_refusal?(scope, "ei.read", :decision),
        do: Audit.refused(scope, "ei.read", :revoked, details: %{"kid" => kid})

    {:error, :invalid_token}
  end

  defp decide(recipient, asked) do
    Audit.decide(
      Scope.recipient(recipient),
      "ei.read",
      [details: details(asked.target)],
      fn ->
        with :ok <- within_bound(recipient),
             {:ok, pinned} <- pinned(asked.fingerprint),
             {:ok, answer} <- answer(recipient, asked.target) do
          {:ok, %{recipient: shown(recipient), answer: answer}, details: pinned}
        end
      end,
      bounded: true
    )
  end

  defp details(:catalog), do: %{"kind" => "catalog"}

  defp details({:feed, environment, application, after_item, limit}),
    do: %{
      "kind" => "feed",
      "environment" => Audit.given(environment),
      "application" => Audit.given(application),
      "after" => after_item && Audit.given(after_item),
      "limit" => limit
    }

  defp details({:current, environment, application}),
    do: %{
      "kind" => "current",
      "environment" => Audit.given(environment),
      "application" => Audit.given(application)
    }

  defp details({environment, application}),
    do: %{
      "kind" => "catalog",
      "environment" => Audit.given(environment),
      "application" => Audit.given(application)
    }

  defp within_bound(recipient) do
    case Ehos.RateLimit.current().hit(
           "ei_reads:#{recipient.id}",
           @reads_window_ms,
           @reads_limit,
           1
         ) do
      {:allow, _count} -> :ok
      {:deny, retry_after_ms} -> {:error, {:rate_limited, max(ceil(retry_after_ms / 1000), 1)}}
    end
  end

  # D-EI: the first read pins the fingerprint, under a lock so that two first reads pin one; any
  # other later is refused until an administrator pins it.
  defp pinned(fingerprint) do
    case pinned_fingerprint() do
      nil -> first_pin(fingerprint)
      pinned -> compared(pinned, fingerprint)
    end
  end

  defp first_pin(fingerprint) do
    _ =
      Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
        "ei_pseudonym_fingerprints"
      ])

    case pinned_fingerprint() do
      nil ->
        Repo.insert!(%PseudonymFingerprint{fingerprint: fingerprint})
        {:ok, %{"pinned" => fingerprint}}

      pinned ->
        compared(pinned, fingerprint)
    end
  end

  defp compared(fingerprint, fingerprint), do: {:ok, %{}}

  defp compared(_pinned, offered),
    do: {:error, :pseudonym_key_changed, details: %{"offered" => offered}}

  defp answer(recipient, :catalog) do
    in_force = Deployments.in_force_in_production()
    current = DomainFeed.current_items(Enum.map(in_force, & &1.deployment))

    applications =
      in_force
      |> Enum.chunk_by(& &1.application)
      |> Enum.map(&application(&1, current))

    {:ok, %{recipient: shown(recipient), applications: applications}}
  end

  # D-EI: the domain feed does not depend on the export: only no such application in force in such
  # an environment is `not_exported`.
  defp answer(_recipient, {:feed, environment, application, after_item, limit}) do
    with {:ok, feed} <- domain_feed(environment, application) do
      DomainFeed.page(feed, after_item, limit)
    end
  end

  defp answer(_recipient, {:current, environment, application}) do
    with {:ok, feed} <- domain_feed(environment, application) do
      DomainFeed.current(feed)
    end
  end

  # D-EI: no application exports anything before its export document exists.
  defp answer(_recipient, {_environment, _application}), do: {:error, :not_exported}

  defp domain_feed(environment, application) do
    case Deployments.in_production(environment, application) do
      nil ->
        {:error, :not_exported}

      ids ->
        {:ok, Map.merge(ids, %{environment: environment, application: application})}
    end
  end

  defp application([%{application: name} | _] = in_force, current) do
    %{name: name, label: name, environments: Enum.map(in_force, &environment(&1, current))}
  end

  defp environment(in_force, current) do
    %{
      name: in_force.environment,
      deployment: in_force.deployment,
      version: version(in_force.image),
      export: %{state: "none", reasons: []},
      views: 0,
      domain: domain(in_force, current[in_force.deployment])
    }
  end

  # D-EI: the newest item of the application's domain feed there, as the feed names it.
  defp domain(_in_force, nil), do: nil

  defp domain(in_force, deployment),
    do: %{currentItem: "#{in_force.environment}/#{in_force.application}/#{deployment}"}

  # The image as the console shows a version: its digest, cut to 12 hex digits.
  defp version(image) do
    case String.split(image, "@sha256:", parts: 2) do
      [_repository, hex] -> "sha256:" <> String.slice(hex, 0, 12)
      [image] -> image
    end
  end

  defp shown(recipient),
    do: %{
      id: recipient.id,
      name: recipient.name,
      pseudonymGeneration: recipient.pseudonym_generation
    }
end
