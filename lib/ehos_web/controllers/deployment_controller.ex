defmodule EhosWeb.DeploymentController do
  @moduledoc """
  `POST /api/v1/deployments?environment=<name>&image=<repository>@sha256:<digest>`: deploys an
  image, by digest, with its application manifest, to an environment, as the console's deploy page
  does (D-52, D-53). The body is the manifest, an `ehos.manifest/v2` or later, read as it was
  sent, as a submission's is; the caller is authenticated by `EhosWeb.Plugs.APIAuth`, and
  `Ehos.Deployments.deploy/5` authorizes, decides and records.

  With the application's graph documents, the body is `multipart/form-data`: first a part named
  `manifest`, its bytes as they are, then a part named `graph` for each domain's, contract's and
  process module's document, each read under its own limit and all of them under one limit in all,
  once the caller is authenticated (`EhosWeb.Plugs.DeploymentParts`), the parameters checked, the
  environment found, and the caller known to hold `ehos.application.deploy` somewhere that reaches
  it: until then no part is read, and a refusal of a multipart body closes the connection rather
  than read the rest. A document refused refuses the deployment, recorded, and is answered as a
  refused manifest is, with `reasons`; the deployment keeps those it read (`Ehos.Landscape`).
  After the documents, a part named `assistant` may follow, the application's assistant document
  (D-214), read under its own limit and as `Ehos.Assistants.read/2` reads it: refused, it refuses
  the deployment as a graph document does; without it, the deployment opens nothing to an
  assistant. After it, a part named `ei_export` may follow, the application's export document
  (D-EI), read under its own limit and as `Ehos.EiExport.read/2` reads it: refused, it does not
  refuse the deployment, which keeps its reasons, and the application's export from it is paused;
  a utility service's refuses the deployment. A preview does not read it.

  `POST /api/v1/deployments?environment=<name>&application=<name>&build=<id | commit | latest>`,
  with `ref=` for `latest` and `repository=<owner/name>` where builds of more than one match, and no
  body, deploys a build its application registered (`Ehos.Deployments.deploy_build/5`): 404
  `build_not_found` for none, 422 `repository_required` for builds of several repositories, and 422
  `invalid` for a body, an `image`, a stated `commit` or a stray `ref` beside it, refused before a
  part is read. Every other answer is the table's.

  | Status | When |
  | --- | --- |
  | 201 | The deployment was decided, its objects are written, and it is `activating` |
  | 403 | The caller does not hold `ehos.application.deploy` there, or `ehos.application.register` as well for a manifest that puts another authority in force or an assistant document that opens a capability hidden by a deployment there that may be in force |
  | 404 | No environment has that name, or it was removed while the deployment was decided |
  | 409 | `promotion_required`: the environment is a production one, which only a promotion reaches (`POST /api/v1/applications/:name/promotions`); or the environment cannot take it: a need it cannot bind, a database the application used there and the manifest drops, a name another application's is there, a name or a host too long, a schema another binding holds, a binding that moved meanwhile, or `no_room`, the environment's quota or limits having no room for what it asks for; or a later deployment of the application there was decided first, and this one is `superseded` |
  | 413 | The body is larger than a manifest may be (`EhosWeb.Plugs.RawBody`), or a part of a multipart body larger than a manifest, a graph document or an assistant document may be, its graph documents larger than they may be in all or, in a preview, more than a deployment may bring, or a part's headers larger than theirs (`EhosWeb.Plugs.DeploymentParts`) |
  | 422 | The environment or the image is missing, the image is not pinned by digest or is outside the prefixes the installation runs images from or, for a pipeline on `ghcr.io`, the path of its own repository (`image_not_allowed`), the manifest, a graph document or the assistant document is refused, with `reasons` as a submission's, or a multipart body does not start with its one `manifest` part, holds a part of another name or out of its place, or ends before its last part does |
  | 429 | `too_many_calls`: another of the caller's deployments, previews or build registrations reading its parts on this node (`EhosWeb.PartsReaders`), with `retry-after`, not recorded |
  | 502 | The deployment was decided, and the cluster did not take its objects: it is `failed`, with `failure` saying why |

  `POST /api/v1/deployments/preview?environment=<name>`, with the same body and no image, its
  graph documents read under their limits but neither kept nor checked, and its assistant
  document read as a deployment's, answers 200 with what deploying that manifest there would do, as the deploy page shows it before it is
  confirmed (`Ehos.Review.preview/4`), and writes nothing; `refusals` says why the deployment
  would be refused, empty when it would not. 403, refused and recorded as `deployment.preview` as
  the deploy page does, for a caller who holds `ehos.application.deploy` nowhere that reaches the
  environment, or not for that application there; 422 for a manifest EHOS refuses, with `reasons`,
  and 404 for a name no environment has, neither of them a decision recorded; 409
  `promotion_required`, recorded as `deployment.preview`, for a production environment, which only
  a promotion reaches; and 429 `too_many_calls`, not recorded, as for a deployment.

  `GET /api/v1/applications/:name/environments/:environment/deployments` answers 200 with what the
  application's page shows of the environment (`Ehos.Deployments.history_named/4`): the
  deployment in force, with its state, the addresses of its public entries, the hosts outside the
  installation it reaches through each utility service it calls there (D-175), and the deployments and
  refusals before it, newest first, each with why it failed or was refused, at most `limit` of each
  (1 to 50, 50 when not given; 422 otherwise). 403, recorded as `deployment.read`, for a caller who
  holds neither `ehos.application.deploy` nor `ehos.application.register` for the application
  there; 404 for a name that is no environment's, to someone who holds one of them for the whole
  application, or no application's, to someone who holds one at the whole platform. An allowed
  read is not recorded. `docs/deployments-api.md` describes it.

  A refusal answers `{"error", "message"}`: `docs/refusals.md`'s code, and the sentence the deploy
  page says, with `failure` where the page says "its page". A refused manifest adds its
  `reasons`; a 502 and a 409 `superseded` add the deployment, as a 201 has it.

  Every refusal is recorded, with why, but a 413, a missing parameter, a multipart body
  `EhosWeb.Plugs.DeploymentParts` refuses, a name no environment has, and a deployment of a build
  whose parameters are refused (422 `invalid`) or that has a body.
  A 502 is a decision recorded, and a deployment that failed: the Kubernetes API, which EHOS stands
  in front of, did not take what it was given. It is never a 503, which at EHOS's address is the
  edge's alone: the chart's page for a governance plane with no ready pod replaces any 503's body,
  and with it the failed deployment's id.
  """

  use EhosWeb, :controller

  alias Ehos.Applications
  alias Ehos.DeploymentIdentities.DeploymentIdentity
  alias Ehos.Deployments
  alias Ehos.DomainFeed
  alias Ehos.Environments
  alias Ehos.Review
  alias Ehos.Services.Agreements
  alias EhosWeb.DeployLive

  import EhosWeb.APIRefusal, only: [refuse: 4, refuse: 5]

  # D-123, #785: a multipart body's parts, read once the caller is authenticated; a preview reads
  # the manifest, and an assistant document right after it, and no graph document.
  @parts [
    manifest: Ehos.Applications.max_manifest_bytes(),
    document: Ehos.Landscape.max_document_bytes(),
    total: Ehos.Landscape.max_total_bytes(),
    most: Ehos.Landscape.max_documents(),
    # D-214: the application's assistant document, after the graph documents; D-EI: its export
    # document, after that.
    trailing: [
      {"assistant", Ehos.Assistants.max_bytes()},
      {"ei_export", Ehos.EiExport.max_bytes()}
    ]
  ]

  # #786: the parameters, the environment, and whether the caller may deploy anywhere that reaches
  # it, settled before the parts are read; the action deploys to the environment found here.
  plug :target when action in [:create, :preview]
  plug EhosWeb.Plugs.DeploymentParts, @parts when action == :create
  plug EhosWeb.Plugs.DeploymentParts, [{:documents, false} | @parts] when action == :preview

  # #1033: a deployment, and its preview, read their parts in one of the caller's few places, from
  # before the caller is admitted to its answer.
  @impl Plug
  def call(conn, action) when action in [:create, :preview],
    do: EhosWeb.PartsReaders.read(conn, fn -> super(conn, action) end)

  def call(conn, action), do: super(conn, action)

  @doc """
  `POST /api/v1/deployments`: deploys an image with its manifest, or a registered build, to an
  environment.
  """
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(%{assigns: %{build: {name, selector}}} = conn, _params) do
    %{environment: environment, current_scope: scope} = conn.assigns

    # D-146: the build is the files; a body beside it would be a second set.
    if conn.private.ehos_raw_body == "" do
      scope
      |> Deployments.deploy_build(environment, name, selector,
        credential_jti: conn.assigns[:credential_jti]
      )
      |> respond(conn, environment)
    else
      refuse(
        conn,
        :unprocessable_entity,
        :invalid,
        "A deployment of a build has no body: the build holds its manifest and graph documents."
      )
    end
  end

  def create(conn, _params) do
    %{environment: environment, image: image, current_scope: scope} = conn.assigns

    case stated(scope, conn.query_params) do
      {:ok, stated} ->
        scope
        |> Deployments.deploy(environment, image, conn.private.ehos_raw_body,
          credential_jti: conn.assigns[:credential_jti],
          stated: stated,
          documents: Map.get(conn.private, :ehos_graph_documents, []),
          assistant: Map.get(conn.private, :ehos_trailing_parts, %{})["assistant"],
          ei_export: Map.get(conn.private, :ehos_trailing_parts, %{})["ei_export"]
        )
        |> respond(conn, environment)

      {:error, status, code, message} ->
        refuse(conn, status, code, message)
    end
  end

  @doc """
  `POST /api/v1/deployments/preview`: what deploying the manifest to the environment would do,
  written nowhere.
  """
  @spec preview(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def preview(conn, _params) do
    %{environment: environment, current_scope: scope} = conn.assigns

    assistant = Map.get(conn.private, :ehos_trailing_parts, %{})["assistant"]

    case Review.preview(scope, environment, conn.private.ehos_raw_body, assistant: assistant) do
      {:ok, preview} -> json(conn, previewed(preview))
      {:error, reasons} when is_list(reasons) -> refuse_manifest(conn, reasons)
      {:error, :forbidden} -> respond({:error, :forbidden}, conn, environment)
      # D-105: production is reached only by promotion, which its preview says first.
      {:error, :promotion_required} -> respond({:error, :promotion_required}, conn, environment)
    end
  end

  @doc """
  `GET /api/v1/applications/:name/environments/:environment/deployments`: the deployment in force
  there and those before it.
  """
  @spec history(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def history(conn, %{"name" => name, "environment" => environment} = params) do
    case history_limit(params["limit"]) do
      {:ok, limit} -> read_history(conn, name, environment, limit)
      {:error, detail} -> refuse(conn, :unprocessable_entity, :invalid, detail)
    end
  end

  # As the audit record's pages are bounded: a whole number, at most what the page shows.
  defp history_limit(nil), do: {:ok, Deployments.history_limit()}

  defp history_limit(given) when is_binary(given) do
    case Integer.parse(given) do
      {limit, ""} when limit >= 1 -> at_most(limit, Deployments.history_limit())
      _other -> history_limit(:invalid)
    end
  end

  defp history_limit(_other),
    do: {:error, "limit is a whole number from 1 to #{Deployments.history_limit()}."}

  defp at_most(limit, most) when limit <= most, do: {:ok, limit}
  defp at_most(_limit, _most), do: history_limit(:invalid)

  defp read_history(conn, name, environment, limit) do
    case Deployments.history_named(conn.assigns.current_scope, name, environment, limit: limit) do
      {:ok, history} ->
        feed = domain_feed([history.in_force | history.before], name, environment)

        json(conn, %{
          application: name,
          environment: environment,
          in_force: history.in_force && past(history.in_force, feed),
          addresses: history.addresses,
          # D-175: the hosts outside it reaches through each utility service it calls there.
          services_hosts: services_hosts(history.in_force, environment),
          before: Enum.map(history.before, &past(&1, feed))
        })

      # The page never refuses it: it shows the tab only to whoever may read it.
      {:error, :forbidden} ->
        refuse(
          conn,
          :forbidden,
          :forbidden,
          "You cannot read the deployments of #{name} in #{environment}. Ask a person who " <>
            "manages role bindings for a role that grants ehos.application.deploy or " <>
            "ehos.application.register there."
        )

      {:error, :not_found} ->
        refuse(
          conn,
          :not_found,
          :not_found,
          "EHOS has no application #{name}, or no environment #{environment}. Check the names."
        )
    end
  end

  # The utility services the deployment in force asks for, each with the hosts its own version in
  # force there names; a service that names none is not listed.
  defp services_hosts(%{deployment: %{spec: %{"services" => [_ | _] = names}}}, environment_name) do
    case Environments.get_environment_by_name(environment_name) do
      nil -> []
      environment -> Agreements.hosts_through(environment, Enum.filter(names, &is_binary/1))
    end
  end

  defp services_hosts(_in_force, _environment_name), do: []

  # A deployment or a refusal as the application page lists it (`t:Ehos.Deployments.past/0`).
  # D-EI: what the domain feed made of each deployment activated in a production environment, and
  # the item it wrote, named as the `ei` role names it.
  defp domain_feed(pasts, name, environment) do
    ids = for %{kind: :deployment, deployment: deployment} <- pasts, do: deployment.id

    Map.new(DomainFeed.states(ids), fn {id, state} ->
      item = if state.outcome == "item", do: "#{environment}/#{name}/#{id}"
      {id, Map.put(state, :item, item)}
    end)
  end

  defp past(%{kind: :deployment, deployment: deployment, by: by, at: at} = past, feed) do
    %{
      kind: :deployment,
      id: deployment.id,
      state: deployment.state,
      image: deployment.image,
      manifest_digest: deployment.manifest_digest,
      source: deployment.source,
      build: deployment.build_id,
      failure: deployment.failure,
      # D-EI: what it lets out, or why EHOS refused its export document, as its build says.
      ei_export: Ehos.EiExport.shown(deployment),
      # #802: the promotion that brought it to production, and the deployment decided next.
      promotion: deployment.promotion && deployment.promotion.id,
      next: next(past[:next]),
      # Null for a deployment that did not become active in a production environment.
      domain_feed: feed[deployment.id],
      by: by,
      at: at
    }
  end

  defp past(%{kind: :refused} = refused, _feed),
    do: Map.take(refused, [:kind, :id, :image, :digest, :by, :why, :at])

  defp next(nil), do: nil

  defp next(next) do
    %{
      id: next.id,
      state: next.state,
      at: next.at,
      changed:
        Enum.map(next.changes, fn
          {:secrets, _names} -> :secrets
          change -> change
        end),
      secrets:
        Enum.find_value(next.changes, [], fn
          {:secrets, names} -> names
          _ -> nil
        end)
    }
  end

  # Nothing was decided, so not "EHOS refused the deployment": the manifest is, before it is.
  defp refuse_manifest(conn, reasons),
    do:
      refuse(
        conn,
        :unprocessable_entity,
        :invalid,
        "The manifest is refused: #{Enum.join(reasons, "; ")}.",
        %{
          reasons: reasons
        }
      )

  defp preview_parameters(%{"environment" => name}) when is_binary(name), do: {:ok, name}

  defp preview_parameters(_params),
    do:
      {:error, :unprocessable_entity, :invalid,
       "A deployment's preview needs the parameter environment."}

  # The preview as the deploy page reads it (`t:Ehos.Review.preview/0`), in JSON's terms: the
  # environment by name, the diff's per-role lists as objects, as a version's review gives them,
  # and each need's binding as `bound` or `refused`. `capabilities_opened` is in the diff whenever
  # the preview was given an assistant document, an empty list included, so that a caller tells it
  # from a preview that had none; a refused one is in `refusals` (#2264).
  defp previewed(preview) do
    %{
      application: preview.application,
      known: preview.known,
      kind: preview.kind,
      environment: preview.environment.name,
      digest: preview.digest,
      authority_digest: preview.authority_digest,
      in_force: preview.in_force,
      authority: preview.authority,
      diff: preview_diff(preview),
      described: preview.described,
      register: preview.register,
      needs: Enum.map(preview.needs, &need/1),
      egress: preview.egress,
      sign_in: preview.sign_in,
      people: preview.people,
      mail: preview.mail,
      mail_in_force: preview.mail_in_force,
      compute: preview.compute,
      services: preview.services,
      services_hosts: preview.services_hosts,
      room: preview.room,
      refusals: preview.refusals
    }
  end

  defp preview_diff(%{diff: diff, assistant_read: true}),
    do: Map.put(Applications.json_diff(diff), :capabilities_opened, diff.capabilities_opened)

  defp preview_diff(%{diff: diff}), do: Applications.json_diff(diff)

  defp need(%{need: name, asks: asks, binding: binding}) do
    %{need: name, engine: asks.engine, version: asks.version}
    |> Map.merge(
      case binding do
        {:bound, resource} -> %{bound: resource}
        {:refused, reason} -> %{refused: reason}
      end
    )
  end

  defp parameters(%{"environment" => name, "image" => image})
       when is_binary(name) and is_binary(image),
       do: {:ok, name, image}

  defp parameters(_params),
    do:
      {:error, :unprocessable_entity, :invalid,
       "A deployment needs the parameters environment and image."}

  # D-129: the commit and ref a person states, in their form; a pipeline's are its token's, and
  # what it states is not taken.
  defp stated(%{deployment_identity: %{}}, _params), do: {:ok, %{}}

  defp stated(_scope, params) do
    case Deployments.stated_source(params["commit"], params["ref"]) do
      {:ok, stated} ->
        {:ok, stated}

      {:error, field, rule} ->
        {:error, :unprocessable_entity, :invalid, "The #{field} given is refused: #{rule}."}
    end
  end

  # #786: answered, and halted, before a part is read: a missing parameter (422) or a name no
  # environment has (404), not recorded, as before; a caller who holds ehos.application.deploy
  # nowhere that reaches the environment (403), recorded as the action would record it. Who may
  # deploy that application there is the action's, once the manifest names it.
  defp target(conn, _opts) do
    conn = fetch_query_params(conn)

    with {:ok, name, target, action} <- target_parameters(action_name(conn), conn.query_params),
         :ok <- no_parts_beside(conn, target),
         {:ok, environment} <- environment(conn, name),
         :ok <- may_deploy_there(conn, environment, action) do
      conn |> assign(:environment, environment) |> targeted(target)
    else
      {:error, status, code, message} -> conn |> refuse(status, code, message) |> halt()
    end
  end

  defp target_parameters(:create, %{"build" => _build} = params) do
    with {:ok, name, built} <- build_parameters(params),
         do: {:ok, name, {:build, built}, "deployment.deploy"}
  end

  defp target_parameters(:create, params) do
    with {:ok, name, image} <- parameters(params), do: {:ok, name, image, "deployment.deploy"}
  end

  defp target_parameters(:preview, params) do
    with {:ok, name} <- preview_parameters(params), do: {:ok, name, nil, "deployment.preview"}
  end

  defp targeted(conn, {:build, built}), do: conn |> assign(:build, built) |> assign(:image, nil)
  defp targeted(conn, image), do: assign(conn, :image, image)

  # A multipart body beside a build is refused before a part of it is read (#786).
  defp no_parts_beside(%{private: %{ehos_multipart: _type}}, {:build, _built}),
    do:
      {:error, :unprocessable_entity, :invalid,
       "A deployment of a build has no body: the build holds its manifest and graph documents."}

  defp no_parts_beside(_conn, _target), do: :ok

  # D-146: `build` is a build's id, a commit, or `latest` with a `ref`, of the application named,
  # each commit or ref within `repository` when one is given. A build names its own image and its
  # source, so neither an image nor a stated commit is taken beside it.
  defp build_parameters(
         %{"environment" => name, "application" => application, "build" => build} = params
       )
       when is_binary(name) and is_binary(application) and is_binary(build) do
    with :ok <- none_beside(params),
         {:ok, repository} <- repository(params["repository"]),
         {:ok, selector} <- selector(build, params["ref"], repository) do
      {:ok, name, {application, selector}}
    end
  end

  defp build_parameters(_params),
    do:
      {:error, :unprocessable_entity, :invalid,
       "A deployment of a build needs the parameters environment, application and build."}

  defp none_beside(params) do
    case Enum.filter(["image", "commit"], &Map.has_key?(params, &1)) do
      [] ->
        :ok

      given ->
        {:error, :unprocessable_entity, :invalid,
         "A deployment of a build takes no #{Enum.join(given, " or ")}: the build names its own."}
    end
  end

  defp repository(nil), do: {:ok, nil}

  defp repository(repository) do
    if DeploymentIdentity.repository_name?(repository),
      do: {:ok, repository},
      else: {:error, :unprocessable_entity, :invalid, "repository is owner/name, as on GitHub."}
  end

  # GitHub's token names a ref in full, `refs/heads/main`, and `latest` is looked up by it.
  defp selector("latest", "refs/" <> _ = ref, repository) do
    case Deployments.stated_source(nil, ref) do
      {:ok, _stated} ->
        {:ok, {:latest, ref, repository}}

      {:error, field, rule} ->
        {:error, :unprocessable_entity, :invalid, "The #{field} given is refused: #{rule}."}
    end
  end

  defp selector("latest", _none_or_short, _repository),
    do:
      {:error, :unprocessable_entity, :invalid,
       "build=latest needs the ref it is the latest of, in full, as refs/heads/main."}

  defp selector(build, ref, repository) do
    cond do
      ref != nil ->
        {:error, :unprocessable_entity, :invalid, "ref is taken with build=latest alone."}

      match?({:ok, %{commit: _}}, Deployments.stated_source(build, nil)) ->
        {:ok, {:commit, build, repository}}

      repository != nil ->
        {:error, :unprocessable_entity, :invalid,
         "repository is taken with a commit or build=latest alone: a build's id names one build."}

      match?({:ok, _id}, Ecto.UUID.cast(build)) ->
        {:ok, {:id, build}}

      true ->
        {:error, :unprocessable_entity, :invalid,
         "build is a build's id, a commit of 40 or 64 lowercase hexadecimal characters, or latest."}
    end
  end

  defp may_deploy_there(conn, environment, action) do
    case Deployments.deploys_there(conn.assigns.current_scope, environment, action) do
      :ok ->
        :ok

      {:error, :forbidden} ->
        {:error, :forbidden, :forbidden, DeployLive.refusal(:forbidden, environment.name)}
    end
  end

  # D-110: a pipeline names only its application's ephemeral environments; any other is none to it.
  defp environment(conn, name) do
    case Environments.visible_named(conn.assigns.current_scope, name) do
      nil ->
        {:error, :not_found, :not_found, "EHOS has no environment named #{name}. Check the name."}

      environment ->
        {:ok, environment}
    end
  end

  defp respond({:ok, deployment}, conn, _environment),
    do: conn |> put_status(:created) |> json(body(deployment))

  defp respond({:error, reasons}, conn, _environment) when is_list(reasons),
    do: refused(conn, :unprocessable_entity, :invalid, reasons, %{reasons: reasons})

  # The deploy page's sentences (EhosWeb.DeployLive), for the same reasons.
  defp respond({:error, :forbidden}, conn, environment),
    do: refuse(conn, :forbidden, :forbidden, DeployLive.refusal(:forbidden, environment.name))

  defp respond({:error, :not_found}, conn, environment),
    do: refuse(conn, :not_found, :not_found, DeployLive.refusal(:not_found, environment.name))

  defp respond({:error, :invalid_image}, conn, environment),
    do:
      refuse(
        conn,
        :unprocessable_entity,
        :invalid_image,
        DeployLive.refusal(:invalid_image, environment.name)
      )

  defp respond({:error, :image_not_allowed}, conn, environment),
    do:
      refuse(
        conn,
        :unprocessable_entity,
        :image_not_allowed,
        DeployLive.refusal(:image_not_allowed, environment.name)
      )

  # D-237: a pipeline's image, with the path of the repository it runs in.
  defp respond({:error, {:image_not_allowed, path}}, conn, _environment),
    do:
      refuse(
        conn,
        :unprocessable_entity,
        :image_not_allowed,
        Ehos.Images.repository_refusal(path)
      )

  defp respond({:error, {:cluster_refused, deployment}}, conn, _environment) do
    message =
      "The deployment was decided, but the cluster did not take its objects, so it failed. " <>
        "Its failure says what the cluster answered."

    refuse(conn, :bad_gateway, :cluster_refused, message, body(deployment))
  end

  defp respond({:error, {:superseded, deployment}}, conn, _environment) do
    message =
      "A later deployment of the application there was decided first, so this one was not written."

    refuse(conn, :conflict, :superseded, message, body(deployment))
  end

  # D-146: no build of that application has that id, or matches; or one an expiry removed meanwhile.
  defp respond({:error, :build_not_found}, conn, _environment),
    do: refused(conn, :not_found, :build_not_found, :build_not_found)

  defp respond({:error, :repository_required}, conn, _environment),
    do: refused(conn, :unprocessable_entity, :repository_required, :repository_required)

  # FM-29: OpenBao did not answer, and the manifest declares secrets; trying again may work.
  defp respond({:error, :secrets_unavailable}, conn, _environment),
    do: refused(conn, :service_unavailable, :secrets_unavailable, :secrets_unavailable)

  # Any other refusal is the environment's: it cannot take the deployment as it is now.
  defp respond({:error, reason}, conn, _environment) when is_atom(reason),
    do: refused(conn, :conflict, reason, reason)

  defp respond({:error, %Ecto.Changeset{} = changeset}, conn, _environment),
    do: refused(conn, :conflict, :conflict, changeset)

  # As the deploy page says a refusal the environment decided: "EHOS refused the deployment: …".
  defp refused(conn, status, code, reason, extra \\ %{}),
    do: refuse(conn, status, code, DeployLive.refusal(reason, nil), extra)

  defp body(deployment) do
    %{
      deployment: deployment.id,
      image: deployment.image,
      digest: deployment.manifest_digest,
      authority_digest: deployment.authority_digest,
      state: deployment.state,
      source: deployment.source,
      build: deployment.build_id,
      failure: deployment.failure
    }
  end
end
