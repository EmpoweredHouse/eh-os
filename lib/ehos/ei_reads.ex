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
       application's export, its views and their fields.

  `read/2` checks the same, and for a page of one view's rows that the export document in force
  exports, issues the system credential the role reads it with, 60 seconds long.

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

  # D-EI, "The catalog's `schema`": a pseudonymised leaf is a string of this form, in place of its
  # own type, format and bounds.
  @pseudonym_pattern "^p[1-9][0-9]*_[A-Za-z0-9_-]{22}$"
  @pseudonymised_away ~w(type format enum const pattern minLength maxLength minimum maximum
                         exclusiveMinimum exclusiveMaximum multipleOf x-ehos-contract-enum-labels)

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
      there, it exports nothing, or its export is paused, or the view is not one it exports.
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
           {:ok, recipient, _expires} <- recipient(asked.token) do
        decide(recipient, asked)
      end
    end)
  end

  @typedoc """
  A read of a page of a view's rows, as the role is given it: the `ei.read` row's id, the
  application's address, the system credential and its `jti`, the view's entry in the export
  document in force without the fields EHOS cannot read, the names of those, the view's format,
  and the recipient's pseudonym generation.
  """
  @type grant :: %{
          recipient: recipient(),
          read: Ecto.UUID.t(),
          address: String.t(),
          credential: String.t(),
          jti: Ecto.UUID.t(),
          entry: map(),
          dropped: [String.t()],
          format: String.t(),
          generation: pos_integer()
        }

  @doc """
  Decides a recipient's read of a page of one view's rows, from `params` as the role sent them:
  `subjectToken`, `keyFingerprint`, `kind` `rows`, `environment`, `application`, `view`, `first`,
  true when the reader sent no cursor, and on a first page the `since` the reader sent, which the
  record keeps. Answers the grant. `opts` as `catalog/2`'s.
  """
  @spec read(map(), keyword()) :: {:ok, grant()} | {:error, refusal()}
  def read(params, opts \\ []) when is_map(params) do
    Repo.on_pool(Keyword.get(opts, :repo), fn ->
      with {:ok, asked} <- asked_read(params),
           {:ok, recipient, expires} <- recipient(asked.token) do
        decide(recipient, Map.put(asked, :expires, expires))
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

  defp asked_read(
         %{
           "subjectToken" => token,
           "keyFingerprint" => fingerprint,
           "kind" => "rows",
           "environment" => environment,
           "application" => application,
           "view" => view,
           "first" => first
         } = params
       )
       when is_binary(token) and is_binary(fingerprint) and is_binary(environment) and
              is_binary(application) and is_binary(view) and is_boolean(first) do
    since = params["since"]

    if Regex.match?(@fingerprint, fingerprint) and since_allowed?(since, first),
      do:
        {:ok,
         %{
           token: token,
           fingerprint: fingerprint,
           target: {:rows, environment, application, view},
           first: first,
           since: since
         }},
      else: {:error, :invalid_request}
  end

  defp asked_read(_params), do: {:error, :invalid_request}

  # The role checks `since`'s form; it comes on a first page alone, as the cursor carries it after.
  defp since_allowed?(nil, _first), do: true
  defp since_allowed?(since, true), do: is_binary(since)
  defp since_allowed?(_since, false), do: false

  # A credential EHOS signed for the role's address, of a recipient and a key both live now, and
  # when it expires, in Unix seconds.
  defp recipient(token) do
    with address when is_binary(address) <- Settings.current().address(),
         {:ok, %{"sub" => id, "client_id" => client_id, "ehos_key" => kid, "exp" => expires}}
         when is_binary(kid) and is_integer(expires) <- Credentials.verify(token, address),
         true <- client_id == "recipient:" <> id,
         {:ok, recipient} <- live(id, kid) do
      {:ok, recipient, expires}
    else
      _not_verified_or_not_live -> {:error, :invalid_token}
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

  # The row's id is chosen here, so that a read's grant names the row that records it.
  defp decide(recipient, asked) do
    id = Ecto.UUID.generate()

    Audit.decide(
      Scope.recipient(recipient),
      "ei.read",
      [id: id, details: details(asked)],
      fn ->
        with :ok <- within_bound(recipient),
             {:ok, pinned} <- pinned(asked.fingerprint),
             {:ok, answer, entry} <- answer(recipient, asked, id) do
          {:ok, answer, Keyword.update(entry, :details, pinned, &Map.merge(&1, pinned))}
        end
      end,
      bounded: true
    )
  end

  defp details(%{target: :catalog}), do: %{"kind" => "catalog"}

  defp details(%{target: {environment, application}}),
    do: %{
      "kind" => "catalog",
      "environment" => Audit.given(environment),
      "application" => Audit.given(application)
    }

  defp details(%{target: {:rows, environment, application, view}, first: first, since: since}) do
    details = %{
      "kind" => "rows",
      "environment" => Audit.given(environment),
      "application" => Audit.given(application),
      "view" => Audit.given(view),
      "first" => first
    }

    if since, do: Map.put(details, "since", Audit.given(since)), else: details
  end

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

  defp answer(recipient, %{target: :catalog}, _id) do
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

    answer = %{recipient: shown(recipient), applications: applications}
    {:ok, %{recipient: shown(recipient), answer: answer}, []}
  end

  defp answer(recipient, %{target: {environment, application}}, _id) do
    with %{} = in_force <- Deployments.in_force_in_production(application, environment),
         {:exported, document_id} <- EiExport.export_state(in_force) do
      answer = application_export(in_force, EiExport.document(document_id))
      {:ok, %{recipient: shown(recipient), answer: answer}, scope: scope(in_force)}
    else
      _nothing_exported -> {:error, :not_exported}
    end
  end

  # D-EI: a view the export document in force exports, read with a credential that reaches its
  # export alone, for 60 seconds, never past the recipient's own.
  defp answer(recipient, %{target: {:rows, environment, application, view}} = asked, id) do
    with %{} = in_force <- Deployments.in_force_in_production(application, environment),
         {:exported, document_id} <- EiExport.export_state(in_force),
         {:ok, %{entry: entry, dropped: dropped}} <-
           EiExport.Document.entry(EiExport.document(document_id), view),
         {:ok, issued} <-
           Credentials.issue_for_recipient_read(
             recipient,
             {application, environment},
             view,
             asked.expires
           ) do
      grant = %{
        recipient: shown(recipient),
        read: id,
        address: Deployments.web_address(application, environment),
        credential: issued.token,
        jti: issued.jti,
        entry: entry,
        dropped: dropped,
        format: entry["format"],
        generation: recipient.pseudonym_generation
      }

      {:ok, grant,
       scope: scope(in_force),
       details: %{"jti" => issued.jti, "deployment" => in_force.deployment}}
    else
      {:error, :expired} -> {:error, :invalid_token}
      _not_exported -> {:error, :not_exported}
    end
  end

  defp scope(in_force), do: {:application, in_force.application_id, in_force.environment_id}

  # The role's `ApplicationExport`: each view that leaves, with its fields as EI receives them, and
  # each that does not with why: a view by its table, or its read model when it has none, and a
  # field EHOS cannot read by its view's table and its own name.
  defp application_export(in_force, document) do
    entries = EiExport.Document.entries(document)

    %{
      environment: in_force.environment,
      application: in_force.application,
      deployment: in_force.deployment,
      version: version(in_force.image),
      views: for(%{entry: %{"exportable" => true} = view} <- entries, do: exported_view(view)),
      notExported:
        for(
          %{entry: %{"exportable" => false} = view} <- entries,
          do: %{name: view["name"] || view["read_model"], reason: view["because"]}
        ) ++
          for(
            %{entry: %{"exportable" => true} = view, dropped: names} <- entries,
            name <- names,
            do: %{name: view["name"] <> "." <> name, reason: "dropped"}
          )
    }
  end

  defp exported_view(view),
    do: %{
      name: view["name"],
      label: view["label"],
      key: view["key"],
      format: view["format"],
      document: view["document"],
      title: view["title"],
      fields:
        for field <- view["fields"] do
          %{
            name: field["name"],
            label: field["label"],
            exit: field["exit"],
            schema: catalog_schema(field["schema"])
          }
        end
    }

  # "The catalog's `schema`": the document's, keyword for keyword, but a leaf that leaves as a
  # pseudonym is a string of the pseudonym's form, null where the leaf is nullable.
  defp catalog_schema(%{"x-ehos-pseudonym" => _marker} = leaf) do
    type = if nullable?(leaf["type"]), do: ["string", "null"], else: "string"

    leaf
    |> Map.drop(@pseudonymised_away)
    |> Map.merge(%{"type" => type, "pattern" => @pseudonym_pattern})
  end

  defp catalog_schema(%{} = node) do
    node
    |> within("items", &catalog_schema/1)
    |> within("properties", &Map.new(&1, fn {name, schema} -> {name, catalog_schema(schema)} end))
  end

  defp within(node, keyword, change) do
    case node do
      %{^keyword => %{} = inner} -> %{node | keyword => change.(inner)}
      _without -> node
    end
  end

  defp nullable?(types) when is_list(types), do: "null" in types
  defp nullable?(_type), do: false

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
