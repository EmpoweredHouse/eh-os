defmodule Ehos.Builds do
  @moduledoc """
  An application's builds (D-146): what its pipeline, or a person, registered of each image it
  published, before anyone deploys it.

  `admit/3` decides whether a caller may register a build of an application at all: someone
  holding `ehos.application.deploy` at the application, which a pipeline's credential holds at
  its own (D-110, the clause by which it makes an ephemeral environment), and at most
  `max_per_minute/0` registrations a minute on each node per application and ref, the ref
  GitHub's token named, or per application and person for a person's, and four times that of the
  application, past which the answer is
  `{:rate_limited, retry_after_ms}`, counted (`Ehos.Audit.Unrecorded`) and not recorded. Only
  then are the parts read.

  `register/4` takes the parts of the request, each as its bytes: `build`, JSON with `image`,
  pinned by digest, and `stated`, the fields the run or the person stated
  (`Ehos.Builds.Stated`); `bundle`, its `bundle.json`; `manifest`; `graph`, each graph
  document in the order `bundle.json` lists them; `assistant`, an application's assistant
  document, when the index names one (D-214); `ei_export`, an application's export document, when
  the index names one (D-EI); and `openapi`, a utility service's OpenAPI file, when the index names
  one (D-175). Each file is checked against the index's size and SHA-256, the index against its
  schema (`Ehos.Bundle`), the manifest as a deployment's is and for this application, the graph
  documents as `Ehos.Landscape.read/2` reads them, and the assistant document as
  `Ehos.Assistants.read/2` reads it, against the manifest, kept with the build and only an
  application's build carrying one. The export document is read as `Ehos.EiExport.read/2` reads a
  deployment's, and only an application's build carries one; one EHOS refuses does not refuse the
  build, which keeps its reasons, as `build.register`'s details do, and a deployment of the build
  pauses its export with them. The OpenAPI file is
  kept as it came, never read, and only a utility service's build may carry one; `openapi/3`
  gives it back.

  A pipeline's build takes GitHub's token's fields from the exchange that issued its credential
  (`Ehos.Builds.Source.token/2`), never from the request: the repository, by id and name,
  ref, commit, event, workflow, run and attempt. One build is kept per run attempt of a
  repository: registering it again gives the build kept when the image's and `bundle.json`'s
  digests are the same, whoever won a race to register it, and is refused as
  `:already_registered` otherwise. A person's build has no token's fields; what they state is
  shown as stated by them. Every registration admitted, kept or refused, is `build.register` in
  the audit record.

  `list/3` gives an application's builds, newest first, to someone who may read its promotions.

  A deployment names a build (`Ehos.Deployments.deploy_build/5`): `deployable/2` finds it, by its
  id, a commit or the newest of a ref, and `take/1` holds it against an expiry while the
  deployment is decided. A build a deployment names is kept for good; one none names is removed
  by `expire_due/2` after `max_age_days/0`, or past its ref's newest `max_unused_per_ref/0`.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Assistants,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Bundle,
      Ehos.Clock,
      Ehos.EiExport,
      Ehos.Images,
      Ehos.Installation,
      Ehos.Landscape,
      Ehos.RateLimit,
      Ehos.Repo,
      Ehos.Text
    ],
    exports: [Build, Expirer, Source]

  import Ecto.Query

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.{Application, Manifest}
  alias Ehos.Assistants
  alias Ehos.Audit
  alias Ehos.Audit.Unrecorded
  alias Ehos.Authority
  alias Ehos.Builds.{Build, Source, Stated}
  alias Ehos.Bundle
  alias Ehos.EiExport
  alias Ehos.Images
  alias Ehos.Installation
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
  @expire_per_page 100
  @expire_budget_ms 60_000
  @max_reasons 50
  @max_reason_length 256
  @list_limit 50
  @max_list_limit 200

  @typedoc "The parts of a registration, each as its bytes."
  @type parts :: %{
          optional(:assistant) => binary() | nil,
          optional(:ei_export) => binary() | nil,
          optional(:openapi) => binary() | nil,
          required(:build) => binary(),
          required(:bundle) => binary(),
          required(:manifest) => binary(),
          required(:graph) => [binary()]
        }

  @type refusal ::
          :not_found
          | :forbidden
          | :invalid_image
          | :image_not_allowed
          | {:image_not_allowed, String.t()}
          | :already_registered
          | [String.t(), ...]

  @doc "The most registrations taken a minute per application and ref, or person, on each node."
  @spec max_per_minute() :: pos_integer()
  def max_per_minute, do: @per_minute

  @doc """
  Whether `scope` may register a build of the application named `name`: `{:ok, application}`, or
  `:not_found`, `:forbidden`, recorded as `build.register`, or `{:rate_limited, retry_after_ms}`,
  counted and not recorded. With `credential_jti:`, the credential a pipeline called with, whose
  exchange names the ref its registrations are counted under; without it, a pipeline's are counted
  under no ref, which `register/4` refuses. Reads no part of the request.
  """
  @spec admit(Scope.t() | nil, String.t(), keyword()) ::
          {:ok, Application.t()}
          | {:error, :not_found | :forbidden | {:rate_limited, non_neg_integer()}}
  def admit(scope, name, opts \\ []) when is_binary(name) do
    with {:ok, application} <- application(name),
         :ok <- allowed(scope, application) do
      within_rate(application, bucket(scope, Keyword.get(opts, :credential_jti)))
    end
  end

  defp allowed(scope, application) do
    principal = Scope.principal(scope)

    cond do
      Authority.allowed?(principal, @deploy, {:application, application.id}) ->
        :ok

      # D-145: a caller looping on what it may not do is refused all the same, unrecorded past
      # its bound, so it cannot fill the record.
      Audit.recordable_refusal?(scope, @action, :capability) ->
        refused(scope, application, :forbidden, %{})

      true ->
        {:error, :forbidden}
    end
  end

  # Every registration admitted counts against its application and ref, its parts well formed or
  # not, so one that loops on refused ones is bounded as well: a pull request's run spends its own
  # ref's registrations, not main's (#1033). The application's together are bounded at four times
  # that, so runs on many refs do not multiply it without end, counted once its ref's admits it.
  defp within_rate(application, bucket) do
    keys = [
      {"#{@action}:#{application.id}:#{bucket}", @per_minute},
      {"#{@action}:#{application.id}", @per_minute * 4}
    ]

    case Enum.find_value(keys, &denied/1) do
      nil -> {:ok, application}
      retry_after_ms -> {:error, {:rate_limited, retry_after_ms}}
    end
  end

  defp denied({key, most}) do
    case Ehos.RateLimit.current().hit(key, @window_ms, most, 1) do
      {:allow, _count} ->
        nil

      {:deny, retry_after_ms} ->
        :ok = Unrecorded.count(key)
        retry_after_ms
    end
  end

  # A pipeline's ref as its exchange recorded it; a credential whose exchange is not found shares
  # one bucket, and register/4 refuses it. A person's registrations are counted as theirs.
  defp bucket(%Scope{deployment_identity: %{}} = scope, jti) do
    case Source.token(scope, jti) do
      %{"ref" => ref} when is_binary(ref) -> "ref:#{ref}"
      _none -> "ref:"
    end
  end

  defp bucket(scope, _jti), do: "principal:#{Scope.principal(scope).id}"

  @doc """
  Registers a build of `application`, which `admit/3` admitted `scope` for, from `parts`. With
  `credential_jti:`, the credential a pipeline called with, whose exchange names its run.

  Returns `{:ok, build, :created}`, `{:ok, build, :existing}` for a run attempt registered before
  with the same bundle, or a refusal: the reasons a part is refused for, `:invalid_image`,
  `:image_not_allowed` for an image outside the prefixes an environment runs images from
  (`Ehos.Installation.image_allowed/1`), `{:image_not_allowed, path}` for a pipeline's image on
  `ghcr.io` outside `path`, its repository's (`Ehos.Images.within_repository?/2`), each unless its
  run attempt registered it before,
  `:already_registered`, or `:forbidden` for a pipeline's
  credential whose exchange is not found.
  """
  @spec register(Scope.t(), Application.t(), parts(), keyword()) ::
          {:ok, Build.t(), :created | :existing} | {:error, refusal()}
  def register(scope, %Application{} = application, %{} = parts, opts \\ []) do
    now = Ehos.Clock.current().utc_now()
    by = if match?(%Scope{deployment_identity: %{}}, scope), do: :pipeline, else: :person

    with {:ok, image, stated} <- build_part(parts.build, by, now),
         {:ok, token} <- token(by, scope, Keyword.get(opts, :credential_jti)),
         {:ok, index} <- index(parts.bundle),
         :ok <- files(index, parts.manifest, parts.graph),
         {:ok, openapi} <- openapi_part(index, Map.get(parts, :openapi)),
         {:ok, assistant} <- assistant_part(index, Map.get(parts, :assistant)),
         {:ok, ei_export} <- ei_export_part(index, Map.get(parts, :ei_export)),
         {:ok, parsed} <- manifest(application, parts.manifest),
         :ok <- described(parsed, openapi),
         {:ok, graph} <- Landscape.read(application.name, parts.graph),
         {:ok, assistant} <- assistant(parsed, assistant),
         {:ok, ei_export} <- ei_export(parsed, ei_export) do
      build = %{
        application_id: application.id,
        image: image,
        image_digest: image |> String.split("@", parts: 2) |> List.last(),
        manifest: parts.manifest,
        manifest_digest: parsed.digest,
        bundle_digest: sha256(parts.bundle),
        openapi: openapi && openapi.bytes,
        openapi_path: openapi && openapi.path,
        graph_skipped_versions: graph.skipped,
        stated: stated,
        registered_by_id: Scope.acting_person(scope).id,
        # The application's clock, the one `stated` is checked against: no later than this.
        registered_at: now
      }

      decide(scope, application, Map.merge(build, token), graph, {assistant, ei_export})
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

  # A pipeline's build names the repository GitHub's token named; a person's is not narrowed,
  # since nothing GitHub signed names its repository.
  defp within_repository(%Scope{deployment_identity: %{}}, %{repository: repository} = build)
       when is_binary(repository) do
    path = Images.repository_path(repository)

    if Images.within_repository?(build.image, path),
      do: :ok,
      # Recorded as image_not_allowed (Audit.decide/5); the caller is answered with the path.
      else: {:error, {:image_not_allowed, path}, details: %{"allowed_repository" => path}}
  end

  defp within_repository(%Scope{deployment_identity: nil}, _build), do: :ok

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

  # D-175: the OpenAPI file the index names, sent after the graph documents, or none on either side.
  defp openapi_part(%{"openapi" => file}, bytes) when is_binary(bytes) do
    if same?(file, bytes),
      do: {:ok, %{path: file["path"], bytes: bytes}},
      else: {:error, ["openapi: is not the one bundle.json names, by its size and SHA-256"]}
  end

  defp openapi_part(%{"openapi" => file}, nil),
    do: {:error, ["openapi: bundle.json names #{file["path"]}, and none was sent"]}

  defp openapi_part(_index, nil), do: {:ok, nil}

  defp openapi_part(_index, _bytes),
    do: {:error, ["openapi: was sent, and bundle.json names no OpenAPI file"]}

  # D-EI: the export document the index names, sent after the assistant document, or none on
  # either side.
  defp ei_export_part(%{"ei_export" => file}, bytes) when is_binary(bytes) do
    if same?(file, bytes),
      do: {:ok, bytes},
      else: {:error, ["ei_export: is not the one bundle.json names, by its size and SHA-256"]}
  end

  defp ei_export_part(%{"ei_export" => file}, nil),
    do: {:error, ["ei_export: bundle.json names #{file["path"]}, and none was sent"]}

  defp ei_export_part(_index, nil), do: {:ok, nil}

  defp ei_export_part(_index, _bytes),
    do: {:error, ["ei_export: was sent, and bundle.json names no export document"]}

  # D-EI: an application's document, read as a deployment's: one EHOS refuses is kept as its
  # reasons, and refuses nothing; a utility service has no export query (D-175), so its part
  # refuses the build, as a deployment's refuses the deployment.
  defp ei_export(_parsed, nil), do: {:ok, nil}

  defp ei_export(parsed, bytes) do
    case Manifest.kind(parsed.manifest) do
      :application -> {:ok, EiExport.read(bytes, parsed.manifest.application)}
      :service -> {:error, ["export document: a utility service carries none"]}
    end
  end

  # D-214: the assistant document the index names, sent after the graph documents, or none on
  # either side.
  defp assistant_part(%{"assistant" => file}, bytes) when is_binary(bytes) do
    if same?(file, bytes),
      do: {:ok, bytes},
      else: {:error, ["assistant: is not the one bundle.json names, by its size and SHA-256"]}
  end

  defp assistant_part(%{"assistant" => file}, nil),
    do: {:error, ["assistant: bundle.json names #{file["path"]}, and none was sent"]}

  defp assistant_part(_index, nil), do: {:ok, nil}

  defp assistant_part(_index, _bytes),
    do: {:error, ["assistant: was sent, and bundle.json names no assistant document"]}

  # D-214: an application's document, read against its manifest; a utility service opens nothing
  # to an assistant.
  defp assistant(_parsed, nil), do: {:ok, nil}

  defp assistant(parsed, bytes) do
    case Manifest.kind(parsed.manifest) do
      :application ->
        Assistants.read(bytes, parsed.authority)

      :service ->
        {:error, ["assistant: a utility service's build carries no assistant document"]}
    end
  end

  # D-175: an application's description is computed from its contract; only a utility service's
  # build carries one of its own.
  defp described(_parsed, nil), do: :ok

  defp described(parsed, _openapi) do
    case Manifest.kind(parsed.manifest) do
      :service ->
        :ok

      :application ->
        {:error,
         [
           "openapi: an application's build carries no OpenAPI file; its description comes " <>
             "from its contract"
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
        same_kind(application, parsed)

      {:error, reasons} ->
        {:error, Enum.map(reasons, &"manifest: #{&1}")}
    end
  end

  # D-175: a build of a utility service is one of a name registered as a utility service.
  defp same_kind(application, parsed) do
    case Applications.same_kind(application, parsed) do
      :ok -> {:ok, parsed}
      {:error, reasons} -> {:error, Enum.map(reasons, &"manifest: #{&1}")}
    end
  end

  # D-146: one build per run attempt of a repository, whoever wins a race to register it.
  defp decide(scope, application, build, graph, documents) do
    Audit.decide(scope, @action, entry(application, build, documents), fn ->
      case image_allowed(scope, build) do
        :ok -> registered(application, build, graph, documents)
        {:error, _reason, _details} = refused -> kept_or(build, refused)
      end
    end)
    |> case do
      {:ok, {kept, created_or_existing}} -> {:ok, kept, created_or_existing}
      {:error, _refusal} = refused -> refused
    end
  end

  # D-237: the installation's prefixes, then, for a pipeline, its repository's path on ghcr.io.
  defp image_allowed(scope, build) do
    with :ok <- Installation.image_allowed(build.image),
         do: within_repository(scope, build)
  end

  defp registered(application, build, graph, {assistant, ei_export}) do
    # D-214, D-EI: kept first, since a build is written once and names them as they are; the
    # assistant document before the export document, the order a deployment keeps them in
    # (`Ehos.Deployments.Locks`).
    build =
      build
      |> Map.put(:assistant_document_id, assistant_kept(application, assistant))
      |> Map.merge(ei_export_kept(application, ei_export))

    case insert(build) do
      {:ok, kept} ->
        :ok = Landscape.keep_for_build(kept.id, application.id, graph)
        kept = Repo.preload(kept, :registered_by_person)
        {:ok, {kept, :created}, details: %{"build_id" => kept.id}}

      :exists ->
        existing(build)
    end
  end

  # D-237: an image no environment would run is refused now, not by the cluster later. A run
  # attempt that registered its build before its prefix was taken away, or before EHOS narrowed a
  # pipeline to its repository, still gets its receipt, as a retry after a lost answer does, and
  # the refusal is recorded with the run's fields.
  defp kept_or(%{run_id: run_id} = build, refused) when not is_nil(run_id) do
    if Repo.exists?(kept_query(build)), do: existing(build), else: refused
  end

  defp kept_or(_build, refused), do: refused

  defp assistant_kept(_application, nil), do: nil
  defp assistant_kept(application, kept), do: Assistants.keep(application.id, kept)

  defp ei_export_kept(application, {:ok, kept}),
    do: %{ei_export_document_id: EiExport.keep(application.id, kept), ei_export_refusal: nil}

  defp ei_export_kept(_application, {:error, reasons}),
    do: %{ei_export_document_id: nil, ei_export_refusal: reasons}

  defp ei_export_kept(_application, nil),
    do: %{ei_export_document_id: nil, ei_export_refusal: nil}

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

  defp kept_query(build) do
    from b in Build,
      where:
        b.application_id == ^build.application_id and
          b.repository_id == ^build.repository_id and b.run_id == ^build.run_id and
          b.run_attempt == ^build.run_attempt
  end

  defp existing(build) do
    kept = Repo.one!(kept_query(build))

    kept = Repo.preload(kept, :registered_by_person)

    if kept.image_digest == build.image_digest and kept.bundle_digest == build.bundle_digest,
      do: {:ok, {kept, :existing}, details: %{"build_id" => kept.id, "existing" => true}},
      else: {:error, :already_registered, details: %{"build_id" => kept.id}}
  end

  # D-EI: the reasons an export document was refused, which the build's record carries too.
  defp entry(application, build, {_assistant, ei_export}) do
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
            "run_attempt" => build[:run_attempt],
            "ei_export_refusal" => refusal(ei_export)
          },
          fn {_key, value} -> is_nil(value) end
        )
    ]
  end

  defp refusal({:error, reasons}), do: reasons
  defp refusal(_kept_or_none), do: nil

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

  @doc "The most builds `list/3` gives when asked for no `limit:`: the newest."
  @spec list_limit() :: pos_integer()
  def list_limit, do: @list_limit

  @doc """
  The application `name`'s builds, newest first, for someone who holds `ehos.application.deploy`,
  `ehos.application.register` or `ehos.release.approve` anywhere in it: with `ref:`, the builds
  whose ref GitHub's token named so, never one a person stated; at most `limit:` of them, 50
  unless asked, 200 at most. With `commits: false`, without the commits each build's run stated
  before it, as `shown/0` leaves them out. With `pull_requests: false`, none whose ref GitHub's
  token named as a pull request's. A refusal is recorded as `build.read`; an allowed read
  is not.
  """
  @spec list(Scope.t() | nil, String.t(), keyword()) ::
          {:ok, [Build.t()]} | {:error, :not_found | :forbidden}
  def list(scope, name, opts \\ []) when is_binary(name) do
    with {:ok, application} <- application(name),
         :ok <- readable(scope, application) do
      {:ok, listed(application, opts)}
    end
  end

  @doc """
  A build as a version is listed with it, for a preload: without its manifest, which only what
  deploys it reads, nor the commits its run stated before it, which only a promotion's review
  lists; with the person who registered it.
  """
  @spec shown() :: {Ecto.Query.t(), [atom()]}
  def shown do
    {without_commits(Build), [:registered_by_person]}
  end

  # The commits a run stated before its build are a promotion's review's to list, not a list's.
  defp without_commits(query),
    do: from(b in query, select_merge: %{stated: fragment("? - 'commits'", b.stated)})

  @doc """
  Whether `scope` may read `application`'s builds, as `list/3` asks: to show where they are
  listed, without reading one or recording anything.
  """
  @spec readable?(Scope.t() | nil, Application.t()) :: boolean()
  def readable?(scope, %Application{} = application), do: reads?(scope, application)

  @doc """
  The ids of those of `applications` whose builds `scope` may read, as `readable?/2` asks it of
  each, with what `scope` holds read once.
  """
  @spec readable_ids(Scope.t() | nil, [Application.t()]) :: MapSet.t(Ecto.UUID.t())
  def readable_ids(scope, applications) do
    held = held(scope)

    for application <- applications,
        Enum.any?(held, &within?(&1, application)),
        into: MapSet.new(),
        do: application.id
  end

  @doc """
  The build `id` of the application `name`, with its manifest, for a reader `list/3` admits, as
  a deployment from it is previewed: `:not_found` for none of that application's, and a refusal
  recorded as `build.read` as `list/3` records it.
  """
  @spec get(Scope.t() | nil, String.t(), String.t()) ::
          {:ok, Build.t()} | {:error, :not_found | :forbidden}
  def get(scope, name, id) when is_binary(name) and is_binary(id) do
    with {:ok, application} <- application(name),
         :ok <- readable(scope, application) do
      build_by_id(application, id)
    end
  end

  @doc """
  The OpenAPI file a utility service's build `id` carries, as it came, with the name the bundle
  gave it (D-175), for a reader `list/3` admits: `:not_found` for no such build of the application
  `name`, or one that carries none, and a refusal recorded as `build.read`.
  """
  @spec openapi(Scope.t() | nil, String.t(), String.t()) ::
          {:ok, %{path: String.t(), bytes: binary()}} | {:error, :not_found | :forbidden}
  def openapi(scope, name, id) when is_binary(name) and is_binary(id) do
    with {:ok, application} <- application(name),
         :ok <- readable(scope, application),
         {:ok, id} <- uuid(id) do
      openapi_of(application, id)
    end
  end

  defp openapi_of(application, id) do
    Repo.one(
      from b in Build,
        where: b.application_id == ^application.id and b.id == ^id and not is_nil(b.openapi_path),
        select: %{path: b.openapi_path, bytes: b.openapi}
    )
    |> case do
      nil -> {:error, :not_found}
      file -> {:ok, file}
    end
  end

  defp uuid(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> {:ok, id}
      :error -> {:error, :not_found}
    end
  end

  defp build_by_id(application, id) do
    case deployable(application, {:id, id}) do
      {:ok, build} -> {:ok, build}
      {:error, :build_not_found} -> {:error, :not_found}
    end
  end

  defp readable(scope, application) do
    cond do
      reads?(scope, application) ->
        :ok

      # D-145: a reader looping on what they may not read is refused all the same, unrecorded past
      # its bound, so the console's pages cannot fill the record.
      not Audit.recordable_refusal?(scope, "build.read", :capability) ->
        {:error, :forbidden}

      true ->
        _ =
          Audit.refused(scope, "build.read", :forbidden,
            capability: @deploy,
            scope: {:application, application.id},
            details: %{"application" => application.name}
          )

        {:error, :forbidden}
    end
  end

  @doc """
  The refs GitHub's token named for the application `name`'s builds, the newest built first, at
  most 50, for the reader `list/3` admits: what a listing filters by. A person's stated ref is none
  of them.
  """
  @spec refs(Scope.t() | nil, String.t()) ::
          {:ok, [String.t()]} | {:error, :not_found | :forbidden}
  def refs(scope, name) when is_binary(name) do
    with {:ok, application} <- application(name) do
      if reads?(scope, application) do
        {:ok,
         Repo.all(
           from b in Build,
             where: b.application_id == ^application.id and not is_nil(b.ref),
             group_by: b.ref,
             order_by: [desc: max(b.registered_at)],
             limit: @list_limit,
             select: b.ref
         )}
      else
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

    query = if Keyword.get(opts, :commits, true), do: query, else: without_commits(query)

    query =
      if Keyword.get(opts, :pull_requests, true),
        do: query,
        else: from(b in query, where: is_nil(b.ref) or not like(b.ref, "refs/pull/%"))

    case Keyword.get(opts, :ref) do
      nil ->
        Repo.all(query)

      # GitHub's token's ref alone: one a person stated is theirs, never a pipeline's.
      ref ->
        Repo.all(from b in query, where: b.ref == ^ref)
    end
  end

  @typedoc """
  How a deployment names a build (D-146): by its id; by a commit; or the newest of a ref. A commit
  and a ref are GitHub's token's, each within the repository named, or nil for any.
  """
  @type selector ::
          {:id, String.t()}
          | {:commit, String.t(), String.t() | nil}
          | {:latest, String.t(), String.t() | nil}

  @doc """
  The build of `application` that `selector` names, with its manifest, for a deployment (D-146).

  An id is looked up within the application alone. A commit or `latest` resolves only among the
  builds whose commit or ref GitHub's token named, never one a person registered or whose stated
  ref matches, to the highest run and then attempt, so an old run run again does not pass a newer
  one. A repository named by its name is the one that last registered a build under it; when the
  builds come from more than one repository and none is named, it is `:repository_required`.
  Otherwise `:build_not_found`.
  """
  @spec deployable(Application.t(), selector()) ::
          {:ok, Build.t()} | {:error, :build_not_found | :repository_required}
  def deployable(%Application{id: application_id}, {:id, id}) do
    case Ecto.UUID.cast(id) do
      {:ok, id} ->
        one(from b in Build, where: b.application_id == ^application_id and b.id == ^id)

      :error ->
        {:error, :build_not_found}
    end
  end

  def deployable(%Application{} = application, {:commit, commit, repository}),
    do: newest(application, dynamic([b], b.commit == ^commit), repository)

  def deployable(%Application{} = application, {:latest, ref, repository}),
    do: newest(application, dynamic([b], b.ref == ^ref), repository)

  defp newest(application, matching, repository) do
    query =
      from b in Build,
        where: b.application_id == ^application.id and not is_nil(b.run_id),
        where: ^matching

    newest = from b in query, order_by: [desc: b.run_id, desc: b.run_attempt], limit: 1

    case repository do
      # The repository named, by its name as GitHub's, whose case it ignores: of the repositories
      # that registered builds under it, the one that did last, so one deleted and recreated under
      # its old name is never taken for the new one.
      repository when is_binary(repository) ->
        one(from b in newest, where: b.repository_id == subquery(named(application, repository)))

      nil ->
        newest_in_sole_repository(query, newest)
    end
  end

  defp newest_in_sole_repository(query, newest) do
    case Repo.all(from b in query, distinct: true, select: b.repository_id, limit: 2) do
      [] -> {:error, :build_not_found}
      [_one] -> one(newest)
      [_one, _other] -> {:error, :repository_required}
    end
  end

  defp named(application, repository) do
    from b in Build,
      where: b.application_id == ^application.id and not is_nil(b.run_id),
      where: fragment("lower(?)", b.repository) == ^String.downcase(repository),
      order_by: [desc: b.registered_at, desc: b.id],
      limit: 1,
      select: b.repository_id
  end

  defp one(query) do
    case Repo.one(from b in query, select_merge: %{manifest: b.manifest}) do
      %Build{} = build -> {:ok, Repo.preload(build, :registered_by_person)}
      nil -> {:error, :build_not_found}
    end
  end

  @doc """
  Takes the build `id` for the deployment being decided in this transaction, before anything keeps
  the application's documents, and asks whether it is still there (D-146): `:ok`, or
  `:build_not_found` for one an expiry removed meanwhile.

  The runtime role may lock no build's row, so this is the advisory lock an expiry takes, held
  until the transaction ends, and shared: deployments of one build, to several environments at
  once, do not wait for each other, and an expiry, which takes it alone, leaves a build any of
  them holds. Here it is waited for: an expiry holds it a few seconds at most, and asks again under
  it whether a deployment names the build. Taken before the documents' lock, in
  the order an expiry takes the two, so neither waits for the other in a circle.
  """
  @spec take(Ecto.UUID.t()) :: :ok | {:error, :build_not_found}
  def take(id) do
    _ =
      Repo.query!("SELECT pg_advisory_xact_lock_shared(hashtextextended($1, 0))", [
        "build:" <> id
      ])

    if Repo.exists?(from b in Build, where: b.id == ^id),
      do: :ok,
      else: {:error, :build_not_found}
  end

  @doc """
  The name a deployment made from `build` keeps (D-129, D-146): what GitHub's token named of its
  run, or the commit and ref the person who registered it stated, as theirs; nil when they stated
  neither. Its `registered_by_person` is loaded.
  """
  @spec source(Build.t()) :: Source.t() | nil
  def source(%Build{run_id: nil, stated: stated} = build) do
    case Map.take(stated || %{}, ["commit", "ref"]) do
      named when map_size(named) == 0 ->
        nil

      named ->
        %{
          "kind" => "stated",
          "commit" => named["commit"],
          "ref" => named["ref"],
          "stated_by" => build.registered_by_person && build.registered_by_person.email
        }
    end
  end

  def source(%Build{} = build) do
    %{
      "kind" => "github_run",
      "repository" => build.repository,
      "ref" => build.ref,
      "commit" => build.commit,
      "event" => build.event,
      "run_id" => build.run_id,
      "run_attempt" => build.run_attempt
    }
  end

  @doc """
  The builds no deployment names that are due to go, at `now` (D-146): each registered more than
  `max_age_days/0` days before, or past the newest `max_unused_per_ref/0` unused builds of its
  ref in its repository, so pushes to one ref, a pull request's, never remove another ref's. A
  person's builds, which no token named a ref of, are counted as theirs. Taken `limit` at a time,
  oldest first, each removed by `expire/2` (or `expire:`), for at most `budget_ms` milliseconds,
  or until none is due. Returns each one's result, by id.

  A build a deployment names is kept for good, and is neither listed here nor counted among its
  ref's unused builds.
  """
  @spec expire_due(DateTime.t(), keyword()) :: [{Ecto.UUID.t(), term()}]
  def expire_due(now \\ Ehos.Clock.current().utc_now(), opts \\ []) do
    limit = Keyword.get(opts, :limit, @expire_per_page)
    until = System.monotonic_time(:millisecond) + Keyword.get(opts, :budget_ms, @expire_budget_ms)
    expire = Keyword.get(opts, :expire, &expire/2)
    expire_pages(now, {limit, until, expire}, MapSet.new(), [])
  end

  # A page at a time while one was full and time is left; a build another node is removing is
  # left to it, and not asked for again in this pass.
  defp expire_pages(now, {limit, until, expire} = page_of, seen, results) do
    page = now |> due(limit + MapSet.size(seen)) |> Enum.reject(&MapSet.member?(seen, &1))
    results = results ++ for(id <- page, do: {id, expire.(id, now)})
    seen = Enum.reduce(page, seen, &MapSet.put(&2, &1))

    if length(page) >= limit and System.monotonic_time(:millisecond) < until,
      do: expire_pages(now, page_of, seen, results),
      else: results
  end

  @doc "How many days a build no deployment names is kept."
  @spec max_age_days() :: pos_integer()
  def max_age_days, do: @max_age_days

  @doc "How many unused builds of one ref are kept, the newest."
  @spec max_unused_per_ref() :: pos_integer()
  def max_unused_per_ref, do: @max_unused_per_ref

  defp cutoff(now), do: DateTime.add(now, -@max_age_days, :day)

  # Those past their age, by the index on `registered_at`; then those past their ref's newest, of
  # the refs that hold more, which a scan of the builds kept finds: at most 30 days of them, and 50
  # a ref past that.
  defp due(now, limit) do
    aged =
      Repo.all(
        from b in Build,
          where: b.registered_at < ^cutoff(now),
          where: ^unnamed(),
          order_by: [asc: b.registered_at, asc: b.id],
          limit: ^limit,
          select: {b.registered_at, b.id}
      )

    # By time and then id: a DateTime struct compares by its fields, the day before the month.
    (aged ++ beyond_newest(:token, limit) ++ beyond_newest(:person, limit))
    |> Enum.uniq()
    |> Enum.sort_by(fn {at, id} -> {DateTime.to_unix(at, :microsecond), id} end)
    |> Enum.take(limit)
    |> Enum.map(&elem(&1, 1))
  end

  # A ref's builds past its newest, of the refs that hold more, in each repository.
  defp beyond_newest(:token, limit) do
    crowded =
      from b in Build,
        where: not is_nil(b.ref),
        where: ^unnamed(),
        group_by: [b.application_id, b.repository_id, b.ref],
        having: count() > ^@max_unused_per_ref,
        select: %{application_id: b.application_id, repository_id: b.repository_id, ref: b.ref}

    from(b in Build,
      join: c in subquery(crowded),
      on:
        c.application_id == b.application_id and c.repository_id == b.repository_id and
          c.ref == b.ref,
      where: ^unnamed(),
      windows: [
        newest: [
          partition_by: [b.application_id, b.repository_id, b.ref],
          order_by: [desc: b.registered_at, desc: b.id]
        ]
      ],
      select: %{id: b.id, registered_at: b.registered_at, rank: over(row_number(), :newest)}
    )
    |> past_newest(limit)
  end

  # A person's builds past their newest, of the people who registered more.
  defp beyond_newest(:person, limit) do
    crowded =
      from b in Build,
        where: is_nil(b.ref),
        where: ^unnamed(),
        group_by: [b.application_id, b.registered_by_id],
        having: count() > ^@max_unused_per_ref,
        select: %{application_id: b.application_id, registered_by_id: b.registered_by_id}

    from(b in Build,
      join: c in subquery(crowded),
      on:
        c.application_id == b.application_id and c.registered_by_id == b.registered_by_id and
          is_nil(b.ref),
      where: ^unnamed(),
      windows: [
        newest: [
          partition_by: [b.application_id, b.registered_by_id],
          order_by: [desc: b.registered_at, desc: b.id]
        ]
      ],
      select: %{id: b.id, registered_at: b.registered_at, rank: over(row_number(), :newest)}
    )
    |> past_newest(limit)
  end

  defp past_newest(ranked, limit) do
    Repo.all(
      from r in subquery(ranked),
        where: r.rank > ^@max_unused_per_ref,
        order_by: [asc: r.registered_at, asc: r.id],
        limit: ^limit,
        select: {r.registered_at, r.id}
    )
  end

  @doc """
  Removes the build `id` because it is due (`expire_due/2`), with its graph documents nothing
  else keeps, as the governance plane's own decision, recorded as `build.expire`. A node takes a
  build only while no other node is removing it, and asks again whether it is still due: a build
  another node removes, or whose application's documents are being kept for more than five
  seconds, is `:taken`; one removed already `:not_found`; one no longer due, a deployment naming
  it meanwhile included, `:not_due`; none of them recorded, since nothing was decided.
  """
  @spec expire(Ecto.UUID.t(), DateTime.t()) ::
          {:ok, non_neg_integer()} | {:error, :taken | :not_found | :not_due}
  def expire(id, now \\ Ehos.Clock.current().utc_now()) do
    Repo.transact(fn ->
      # A deployment keeping the application's documents is waited for a few seconds at most, so
      # an expiry neither holds up the deployments queued behind it nor overruns its pass.
      _ = Repo.query!("SET LOCAL lock_timeout = '5s'")

      with :ok <- taken_here(id),
           %Build{} = build <- Repo.get(Build, id) || {:error, :not_found},
           true <- due?(build, now) || {:error, :not_due} do
        removed(build)
      end
    end)
  rescue
    error in Postgrex.Error ->
      if error.postgres[:code] == :lock_not_available,
        do: {:error, :taken},
        else: reraise(error, __STACKTRACE__)
  end

  # The runtime role may lock no build's row, so a node takes it by a lock of its own, released
  # when its transaction ends; another node holding it leaves the build to that one.
  defp taken_here(id) do
    case Repo.query!("SELECT pg_try_advisory_xact_lock(hashtextextended($1, 0))", ["build:" <> id]) do
      %{rows: [[true]]} -> :ok
      %{rows: [[false]]} -> {:error, :taken}
    end
  end

  defp removed(build) do
    {_count, links} =
      Repo.delete_all(
        from(l in "build_graph_documents",
          where: l.build_id == type(^build.id, :binary_id),
          select: type(l.graph_document_id, :binary_id)
        )
      )

    # The assistant documents' lock, then the export documents', before the build's row is
    # deleted, and before the graph documents' lock: the order a deployment and a registration
    # take them, so neither waits on the other.
    if build.assistant_document_id, do: Assistants.lock_for_removal(build.application_id)
    if build.ei_export_document_id, do: EiExport.lock_for_removal(build.application_id)

    Repo.delete!(build)

    _assistant_removed =
      Assistants.remove_unkept(build.application_id, List.wrap(build.assistant_document_id))

    _export_removed =
      EiExport.remove_unkept(build.application_id, List.wrap(build.ei_export_document_id))

    removed = Landscape.remove_unkept(build.application_id, links)

    _ =
      Audit.allowed!(Scope.governance(), "build.expire",
        scope: {:application, build.application_id},
        details: %{
          "build_id" => build.id,
          "registered_at" => DateTime.to_iso8601(build.registered_at),
          "ref" => build.ref,
          "graph_documents_removed" => removed
        }
      )

    {:ok, removed}
  end

  # Asked again inside the decision: named by no deployment, and still past its age or still past
  # its ref's newest unused builds.
  defp due?(build, now) do
    Repo.exists?(from b in Build, where: b.id == ^build.id, where: ^unnamed()) and
      (DateTime.compare(build.registered_at, cutoff(now)) == :lt or
         Repo.aggregate(newer(build), :count) >= @max_unused_per_ref)
  end

  # D-146: a build a deployment names is kept for good, and is not one of its ref's unused builds.
  defp unnamed,
    do:
      dynamic(
        [b],
        fragment("NOT EXISTS (SELECT 1 FROM deployments AS d WHERE d.build_id = ?)", b.id)
      )

  defp newer(%Build{ref: nil} = build) do
    from b in Build,
      where:
        b.application_id == ^build.application_id and is_nil(b.ref) and
          b.registered_by_id == ^build.registered_by_id,
      where: ^newer_than(build),
      where: ^unnamed()
  end

  defp newer(build) do
    from b in Build,
      where:
        b.application_id == ^build.application_id and b.ref == ^build.ref and
          b.repository_id == ^build.repository_id,
      where: ^newer_than(build),
      where: ^unnamed()
  end

  defp newer_than(build) do
    dynamic(
      [b],
      b.registered_at > ^build.registered_at or
        (b.registered_at == ^build.registered_at and b.id > ^build.id)
    )
  end

  # As an application's promotions are read (D-105): holding one of these anywhere in it.
  # Each capability asked in turn, stopping at the first that reads the application's builds.
  defp reads?(%Scope{person: %{} = principal}, application) do
    Enum.any?([@deploy, @register, @approve], fn capability ->
      principal |> Authority.scopes(capability) |> Enum.any?(&within?(&1, application))
    end)
  end

  defp reads?(_scope, _application), do: false

  # Where `scope`'s person holds a capability that reads builds, for many applications at once.
  defp held(%Scope{person: %{} = principal}),
    do: Enum.flat_map([@deploy, @register, @approve], &Authority.scopes(principal, &1))

  defp held(_scope), do: []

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
