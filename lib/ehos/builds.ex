defmodule Ehos.Builds do
  @moduledoc """
  An application's builds (D-146): what its pipeline, or a person, registered of each image it
  published, before anyone deploys it.

  `admit/2` decides whether a caller may register a build of an application at all: someone
  holding `ehos.application.deploy` at the application, which a pipeline's credential holds at
  its own (D-110, the clause by which it makes an ephemeral environment), and at most
  `max_per_minute/0` registrations a minute per application on each node, past which the
  answer is `{:rate_limited, retry_after_ms}`, counted (`Ehos.Audit.Unrecorded`) and not
  recorded. Only then are the parts read.

  `register/4` takes the parts of the request, each as its bytes: `build`, JSON with `image`,
  pinned by digest, and `stated`, the fields the run or the person stated
  (`Ehos.Builds.Stated`); `bundle`, its `bundle.json`; `manifest`; and `graph`, each graph
  document in the order `bundle.json` lists them. Each file is checked against the index's size
  and SHA-256, the index against its schema (`Ehos.Bundle`), the manifest as a deployment's is
  and for this application, and the graph documents as `Ehos.Landscape.read/2` reads them.

  A pipeline's build takes GitHub's token's fields from the exchange that issued its credential
  (`Ehos.Deployments.Source.token/2`), never from the request: the repository, by id and name,
  ref, commit, event, workflow, run and attempt. One build is kept per run attempt of a
  repository: registering it again gives the build kept when the image's and `bundle.json`'s
  digests are the same, whoever won a race to register it, and is refused as
  `:already_registered` otherwise. A person's build has no token's fields; what they state is
  shown as stated by them. Every registration admitted, kept or refused, is `build.register` in
  the audit record.

  `list/3` gives an application's builds, newest first, to someone who may read its promotions.
  """

  import Ecto.Query

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.{Application, Manifest}
  alias Ehos.Audit
  alias Ehos.Audit.Unrecorded
  alias Ehos.Authority
  alias Ehos.Builds.{Build, Stated}
  alias Ehos.Bundle
  alias Ehos.Deployments.Source
  alias Ehos.Landscape
  alias Ehos.Repo

  @deploy "ehos.application.deploy"
  @register "ehos.application.register"
  @approve "ehos.release.approve"
  @action "build.register"
  @per_minute 60
  @window_ms 60_000
  @max_age_days 30
  @max_unused_per_ref 50
  @expire_per_pass 100
  @max_reasons 50
  @max_reason_length 256
  @list_limit 50
  @max_list_limit 200

  @typedoc "The parts of a registration, each as its bytes."
  @type parts :: %{
          build: binary(),
          bundle: binary(),
          manifest: binary(),
          graph: [binary()]
        }

  @type refusal ::
          :not_found
          | :forbidden
          | :invalid_image
          | :already_registered
          | [String.t(), ...]

  @doc "The most registrations taken a minute per application, on each node."
  @spec max_per_minute() :: pos_integer()
  def max_per_minute, do: @per_minute

  @doc """
  Whether `scope` may register a build of the application named `name`: `{:ok, application}`, or
  `:not_found`, `:forbidden`, recorded as `build.register`, or `{:rate_limited, retry_after_ms}`,
  counted and not recorded. Reads no part of the request.
  """
  @spec admit(Scope.t() | nil, String.t()) ::
          {:ok, Application.t()}
          | {:error, :not_found | :forbidden | {:rate_limited, non_neg_integer()}}
  def admit(scope, name) when is_binary(name) do
    with {:ok, application} <- application(name),
         :ok <- allowed(scope, application) do
      within_rate(application)
    end
  end

  defp allowed(scope, application) do
    principal = Scope.principal(scope)

    cond do
      Authority.allowed?(principal, @deploy, {:application, application.id}) ->
        :ok

      # D-145: a caller looping on what it may not do is refused all the same, unrecorded past
      # its bound, so it cannot fill the record.
      Audit.recordable?(["#{@action}_refused:principal:#{principal && principal.id}"]) ->
        refused(scope, application, :forbidden, %{})

      true ->
        {:error, :forbidden}
    end
  end

  # Every registration admitted counts against its application, its parts well formed or not, so
  # one that loops on refused ones is bounded as well.
  defp within_rate(application) do
    key = "#{@action}:#{application.id}"

    case Ehos.RateLimit.hit(key, @window_ms, @per_minute) do
      {:allow, _count} ->
        {:ok, application}

      {:deny, retry_after_ms} ->
        :ok = Unrecorded.count(key)
        {:error, {:rate_limited, retry_after_ms}}
    end
  end

  @doc """
  Registers a build of `application`, which `admit/2` admitted `scope` for, from `parts`. With
  `credential_jti:`, the credential a pipeline called with, whose exchange names its run.

  Returns `{:ok, build, :created}`, `{:ok, build, :existing}` for a run attempt registered before
  with the same bundle, or a refusal: the reasons a part is refused for, `:invalid_image`,
  `:already_registered`, or `:forbidden` for a pipeline's credential whose exchange is not found.
  """
  @spec register(Scope.t(), Application.t(), parts(), keyword()) ::
          {:ok, Build.t(), :created | :existing} | {:error, refusal()}
  def register(scope, %Application{} = application, %{} = parts, opts \\ []) do
    now = DateTime.utc_now()
    by = if match?(%Scope{deployment_identity: %{}}, scope), do: :pipeline, else: :person

    with {:ok, image, stated} <- build_part(parts.build, by, now),
         {:ok, token} <- token(by, scope, Keyword.get(opts, :credential_jti)),
         {:ok, index} <- index(parts.bundle),
         :ok <- files(index, parts.manifest, parts.graph),
         {:ok, parsed} <- manifest(application, parts.manifest),
         {:ok, graph} <- Landscape.read(application.name, parts.graph) do
      build = %{
        application_id: application.id,
        image: image,
        image_digest: image |> String.split("@", parts: 2) |> List.last(),
        manifest: parts.manifest,
        manifest_digest: parsed.digest,
        bundle_digest: sha256(parts.bundle),
        graph_skipped_versions: graph.skipped,
        stated: stated,
        registered_by_id: Scope.acting_person(scope).id,
        # The application's clock, the one `stated` is checked against: no later than this.
        registered_at: now
      }

      decide(scope, application, Map.merge(build, token), graph)
    else
      {:error, refusal} -> refused(scope, application, refusal, %{})
    end
  end

  # The build's own part: its image, pinned by digest, and what was stated of it.
  defp build_part(bytes, by, now) do
    with {:ok, %{} = build} <- Jason.decode(bytes),
         [] <- Map.keys(build) -- ["image", "stated"],
         {:ok, image} <- image(build["image"]),
         {:ok, stated} <- stated(build["stated"], by, now) do
      {:ok, image, stated}
    else
      {:error, %Jason.DecodeError{}} ->
        {:error, ["build: must be JSON"]}

      {:ok, _not_a_map} ->
        {:error, ["build: must be a JSON object"]}

      [_ | _] = unknown ->
        {:error, ["build: holds #{Enum.join(Enum.sort(unknown), ", ")}, which a build does not"]}

      {:error, _refusal} = refused ->
        refused
    end
  end

  defp image(image) do
    if Ehos.Cluster.pinned?(image), do: {:ok, image}, else: {:error, :invalid_image}
  end

  defp stated(fields, by, now) do
    case Stated.read(fields, by, now) do
      {:ok, stated} ->
        {:ok, stated}

      {:error, reasons} ->
        {:error, Enum.map(reasons, fn {path, rule} -> "#{path(["stated" | path])}: #{rule}" end)}
    end
  end

  # A pipeline's fields are its exchange's (D-110), never the request's.
  defp token(:person, _scope, _jti), do: {:ok, %{}}

  defp token(:pipeline, scope, jti) do
    case Source.token(scope, jti) do
      %{} = details ->
        {:ok,
         %{
           repository_id: details["repository_id"],
           repository: details["repository"],
           ref: details["ref"],
           commit: details["sha"],
           event: details["event_name"],
           workflow: details["job_workflow_ref"],
           run_id: details["run_id"],
           run_attempt: details["run_attempt"]
         }}

      nil ->
        {:error, :forbidden}
    end
  end

  defp index(bytes) do
    with {:ok, index} <- Jason.decode(bytes),
         {:ok, index} <- Bundle.validate(index) do
      {:ok, index}
    else
      {:error, %Jason.DecodeError{}} ->
        {:error, ["bundle: must be JSON"]}

      {:error, reasons} ->
        {:error, Enum.map(reasons, &"bundle.json#{at(&1.path)}: #{&1.message}")}
    end
  end

  # Each file is the one the index names, by size and digest, in the index's order.
  defp files(%{"manifest" => manifest, "graph" => graph}, manifest_bytes, documents) do
    cond do
      not same?(manifest, manifest_bytes) ->
        {:error, ["manifest: is not the one bundle.json names, by its size and SHA-256"]}

      length(graph) != length(documents) ->
        {:error,
         [
           "graph: bundle.json names #{length(graph)} graph documents, and " <>
             "#{length(documents)} were sent"
         ]}

      true ->
        documents(graph, documents)
    end
  end

  defp documents(graph, documents) do
    case Enum.find_index(Enum.zip(graph, documents), fn {file, bytes} ->
           not same?(file, bytes)
         end) do
      nil ->
        :ok

      index ->
        {:error,
         [
           "graph document #{index + 1}: is not #{Enum.at(graph, index)["path"]}, which " <>
             "bundle.json names there, by its size and SHA-256"
         ]}
    end
  end

  defp same?(%{"bytes" => size, "sha256" => digest}, bytes),
    do: byte_size(bytes) == size and sha256(bytes) == digest

  # As a deployment reads its manifest: an `ehos.manifest/v2` or later, of this application.
  defp manifest(application, bytes) do
    case Manifest.parse(bytes) do
      {:ok, %{manifest: %Manifest{}}} ->
        {:error, ["manifest: a build needs an ehos.manifest/v2 or later"]}

      {:ok, %{manifest: %{application: name}}} when name != application.name ->
        {:error, ["manifest: is #{inspect(name)}'s, not #{application.name}'s"]}

      {:ok, parsed} ->
        {:ok, parsed}

      {:error, reasons} ->
        {:error, Enum.map(reasons, &"manifest: #{&1}")}
    end
  end

  # D-146: one build per run attempt of a repository, whoever wins a race to register it.
  defp decide(scope, application, build, graph) do
    Audit.decide(scope, @action, entry(application, build), fn ->
      case insert(build) do
        {:ok, kept} ->
          :ok = Landscape.keep_for_build(kept.id, application.id, graph)
          kept = Repo.preload(kept, :registered_by_person)
          {:ok, {kept, :created}, details: %{"build_id" => kept.id}}

        :exists ->
          existing(build)
      end
    end)
    |> case do
      {:ok, {kept, created_or_existing}} -> {:ok, kept, created_or_existing}
      {:error, _refusal} = refused -> refused
    end
  end

  defp insert(build) do
    {count, kept} =
      Repo.insert_all(Build, [Map.put(build, :id, Ecto.UUID.generate())],
        on_conflict: :nothing,
        conflict_target:
          {:unsafe_fragment,
           "(application_id, repository_id, run_id, run_attempt) WHERE run_id IS NOT NULL"},
        returning: Build.__schema__(:query_fields)
      )

    if count == 1, do: {:ok, hd(kept)}, else: :exists
  end

  defp existing(build) do
    kept =
      Repo.one!(
        from b in Build,
          where:
            b.application_id == ^build.application_id and
              b.repository_id == ^build.repository_id and b.run_id == ^build.run_id and
              b.run_attempt == ^build.run_attempt
      )

    kept = Repo.preload(kept, :registered_by_person)

    if kept.image_digest == build.image_digest and kept.bundle_digest == build.bundle_digest,
      do: {:ok, {kept, :existing}, details: %{"build_id" => kept.id, "existing" => true}},
      else: {:error, :already_registered, details: %{"build_id" => kept.id}}
  end

  defp entry(application, build) do
    [
      capability: @deploy,
      scope: {:application, application.id},
      details:
        Map.reject(
          %{
            "application" => application.name,
            "image" => build.image,
            "repository" => build[:repository],
            "ref" => build[:ref],
            "commit" => build[:commit],
            "run_id" => build[:run_id],
            "run_attempt" => build[:run_attempt]
          },
          fn {_key, value} -> is_nil(value) end
        )
    ]
  end

  # A request's reasons, as a manifest's are: at most 50, each cut, and a line for the rest.
  defp bounded_reasons(reasons) do
    reasons = Enum.map(reasons, &Ehos.Text.cut(&1, @max_reason_length))

    case Enum.split(reasons, @max_reasons) do
      {listed, []} -> listed
      {listed, rest} -> listed ++ ["and #{length(rest)} more reasons, not listed"]
    end
  end

  defp refused(scope, application, refusal, details) do
    refusal = if is_list(refusal), do: bounded_reasons(refusal), else: refusal

    entry =
      [capability: @deploy, scope: {:application, application.id}]
      |> Keyword.put(:details, Map.put(details, "application", application.name))

    _ = Audit.refused(scope, @action, refusal, entry)
    {:error, refusal}
  end

  @doc """
  The application `name`'s builds, newest first, for someone who holds `ehos.application.deploy`,
  `ehos.application.register` or `ehos.release.approve` anywhere in it: with `ref:`, the builds
  whose ref GitHub's token named so, never one a person stated; at most `limit:` of them, 50 unless asked, 200 at most. A refusal is recorded as
  `build.read`; an allowed read is not.
  """
  @spec list(Scope.t() | nil, String.t(), keyword()) ::
          {:ok, [Build.t()]} | {:error, :not_found | :forbidden}
  def list(scope, name, opts \\ []) when is_binary(name) do
    with {:ok, application} <- application(name) do
      if reads?(scope, application) do
        {:ok, listed(application, opts)}
      else
        _ =
          Audit.refused(scope, "build.read", :forbidden,
            capability: @deploy,
            scope: {:application, application.id},
            details: %{"application" => application.name}
          )

        {:error, :forbidden}
      end
    end
  end

  defp listed(application, opts) do
    limit = opts |> Keyword.get(:limit, @list_limit) |> min(@max_list_limit) |> max(1)

    query =
      from b in Build,
        where: b.application_id == ^application.id,
        order_by: [desc: b.registered_at, desc: b.id],
        limit: ^limit,
        preload: :registered_by_person

    case Keyword.get(opts, :ref) do
      nil ->
        Repo.all(query)

      # GitHub's token's ref alone: one a person stated is theirs, never a pipeline's.
      ref ->
        Repo.all(from b in query, where: b.ref == ^ref)
    end
  end

  @doc """
  The builds no deployment names that are due to go, at `now`, at most `limit` of them, oldest
  first (D-146): each registered more than `max_age_days/0` days before, or past the newest
  `max_unused_per_ref/0` unused builds of its ref, so pushes to one ref, a pull request's, never
  remove another ref's. A person's builds, which no token named a ref of, are counted as theirs.
  Each is removed by `expire/2`, as the governance plane's own decision.

  No deployment names a build until a deployment can be made from one (step 4 of builds as
  records), so every build is unused until then.
  """
  @spec expire_due(DateTime.t(), pos_integer()) :: [{Ecto.UUID.t(), term()}]
  def expire_due(now \\ DateTime.utc_now(), limit \\ @expire_per_pass) do
    for id <- due(now, limit), do: {id, expire(id, now)}
  end

  @doc "How many days a build no deployment names is kept."
  @spec max_age_days() :: pos_integer()
  def max_age_days, do: @max_age_days

  @doc "How many unused builds of one ref are kept, the newest."
  @spec max_unused_per_ref() :: pos_integer()
  def max_unused_per_ref, do: @max_unused_per_ref

  defp due(now, limit) do
    cutoff = DateTime.add(now, -@max_age_days, :day)

    ranked =
      from b in Build,
        select: %{
          id: b.id,
          registered_at: b.registered_at,
          rank:
            over(row_number(),
              partition_by: [
                b.application_id,
                fragment("coalesce(?, 'person:' || ?::text)", b.ref, b.registered_by_id)
              ],
              order_by: [desc: b.registered_at, desc: b.id]
            )
        }

    Repo.all(
      from r in subquery(ranked),
        where: r.registered_at < ^cutoff or r.rank > ^@max_unused_per_ref,
        order_by: [asc: r.registered_at],
        limit: ^limit,
        select: r.id
    )
  end

  @doc """
  Removes the build `id` because it is due (`expire_due/2`), with its graph documents that nothing
  else keeps, as the governance plane's own decision, recorded as `build.expire`. Its row is
  locked and asked again whether it is still due, so two nodes remove it once, and one a
  deployment came to name meanwhile is kept.
  """
  @spec expire(Ecto.UUID.t(), DateTime.t()) ::
          {:ok, non_neg_integer()} | {:error, :not_found | :not_due}
  def expire(id, now \\ DateTime.utc_now()) do
    Audit.decide(Scope.governance(), "build.expire", [details: %{"build_id" => id}], fn ->
      with %Build{} = build <-
             Repo.one(from b in Build, where: b.id == ^id, lock: "FOR UPDATE"),
           true <- id in due_of(build, now) do
        {_count, links} =
          Repo.delete_all(
            from(l in "build_graph_documents",
              where: l.build_id == type(^id, :binary_id),
              select: type(l.graph_document_id, :binary_id)
            )
          )

        Repo.delete!(build)
        removed = Landscape.remove_unkept(links)

        {:ok, removed,
         scope: {:application, build.application_id},
         details: %{
           "registered_at" => DateTime.to_iso8601(build.registered_at),
           "ref" => build.ref,
           "graph_documents_removed" => removed
         }}
      else
        nil -> {:error, :not_found}
        false -> {:error, :not_due}
      end
    end)
  end

  # Asked again under the build's lock: still due, among the builds of its own ref.
  defp due_of(build, now) do
    cutoff = DateTime.add(now, -@max_age_days, :day)

    if DateTime.compare(build.registered_at, cutoff) == :lt do
      [build.id]
    else
      newer =
        Repo.aggregate(
          from(b in Build,
            where:
              b.application_id == ^build.application_id and
                fragment("coalesce(?, 'person:' || ?::text)", b.ref, b.registered_by_id) ==
                  fragment(
                    "coalesce(?, 'person:' || ?::text)",
                    ^build.ref,
                    type(^build.registered_by_id, :binary_id)
                  ) and
                (b.registered_at > ^build.registered_at or
                   (b.registered_at == ^build.registered_at and b.id > ^build.id))
          ),
          :count
        )

      if newer >= @max_unused_per_ref, do: [build.id], else: []
    end
  end

  # As an application's promotions are read (D-105): holding one of these anywhere in it.
  defp reads?(scope, application) do
    principal = scope && scope.person

    principal != nil and
      Enum.any?([@deploy, @register, @approve], fn capability ->
        principal
        |> Authority.scopes(capability)
        |> Enum.any?(&within?(&1, application))
      end)
  end

  defp within?(:platform, _application), do: true
  defp within?({:application, id}, %Application{id: id}), do: true
  defp within?({:application, id, _environment_id}, %Application{id: id}), do: true
  defp within?(_scope, _application), do: false

  defp application(name) do
    case Applications.get_application_by_name(name) do
      %Application{} = application -> {:ok, application}
      nil -> {:error, :not_found}
    end
  end

  defp sha256(bytes), do: :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)

  defp path(path), do: Enum.map_join(path, ".", &to_string/1)

  defp at([]), do: ""
  defp at(path), do: " at #{path(path)}"
end
