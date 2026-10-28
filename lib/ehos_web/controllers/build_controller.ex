defmodule EhosWeb.BuildController do
  @moduledoc """
  An application's builds through EHOS's API (D-146), by the same functions as the console's
  (`Ehos.Builds`):

  - `POST /api/v1/applications/:name/builds` registers one, for a pipeline's credential (D-110)
    or a person holding `ehos.application.deploy` on the application. The body is
    `multipart/form-data`, in this order: a part `build`, JSON with `image` (pinned by digest)
    and `stated`; a part `bundle`, its `bundle.json`; a part `manifest`; then a part `graph` for
    each graph document, in the order `bundle.json` lists them (`EhosWeb.Plugs.DeploymentParts`,
    read once the caller is admitted). 201 with the build; 200 with the build already kept for
    the same run attempt and bundle.
  - `GET /api/v1/applications/:name/builds` lists them, newest first, with `ref` for one ref's
    and `limit` for at most so many, for someone who may read the application's promotions.

  | Status | When |
  | --- | --- |
  | 403 | The caller may not register or read builds of the application |
  | 404 | No such application |
  | 409 | `already_registered`: the run attempt registered another bundle or image |
  | 413 | A part larger than it may be (`EhosWeb.Plugs.DeploymentParts`) |
  | 422 | `invalid`: a part missing or out of its place, with the message alone; a part refused, with `reasons`; `invalid_image`: the image is not pinned by digest |
  | 429 | `too_many_calls`: more than 60 registrations in a minute on this node of the application and the ref its pipeline's run is on, or of the application by the same person; or more than 240 of the application; or another of the caller's registrations or deployments reading its parts on this node (`EhosWeb.PartsReaders`) |

  A refusal answers `{"error", "message"}`, `docs/refusals.md`'s code and its sentence. Every
  registration whose parts were read, kept or refused, is in the audit record as `build.register`,
  and so is a refusal of who may register, at most 60 a minute of one principal (D-145); a body
  refused for its form before its parts are read (413, and a 422 with no `reasons`) is not, as a
  deployment's is not; neither is a 404 nor a 429.
  """

  use EhosWeb, :controller

  alias Ehos.Builds
  alias Ehos.Builds.Build

  import EhosWeb.APIRefusal, only: [refuse: 4, refuse: 5]

  # A build's own part and its bundle's index are small: a build states at most 100 commits, and
  # the index names at most 513 files.
  @leading_bytes 262_144

  @parts [
    leading: [{"build", @leading_bytes}, {"bundle", @leading_bytes}],
    body: "build",
    manifest: Ehos.Applications.max_manifest_bytes(),
    document: Ehos.Landscape.max_document_bytes(),
    total: Ehos.Landscape.max_total_bytes(),
    most: Ehos.Landscape.max_documents()
  ]

  # D-146: who may register, and the rate of the application and ref, settled before any part is read.
  plug :admit when action == :create
  plug :multipart when action == :create
  plug EhosWeb.Plugs.DeploymentParts, @parts when action == :create

  # #1033: a registration reads its parts in one of its caller's few places, from before the caller is
  # admitted to its answer.
  @impl Plug
  def call(conn, :create), do: EhosWeb.PartsReaders.read(conn, fn -> super(conn, :create) end)
  def call(conn, action), do: super(conn, action)

  @doc false
  def create(conn, _params) do
    %{application: application, current_scope: scope} = conn.assigns

    parts = %{
      build: conn.private.ehos_leading_parts["build"],
      bundle: conn.private.ehos_leading_parts["bundle"],
      manifest: conn.private.ehos_raw_body,
      graph: Map.get(conn.private, :ehos_graph_documents, [])
    }

    case Builds.register(scope, application, parts, credential_jti: conn.assigns[:credential_jti]) do
      {:ok, build, :created} -> conn |> put_status(:created) |> json(%{build: shown(build)})
      {:ok, build, :existing} -> json(conn, %{build: shown(build)})
      {:error, refusal} -> refused(conn, refusal)
    end
  end

  @doc false
  def index(conn, %{"name" => name} = params) do
    with {:ok, limit} <- limit(params["limit"]),
         {:ok, ref} <- ref(params["ref"]),
         {:ok, builds} <- Builds.list(conn.assigns.current_scope, name, limit: limit, ref: ref) do
      json(conn, %{builds: Enum.map(builds, &shown/1)})
    else
      {:error, :invalid, detail} -> refuse(conn, :unprocessable_entity, :invalid, detail)
      {:error, refusal} -> refused(conn, refusal)
    end
  end

  defp limit(nil), do: {:ok, 50}

  defp limit(given) when is_binary(given) do
    case Integer.parse(given) do
      {limit, ""} when limit in 1..200 -> {:ok, limit}
      _other -> limit(:invalid)
    end
  end

  defp limit(_other), do: {:error, :invalid, "limit is a whole number from 1 to 200."}

  defp ref(nil), do: {:ok, nil}
  defp ref(ref) when is_binary(ref) and byte_size(ref) in 1..255, do: {:ok, ref}
  defp ref(_other), do: {:error, :invalid, "ref is a ref's name, at most 255 bytes."}

  defp admit(conn, _opts) do
    case Builds.admit(conn.assigns.current_scope, conn.path_params["name"],
           credential_jti: conn.assigns[:credential_jti]
         ) do
      {:ok, application} -> assign(conn, :application, application)
      {:error, refusal} -> conn |> refused(refusal) |> halt()
    end
  end

  # A build's body is multipart alone: the parts plug reads nothing else.
  defp multipart(conn, _opts) do
    if Map.has_key?(conn.private, :ehos_multipart),
      do: conn,
      else:
        conn
        |> refuse(
          :unprocessable_entity,
          :invalid,
          "A build's body is multipart/form-data: build, bundle, manifest, then each graph document."
        )
        |> halt()
  end

  # What the API gives of a build: GitHub's token's fields under `source`, as a deployment's
  # (D-129), apart from what was stated.
  defp shown(%Build{} = build) do
    %{
      id: build.id,
      image: build.image,
      image_digest: build.image_digest,
      manifest_digest: build.manifest_digest,
      bundle_digest: build.bundle_digest,
      # GitHub's token's alone; what a person stated stays under `stated`.
      ref: build.ref,
      source: source(build),
      stated: build.stated,
      registered_at: build.registered_at,
      registered_by: registered_by(build)
    }
  end

  defp source(%Build{run_id: nil}), do: nil

  defp source(build) do
    %{
      kind: "github_run",
      repository_id: build.repository_id,
      repository: build.repository,
      ref: build.ref,
      commit: build.commit,
      event: build.event,
      workflow: build.workflow,
      run_id: build.run_id,
      run_attempt: build.run_attempt
    }
  end

  defp registered_by(%Build{registered_by_person: %{email: email}}), do: email
  defp registered_by(_build), do: nil

  defp refused(conn, :not_found),
    do: refuse(conn, :not_found, :not_found, "No such application.")

  defp refused(conn, :forbidden),
    do:
      refuse(
        conn,
        :forbidden,
        :forbidden,
        "Registering a build takes ehos.application.deploy on the application; reading them, " <>
          "a right to deploy, register or approve anywhere in it."
      )

  # In docs/refusals.md's words, as EhosWeb.Plugs.RateLimit answers.
  defp refused(conn, {:rate_limited, retry_after_ms}) do
    seconds = div(retry_after_ms, 1000) + 1

    conn
    |> put_resp_header("retry-after", Integer.to_string(seconds))
    |> refuse(
      :too_many_requests,
      :too_many_calls,
      "Too many calls. Try again in #{seconds} seconds."
    )
  end

  defp refused(conn, :invalid_image),
    do:
      refuse(
        conn,
        :unprocessable_entity,
        :invalid_image,
        "The image is not pinned by digest: name it as <repository>@sha256:<64 hexadecimal digits>."
      )

  defp refused(conn, :already_registered),
    do:
      refuse(
        conn,
        :conflict,
        :already_registered,
        "This run attempt registered a build with another image or bundle."
      )

  defp refused(conn, reasons) when is_list(reasons),
    do:
      refuse(conn, :unprocessable_entity, :invalid, "The build is refused.", %{reasons: reasons})
end
