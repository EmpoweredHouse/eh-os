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
    3. the recipient's bound, 600 reads a minute on each node, apart from the role's own limit;
    4. the pseudonym key: its fingerprint must be the one pinned, and the first read pins it
       (`Ehos.EiReads.PseudonymKey`);
    5. what is read: the catalog of the applications whose deployment in force in a production
       environment brought an export document, each with its export there, or one application's
       export, its views and their fields.

  `exports/1` is the same export as a person who manages the recipients reads it, in the console and
  through EHOS's API: also of an application that exports nothing, and with EHOS's reasons for a
  document it refused.

  `read/2` checks the same, and for a page of one view's rows that the export document in force
  exports, issues the system credential the role reads it with, 60 seconds long. `feed/2` and
  `current/2` check the same, and give out the description of an application's business while the
  deployment in force there exports. An application whose contract marks no read model for EI
  brings no export document, so nothing of it is given out.

  Every request decided after its credential is verified is recorded as `ei.read`, as the
  recipient's, refusals within D-145's bound.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Credentials,
      Ehos.Deployments,
      Ehos.DomainFeed,
      Ehos.EiExport,
      Ehos.EiRecipients,
      Ehos.RateLimit,
      Ehos.Repo
    ],
    exports: [PseudonymFingerprint, PseudonymKey]

  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Credentials
  alias Ehos.Deployments
  alias Ehos.DomainFeed
  alias Ehos.EiExport
  alias Ehos.EiReads.PseudonymKey
  alias Ehos.EiRecipients
  alias Ehos.EiRecipients.Settings
  alias Ehos.Repo

  @fingerprint ~r/\A[0-9a-f]{64}\z/
  # The role's `ItemName`: an environment's name, an application's, and a deployment's id.
  @item ~r/\A[a-z0-9]([-a-z0-9]*[a-z0-9])?\/[a-z]([-a-z0-9]{0,61}[a-z0-9])?\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/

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
      there, it exports nothing, its export is paused, or the view is not one it exports.
  """
  @type refusal ::
          :invalid_request
          | :invalid_token
          | {:rate_limited, pos_integer()}
          | :pseudonym_key_changed
          | :not_exported
          | :not_a_document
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
           {:ok, recipient, _expires} <- recipient(asked.token) do
        decide(recipient, asked)
      end
    end)
  end

  @typedoc """
  A read of a page of a view's rows or a document view's documents, as the role is given it: the
  `ei.read` row's id, the application's address, the system credential and its `jti`, the view's
  entry in the export document in force without the fields EHOS cannot read, the names of those,
  the view's format, the recipient's pseudonym generation, and for documents the schema of the
  title field each entity a reference can show the title of (`EiExport.Document.titles/2`), by
  the entity's name.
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
          generation: pos_integer(),
          titles: %{optional(String.t()) => map()}
        }

  @doc """
  Decides a recipient's read of a page of one view's rows or of one document view's documents,
  from `params` as the role sent them: `subjectToken`, `keyFingerprint`, `kind`, `rows` or
  `documents`, `environment`, `application`, `view`, `first`, true when the reader sent no cursor,
  and on a first page of rows the `since` the reader sent, which the record keeps. Answers the
  grant. Documents of a view the export document does not mark a document view are
  `:not_a_document`. `opts` as `catalog/2`'s.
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

  @doc """
  Decides a recipient's request for a page of an application's domain feed in a production
  environment (`Ehos.DomainFeed.page/3`), from `params`: `subjectToken`, `keyFingerprint`,
  `environment`, `application`, `after`, an item's name or nil, and `limit`, 1 to 50. Checks as
  `catalog/2` does. The feed is `:not_exported` while the deployment in force there exports
  nothing, or its export is paused; once it exports, the feed gives every item, those of the
  deployments before it too. An `after` it does not hold is `:unknown_item`.
  """
  @spec feed(map(), keyword()) ::
          {:ok, %{recipient: recipient(), answer: map()}} | {:error, refusal()}
  def feed(params, opts \\ []) when is_map(params), do: domain_read(:feed, params, opts)

  @doc """
  Decides a recipient's request for the whole domain description of an application in a production
  environment (`Ehos.DomainFeed.current/2`), from `params`: `subjectToken`, `keyFingerprint`,
  `environment` and `application`. Checks as `feed/2` does; `:no_document` before the feed has an
  item, `:rendering` while it is rendered, `:unavailable` when its render failed. Waits for the
  render once the recipient is verified, within its bound and with the pinned key or the first,
  before the decision's transaction, which answers what that render came to. `opts` as
  `catalog/2`'s, and `domain_feed:`, the options of `Ehos.DomainFeed.current/2`.
  """
  @spec current(map(), keyword()) ::
          {:ok, %{recipient: recipient(), answer: map()}} | {:error, refusal()}
  def current(params, opts \\ []) when is_map(params), do: domain_read(:current, params, opts)

  defp domain_read(kind, params, opts) do
    feed_opts = Keyword.get(opts, :domain_feed, [])

    Repo.on_pool(Keyword.get(opts, :repo), fn ->
      with {:ok, asked} <- asked(params),
           {:ok, target} <- domain_target(kind, params),
           {:ok, recipient, _expires} <- recipient(asked.token) do
        bound = within_bound(recipient)
        rendered = rendered_before(target, bound, asked.fingerprint, feed_opts)
        decide(recipient, Map.merge(asked, %{target: target, bound: bound, rendered: rendered}))
      end
    end)
  end

  # D-EI: a reader of the whole description waits for its render here, before the decision opens
  # its transaction, so that no connection of the role's pool waits with it; the decision answers
  # what the render came to. The recipient is live, within its bound, and offers the pinned key or
  # the first, and the application exports, so a read the decision refuses for one of these renders
  # nothing; nothing is answered yet.
  defp rendered_before({:current, environment, application}, :ok, fingerprint, feed_opts) do
    with true <- pinned_fingerprint() in [nil, fingerprint],
         {:ok, feed} <- domain_feed(environment, application) do
      DomainFeed.current(feed, feed_opts)
    else
      _refused_by_the_decision -> {:error, :rendering}
    end
  end

  defp rendered_before(_target, _bound, _fingerprint, _feed_opts), do: nil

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

  @typedoc """
  What an application in force in a production environment lets out to every recipient: its
  `state`, as `Ehos.EiExport.shown/1` gives it, with the `reasons` of a paused one; each view that
  leaves, with the names of its fields that do; and what does not leave, a view or a field EHOS
  cannot read, with why, as the role's catalog says it.
  """
  @type export :: %{
          environment: String.t(),
          application: String.t(),
          deployment: Ecto.UUID.t(),
          version: String.t(),
          state: String.t(),
          reasons: [String.t()],
          views: [
            %{
              name: String.t(),
              label: String.t() | nil,
              document: boolean(),
              fields: [String.t()]
            }
          ],
          not_exported: [%{name: String.t(), reason: String.t()}]
        }

  @doc """
  What each application in force in a production environment lets out, for `scope`, by
  application, then environment; also one that lets out nothing, which the role's catalog does
  not name. It needs `ehos.ei_recipient.manage` at the platform, as the recipients do, and no
  Enterprise license, since it widens nothing. Only a refusal is recorded.
  """
  @spec exports(Scope.t() | nil) :: {:ok, [export()]} | {:error, :forbidden}
  def exports(scope) do
    with :ok <- may_read_exports(scope) do
      in_force = Deployments.in_force_in_production()
      documents = kept_documents(in_force)
      {:ok, Enum.map(in_force, &export_shown(&1, documents))}
    end
  end

  @doc """
  What the deployment `id` lets out, as `exports/1` gives it, with the values of each view that
  leaves, as `Ehos.EiExport.changes/3` gives them where nothing left before; `:not_found` when it
  is not in force in a production environment. One document can hold thousands of values, so they
  are read for one application at a time. Checks and records as `exports/1` does.
  """
  @spec export(Scope.t() | nil, String.t()) ::
          {:ok, export(), [EiExport.Changes.view_change()]} | {:error, :forbidden | :not_found}
  def export(scope, id) do
    with :ok <- may_read_exports(scope),
         {:ok, in_force} <- in_force(id) do
      documents = kept_documents([in_force])
      document = documents[in_force.ei_export_document_id]
      {:ok, export_shown(in_force, documents), EiExport.changes(nil, document).views}
    end
  end

  defp in_force(id) do
    case Enum.find(Deployments.in_force_in_production(), &(&1.deployment == id)) do
      nil -> {:error, :not_found}
      in_force -> {:ok, in_force}
    end
  end

  defp may_read_exports(scope) do
    if EiRecipients.manages?(scope) do
      :ok
    else
      _ =
        Audit.refused(scope, "ei_export.read", :missing_capability,
          capability: "ehos.ei_recipient.manage"
        )

      {:error, :forbidden}
    end
  end

  defp export_shown(in_force, documents) do
    shown = Map.merge(named(in_force), EiExport.shown(in_force))

    case EiExport.export_state(in_force) do
      {:exported, id} ->
        export = application_export(in_force, documents[id])

        views =
          for view <- export.views,
              do: %{
                name: view.name,
                label: view.label,
                document: view.document,
                fields: Enum.map(view.fields, & &1.name)
              }

        Map.merge(shown, %{views: views, not_exported: export.notExported})

      _nothing_leaves ->
        Map.merge(shown, %{views: [], not_exported: []})
    end
  end

  # The export documents the deployments `in_force` carry, by id.
  defp kept_documents(in_force) do
    in_force
    |> Enum.map(& &1.ei_export_document_id)
    |> Enum.reject(&is_nil/1)
    |> EiExport.documents()
  end

  @doc "The fingerprint pinned of the role's pseudonym key, or nil before the role's first read."
  @spec pinned_fingerprint() :: String.t() | nil
  defdelegate pinned_fingerprint(), to: PseudonymKey

  @doc "The role's pseudonym key by its fingerprint, for `scope` (`Ehos.EiReads.PseudonymKey.shown/1`)."
  @spec pseudonym_key(Scope.t() | nil) :: {:ok, PseudonymKey.t()} | {:error, :forbidden}
  defdelegate pseudonym_key(scope), to: PseudonymKey, as: :shown

  @doc """
  Takes, as a decision of `scope`, the role's new pseudonym key in place of the one pinned
  (`Ehos.EiReads.PseudonymKey.renew/2`).
  """
  @spec renew_pseudonym_key(Scope.t() | nil, term()) ::
          {:ok, PseudonymKey.t()} | {:error, :forbidden | :key_not_offered}
  defdelegate renew_pseudonym_key(scope, fingerprint), to: PseudonymKey, as: :renew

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
           "kind" => kind,
           "environment" => environment,
           "application" => application,
           "view" => view,
           "first" => first
         } = params
       )
       when is_binary(token) and is_binary(fingerprint) and is_binary(environment) and
              is_binary(application) and is_binary(view) and is_boolean(first) do
    since = params["since"]
    kind = read_kind(kind)

    if kind != nil and Regex.match?(@fingerprint, fingerprint) and
         since_allowed?(kind, since, first),
       do:
         {:ok,
          %{
            token: token,
            fingerprint: fingerprint,
            target: {kind, environment, application, view},
            first: first,
            since: since
          }},
       else: {:error, :invalid_request}
  end

  defp asked_read(_params), do: {:error, :invalid_request}

  defp read_kind("rows"), do: :rows
  defp read_kind("documents"), do: :documents
  defp read_kind(_other), do: nil

  # The role checks `since`'s form; it comes on a first page of rows alone, as the cursor carries
  # it after, and never with documents, which are read whole.
  defp since_allowed?(_kind, nil, _first), do: true
  defp since_allowed?(:rows, since, true), do: is_binary(since)
  defp since_allowed?(_kind, _since, _first), do: false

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
        with :ok <- counted(asked, recipient),
             {:ok, recipient, pinned} <- PseudonymKey.checked(recipient, asked.fingerprint),
             {:ok, answer, entry} <- answer(recipient, asked, id) do
          {:ok, answer, Keyword.update(entry, :details, pinned, &Map.merge(&1, pinned))}
        end
      end,
      bounded: true
    )
  end

  defp details(%{target: :catalog}), do: %{"kind" => "catalog"}

  defp details(%{target: {:feed, environment, application, after_item, limit}}),
    do: %{
      "kind" => "feed",
      "environment" => Audit.given(environment),
      "application" => Audit.given(application),
      "after" => after_item && Audit.given(after_item),
      "limit" => limit
    }

  defp details(%{target: {:current, environment, application}}),
    do: %{
      "kind" => "current",
      "environment" => Audit.given(environment),
      "application" => Audit.given(application)
    }

  defp details(%{target: {environment, application}}),
    do: %{
      "kind" => "catalog",
      "environment" => Audit.given(environment),
      "application" => Audit.given(application)
    }

  defp details(%{target: {kind, environment, application, view}, first: first, since: since}) do
    details = %{
      "kind" => Atom.to_string(kind),
      "environment" => Audit.given(environment),
      "application" => Audit.given(application),
      "view" => Audit.given(view),
      "first" => first
    }

    if since, do: Map.put(details, "since", Audit.given(since)), else: details
  end

  # A read of the domain feed counted its bound before its render, so a read past it renders
  # nothing; any other read counts it here.
  defp counted(%{bound: bound}, _recipient), do: bound
  defp counted(_asked, recipient), do: within_bound(recipient)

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

  defp answer(recipient, %{target: :catalog}, _id) do
    listed =
      Enum.reject(Deployments.in_force_in_production(), &(EiExport.export_state(&1) == :none))

    views =
      listed
      |> Enum.map(& &1.ei_export_document_id)
      |> Enum.reject(&is_nil/1)
      |> EiExport.exported_views()

    current = DomainFeed.current_items(Enum.map(listed, &{&1.application_id, &1.environment_id}))

    applications =
      listed
      |> Enum.chunk_by(& &1.application)
      |> Enum.map(&application(&1, views, current))

    answer = %{recipient: shown(recipient), applications: applications}
    {:ok, %{recipient: shown(recipient), answer: answer}, []}
  end

  defp answer(recipient, %{target: {:feed, environment, application, after_item, limit}}, _id) do
    with {:ok, feed} <- domain_feed(environment, application),
         {:ok, page} <- DomainFeed.page(feed, after_item, limit) do
      {:ok, %{recipient: shown(recipient), answer: page}, scope: scope(feed)}
    end
  end

  defp answer(recipient, %{target: {:current, environment, application}} = asked, _id) do
    with {:ok, feed} <- domain_feed(environment, application),
         {:ok, current} <- asked.rendered do
      {:ok, %{recipient: shown(recipient), answer: current}, scope: scope(feed)}
    end
  end

  defp answer(recipient, %{target: {environment, application}}, _id) do
    with {:ok, in_force, document_id} <- exported(environment, application) do
      answer = application_export(in_force, EiExport.document(document_id))
      {:ok, %{recipient: shown(recipient), answer: answer}, scope: scope(in_force)}
    end
  end

  # D-EI: a view the export document in force exports, read with a credential that reaches its
  # export alone, for 60 seconds, never past the recipient's own. A page of documents shows the
  # titles of other document views, so its credential reaches those views' exports too.
  defp answer(recipient, %{target: {kind, environment, application, view}} = asked, id) do
    with {:ok, in_force, document_id} <- exported(environment, application),
         document = EiExport.document(document_id),
         {:ok, %{entry: entry, dropped: dropped}} <- EiExport.Document.entry(document, view),
         {:ok, titles} <- titles(kind, document, entry),
         {:ok, issued} <-
           Credentials.issue_for_recipient_read(
             recipient,
             {application, environment},
             Enum.uniq([view | Enum.map(Map.values(titles), & &1.view)]),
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
        generation: recipient.pseudonym_generation,
        titles: Map.new(titles, fn {entity, title} -> {entity, title.schema} end)
      }

      {:ok, grant,
       scope: scope(in_force),
       details:
         titled(%{"jti" => issued.jti, "deployment" => in_force.deployment}, Map.values(titles))}
    else
      {:error, :expired} -> {:error, :invalid_token}
      {:error, :not_a_document} -> {:error, :not_a_document}
      _not_exported -> {:error, :not_exported}
    end
  end

  defp titles(:rows, _document, _entry), do: {:ok, %{}}

  defp titles(:documents, document, %{"document" => true} = entry),
    do: {:ok, EiExport.Document.titles(document, entry)}

  defp titles(:documents, _document, _entry), do: {:error, :not_a_document}

  # The record names the views whose titles the credential also reaches.
  defp titled(details, []), do: details

  defp titled(details, titles),
    do: Map.put(details, "titles", titles |> Enum.map(& &1.view) |> Enum.uniq() |> Enum.sort())

  defp domain_feed(environment, application) do
    with {:ok, in_force, _document_id} <- exported(environment, application) do
      {:ok, Map.take(in_force, [:application_id, :environment_id, :application, :environment])}
    end
  end

  # D-EI: the views of an application, their catalog and the description of its business leave
  # while its deployment in force exports, and stop with it. EHOS keeps an export
  # document only when a view of it leaves (`Ehos.EiExport.Document.read/2`).
  defp exported(environment, application) do
    with %{} = in_force <- Deployments.in_force_in_production(application, environment),
         {:exported, document_id} <- EiExport.export_state(in_force) do
      {:ok, in_force, document_id}
    else
      _nothing_leaves -> {:error, :not_exported}
    end
  end

  defp scope(in_force), do: {:application, in_force.application_id, in_force.environment_id}

  # The role's `ApplicationExport`: each view that leaves, with its fields as EI receives them, and
  # each that does not with why: a view by its table, or its read model when it has none, and a
  # field EHOS cannot read by its view's table and its own name.
  defp application_export(in_force, document) do
    entries = EiExport.Document.entries(document)

    Map.merge(named(in_force), %{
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
    })
  end

  defp named(in_force),
    do: %{
      environment: in_force.environment,
      application: in_force.application,
      deployment: in_force.deployment,
      version: version(in_force.image)
    }

  defp exported_view(view),
    do: %{
      name: view["name"],
      label: view["label"],
      key: view["key"],
      format: view["format"],
      document: view["document"],
      title: view["title"],
      date: view["date"],
      medium: view["medium"],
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

  defp application([%{application: name} | _] = in_force, views, current) do
    %{
      name: name,
      label: name,
      environments: Enum.map(in_force, &environment(&1, views, current))
    }
  end

  defp environment(in_force, views, current) do
    Map.merge(
      %{
        name: in_force.environment,
        deployment: in_force.deployment,
        version: version(in_force.image)
      },
      export(EiExport.export_state(in_force), in_force, views, current)
    )
  end

  # The export there, how many views leave, and the newest item of the domain feed: of the document
  # the deployment in force carries, and no view and no item while it is paused.
  defp export({:exported, id}, in_force, views, current),
    do: %{
      export: %{state: "exported", reasons: []},
      views: views[id],
      domain: domain(in_force, current[{in_force.application_id, in_force.environment_id}])
    }

  # EHOS's own reasons quote the document it refused, with names that no contract let leave, so a
  # recipient reads only that it was refused. `Ehos.EiExport.shown/1` gives them inside.
  defp export({:paused, _reasons}, _in_force, _views, _current),
    do: %{export: %{state: "paused", reasons: ["refused"]}, views: 0, domain: nil}

  # The item as the feed names it.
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
