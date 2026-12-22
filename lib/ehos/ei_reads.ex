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
    5. what is read: the catalog of the applications in force in production environments, each
       with its export there, from the export document its deployment in force carries, or one
       application's export, which is not read yet.

  Every request decided after its credential is verified is recorded as `ei.read`, as the
  recipient's, refusals within D-145's bound.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Audit,
      Ehos.Credentials,
      Ehos.Deployments,
      Ehos.EiExport,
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
  alias Ehos.EiExport
  alias Ehos.EiReads.PseudonymFingerprint
  alias Ehos.EiRecipients
  alias Ehos.EiRecipients.Settings
  alias Ehos.Repo

  @fingerprint ~r/\A[0-9a-f]{64}\z/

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

    documents =
      in_force
      |> Enum.map(& &1.ei_export_document_id)
      |> Enum.reject(&is_nil/1)
      |> EiExport.documents()

    applications =
      in_force
      |> Enum.chunk_by(& &1.application)
      |> Enum.map(&application(&1, documents))

    {:ok, %{recipient: shown(recipient), applications: applications}}
  end

  # D-EI: one application's export is read through ei/read, not yet here.
  defp answer(_recipient, {_environment, _application}), do: {:error, :not_exported}

  defp application([%{application: name} | _] = in_force, documents) do
    %{name: name, label: name, environments: Enum.map(in_force, &environment(&1, documents))}
  end

  defp environment(in_force, documents) do
    {export, views} = export(EiExport.export_state(in_force), documents)

    %{
      name: in_force.environment,
      deployment: in_force.deployment,
      version: version(in_force.image),
      export: export,
      views: views,
      domain: nil
    }
  end

  # The export there and how many views leave: those of the document the deployment in force
  # carries; none while it is paused, or when it brought none.
  defp export({:exported, id}, documents),
    do: {%{state: "exported", reasons: []}, EiExport.Document.exported_views(documents[id])}

  defp export({:paused, reasons}, _documents), do: {%{state: "paused", reasons: reasons}, 0}
  defp export(:none, _documents), do: {%{state: "none", reasons: []}, 0}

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
