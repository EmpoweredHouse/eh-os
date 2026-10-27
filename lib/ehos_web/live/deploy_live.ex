defmodule EhosWeb.DeployLive do
  @moduledoc """
  Deploying an application's image, by digest, with its `ehos.manifest/v2` or later, to an
  environment that is not a production one (D-52), as `POST /api/v1/deployments` does. Production
  is reached only by promoting a candidate deployed here (D-105, `EhosWeb.PromotionsLive`).

  The person chooses one of the environments their `ehos.application.deploy` reaches, but
  production, names the
  image and pastes or uploads the manifest. `Ehos.Deployments.preview/3` then shows what the
  deployment would do: the application, both digests, what its authority adds and takes away
  against the version in force, whether that also needs `ehos.application.register`, each need's
  binding, and every reason it would be refused. Only a preview with no refusals can be confirmed,
  and what is deployed is what was shown: the document and the image are kept on the server, and
  the decision is refused when another version has come into force since (`in_force:`). Every
  refusal of the decision is recorded; an allowed preview is not.

  With `?application=<name>&build=<id>`, from the application's Builds tab, it deploys that build
  (D-146): the build is shown in place of the image and the manifest, which are its own, to someone
  who may read the application's builds; the environments offered are the application's own
  ephemeral ones; the preview is of the build's manifest, and confirming deploys the build by its
  id (`Ehos.Deployments.deploy_build/5`), with the same `in_force:`.

  As on `EhosWeb.EhosYamlLive`, pasting and uploading are two forms, so that choosing a file does
  not send the pasted text with it: a message over the websocket is at most 256 KiB, and a larger
  manifest is uploaded.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: "ehos.application.deploy", scope: :anywhere

  import EhosWeb.CapabilityComponents
  import EhosWeb.SourceComponents

  alias Ehos.Applications
  alias Ehos.Applications.EhosYaml.{Compute, Mail}
  alias Ehos.Builds
  alias Ehos.Deployments

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        Deploy
        <:subtitle>
          An image, pinned by its digest, with its ehos.manifest/v2 or later, to an environment
          where you may deploy. EHOS decides all of it first and shows what would change before
          anything reaches the cluster; production is reached only by promotion.
          <.docs_link path="architecture/operation/deployment-lifecycle.md">
            A deployment and its lifecycle
          </.docs_link>
          <.docs_link path="manifest.md">The application manifest</.docs_link>
        </:subtitle>
      </.header>

      <p id="production-by-promotion" class="text-sm text-fg-secondary">
        Production is reached only by promotion: deploy a candidate to an ephemeral environment of
        its application, try it there, then promote it from the application's page (D-105).
      </p>

      <p :if={@environments == []} id="no-environments" class="text-sm">
        {if @build,
          do:
            "#{elem(@build, 0)} has no ephemeral environment you may deploy to: make one from its " <>
              "page, or ask for ehos.application.deploy in one.",
          else: "There is no environment you may deploy to."}
      </p>

      <.form
        :if={@environments != []}
        for={@form}
        id="deploy-form"
        phx-change="validate"
        phx-submit="preview"
        class="space-y-4"
      >
        <.input
          field={@form[:environment]}
          type="select"
          label="Environment"
          options={Enum.map(@environments, &{"#{&1.name} (#{&1.type})", &1.name})}
        />
        <.build :if={@build} id="deploy-build" build={elem(@build, 1)} />
        <.input
          :if={is_nil(@build)}
          field={@form[:image]}
          type="text"
          label="Image, by digest: <registry>/<repository>@sha256:<digest>"
          spellcheck="false"
          phx-debounce="blur"
          autocomplete="off"
          class="w-full input font-mono text-xs"
        />
        <.input
          :if={is_nil(@build)}
          field={@form[:manifest]}
          type="textarea"
          label="The manifest"
          rows="12"
          spellcheck="false"
          phx-debounce="blur"
          class="w-full textarea font-mono text-xs"
        />
        <%!-- The one primary action: Preview, until there is a preview to deploy. --%>
        <.button
          variant={if(is_nil(@pending), do: "primary")}
          id="preview-pasted"
          phx-disable-with="Checking..."
        >
          Preview
        </.button>
      </.form>

      <.form
        :if={@environments != [] and is_nil(@build)}
        for={@upload_form}
        id="deploy-upload"
        phx-change="validate-upload"
        phx-submit="preview-upload"
      >
        <label for={@uploads.manifest.ref} class="label">Or upload the manifest (JSON)</label>
        <.live_file_input upload={@uploads.manifest} class="file-input" />
        <%= for entry <- @uploads.manifest.entries, error <- upload_errors(@uploads.manifest, entry) do %>
          <p class="text-[13px] text-error-ink">{upload_error(error)}.</p>
        <% end %>
        <.button id="preview-uploaded" phx-disable-with="Checking...">Preview the file</.button>
      </.form>

      <section :if={@refused != []} id="deploy-refused" class="space-y-2">
        <.notice kind={:error}>
          <span :for={reason <- @refused} class="block">{reason}</span>
        </.notice>
      </section>

      <.preview :if={@pending} pending={@pending} />
    </Layouts.app>
    """
  end

  attr :pending, :map, required: true

  defp preview(assigns) do
    ~H"""
    <section id="deploy-preview" class="space-y-4">
      <h2 class="text-base font-medium tracking-[-0.012em] text-fg">
        Deploy {@pending.preview.application} to {@pending.preview.environment.name}
      </h2>

      <.notice :if={not @pending.preview.known} id="deploy-new-application">
        EHOS does not know {@pending.preview.application} yet: this deployment registers it, with
        this manifest as its first version.
      </.notice>

      <.notice :if={@pending.preview.authority == "unchanged"} id="deploy-authority-unchanged">
        This manifest grants what the version in force grants, so deploying it changes no one's
        authority in {@pending.preview.environment.name}.
      </.notice>

      <.notice
        :if={@pending.preview.register.needed and @pending.preview.register.held}
        id="deploy-register-needed"
      >
        It puts another authority in force in {@pending.preview.environment.name}, which also
        needs ehos.application.register there. You hold it.
      </.notice>

      <.notice :if={@pending.preview.described.grants_changed != []} id="deploy-grants-changed">
        These capabilities change kind or who may use them, so what everyone bound to a role that holds them in {@pending.preview.environment.name} may do changes:
        <.redescribed changes={@pending.preview.described.grants_changed} />
      </.notice>

      <p
        :if={@pending.preview.diff.grants_widened != []}
        id="deploy-grants-widened"
        class="rounded-lg border border-line-soft bg-surface-1 px-4 py-3.5 text-[13.5px] leading-relaxed text-fg-secondary"
      >
        These roles' grant rules widen in {@pending.preview.environment.name}: everyone bound to them may let more people in, through the application:
        <.grant_changes changes={@pending.preview.diff.grants_widened} verb="may grant" />
      </p>

      <p
        :if={@pending.preview.described.grantable_grown != []}
        id="deploy-grantable-grown"
        class="rounded-lg border border-line-soft bg-surface-1 px-4 py-3.5 text-[13.5px] leading-relaxed text-fg-secondary"
      >
        These roles give more in {@pending.preview.environment.name}, and rules that do not change name them: everyone bound to a role that may grant them may give more than before, through the application:
        <.grantable_changes changes={@pending.preview.described.grantable_grown} />
      </p>

      <p
        :if={@pending.preview.diff.roles_grown != []}
        id="deploy-roles-grown"
        class="rounded-lg border border-line-soft bg-surface-1 px-4 py-3.5 text-[13.5px] leading-relaxed text-fg-secondary"
      >
        Everyone bound to these roles in {@pending.preview.environment.name} gains capabilities:
        <.role_changes
          changes={@pending.preview.diff.roles_grown}
          verb="gains"
          capabilities={@pending.preview.described.capabilities}
        />
      </p>

      <.list>
        <:item title="Image">
          <span id="deploy-image" class="font-mono text-xs break-all">{@pending.image}</span>
        </:item>
        <:item title="Manifest">
          <span id="deploy-digest" class="font-mono text-xs break-all">
            {@pending.preview.digest}
          </span>
        </:item>
        <:item title="Authority">
          <span class="font-mono text-xs break-all">{@pending.preview.authority_digest}</span>
        </:item>
        <:item title="In force now">
          <span id="deploy-in-force" class="font-mono text-xs break-all">
            {@pending.preview.in_force || "none"}
          </span>
        </:item>
        <:item title="Capabilities added">
          <.capability_list
            names={@pending.preview.diff.capabilities_added}
            capabilities={@pending.preview.described.capabilities}
          />
        </:item>
        <:item title="Capabilities removed">
          <.capability_list
            names={@pending.preview.diff.capabilities_removed}
            capabilities={@pending.preview.described.capabilities}
          />
        </:item>
        <:item title="Roles added">
          <.role_list roles={@pending.preview.described.roles_added} />
        </:item>
        <:item title="Roles removed">{none_or(@pending.preview.diff.roles_removed)}</:item>
        <:item title="Labels, kinds and principals that change">
          <.redescribed changes={@pending.preview.described.redescribed} />
        </:item>
        <:item title="Roles that shrink">
          <.role_changes
            changes={@pending.preview.diff.roles_shrunk}
            verb="loses"
            capabilities={@pending.preview.described.capabilities}
          />
        </:item>
        <:item title="Grant rules that narrow">
          <.grant_changes
            changes={@pending.preview.diff.grants_narrowed}
            verb="may no longer grant"
          />
        </:item>
        <:item title="Hosts outside the installation added">
          <.host_list id="deploy-egress-added" hosts={@pending.preview.diff.egress_added} />
        </:item>
        <:item title="Hosts outside the installation removed">
          <.host_list id="deploy-egress-removed" hosts={@pending.preview.diff.egress_removed} />
        </:item>
      </.list>

      <.notice :if={@pending.preview.people} id="deploy-people">
        <%= cond do %>
          <% Map.get(@pending.preview.people, :removes) -> %>
            This deployment stops reading the company's people: the deployment in force in {@pending.preview.environment.name} asks to, and this one does not.
          <% @pending.preview.people.adds -> %>
            This deployment asks to read the company's people: {@pending.preview.application} will be
            given a key to identify itself to EHOS in {@pending.preview.environment.name}, and reads
            the people only once someone who manages people agrees there.
          <% true -> %>
            It reads the company's people, as the deployment in force there does, once someone who
            manages people agrees.
        <% end %>
      </.notice>

      <%!-- D-141: a host that is the installation's mail relay, which the approver should know. --%>
      <.notice :if={relay_hosts(@pending.preview) != []} id="deploy-mail-relay">
        {relay_said(relay_hosts(@pending.preview))} this installation's mail server. Where it admits the server by its address, {@pending.preview.application} can send through it as anyone in the company's domain, around its mail agreement and the audit record. Approve it only if that is meant; only a relay that requires a user, and no longer admits the server by its address, closes it.
      </.notice>

      <.notice :if={@pending.preview.mail || @pending.preview.mail_in_force} id="deploy-mail">
        {mail_said(@pending.preview)}
      </.notice>

      <.notice id="deploy-compute">
        {compute_said(@pending.preview)}
      </.notice>

      <section :if={@pending.preview.sign_in} id="deploy-sign-in" class="space-y-2">
        <.notice :if={@pending.preview.sign_in.adds} id="deploy-sign-in-added">
          This deployment signs people in to {@pending.preview.application} through EHOS: its
          workload becomes a client of sign-in in {@pending.preview.environment.name}.
        </.notice>

        <.table
          :if={@pending.preview.sign_in.applications != []}
          id="deploy-sign-in-applications"
          rows={@pending.preview.sign_in.applications}
          row_id={&"deploy-sign-in-app-#{&1.name}"}
        >
          <:col :let={other} label="Its pages call">
            <span class="font-mono">{other.name}</span>
            <.badge :if={other.new} kind={:neutral}>new</.badge>
          </:col>
          <:col :let={other} label="Credentials for it">
            <%= if other.agreed do %>
              agreed by its side
            <% else %>
              <span id={"deploy-sign-in-waits-#{other.name}"}>
                none until someone who may deploy {other.name} in {@pending.preview.environment.name} agrees
              </span>
            <% end %>
          </:col>
        </.table>
      </section>

      <.table
        :if={need_rows(@pending.preview) != []}
        id="deploy-needs"
        rows={need_rows(@pending.preview)}
        row_id={& &1.id}
      >
        <:col :let={need} label="Needs"><span class="font-mono">{need.need}</span></:col>
        <:col :let={need} label="Asks for"><span class="font-mono">{need.asks}</span></:col>
        <:col :let={need} label="Bound to">
          <%= case need.binding do %>
            <% {:bound, bound} -> %>
              {bound}
            <% {:refused, why} -> %>
              <span class="text-error-ink">{why}</span>
          <% end %>
        </:col>
      </.table>

      <section :if={@pending.preview.refusals != []} id="deploy-refusals" class="space-y-2">
        <.notice kind={:error}>
          The deployment would be refused, for {if length(@pending.preview.refusals) == 1,
            do: "this reason",
            else: "these reasons"}:
          <span :for={refusal <- @pending.preview.refusals} class="block">{refusal}</span>
        </.notice>
      </section>

      <div class="flex gap-2">
        <.button
          :if={@pending.preview.refusals == []}
          variant="primary"
          id="confirm-deploy"
          phx-click="deploy"
          phx-disable-with="Deploying..."
        >
          Deploy
        </.button>
        <.button id="cancel-deploy" phx-click="cancel">Cancel</.button>
      </div>
    </section>
    """
  end

  @impl true
  def mount(%{"application" => name, "build" => id} = params, session, socket)
      when is_binary(name) and is_binary(id) do
    case Builds.get(socket.assigns.current_scope, name, id) do
      {:ok, build} ->
        {:ok, socket} = mount(Map.drop(params, ["application", "build"]), session, socket)

        # D-146: a build is deployed to its application's own ephemeral environments; production
        # is reached by promotion.
        environments =
          Enum.filter(
            socket.assigns.environments,
            &(&1.type == :ephemeral and &1.application_id == build.application_id)
          )

        # The environment the address named, if it is one of these.
        chosen = socket.assigns.form.params["environment"]
        chosen = Enum.find_value(environments, &(&1.name == chosen && chosen))

        # What it stated of the commits before it is a promotion's to show, not this page's.
        build = %{build | stated: Map.delete(build.stated, "commits")}

        {:ok,
         socket
         |> assign(:environments, environments)
         |> assign(
           :form,
           deploy_form(%{"environment" => chosen, "image" => "", "manifest" => ""})
         )
         |> assign(:build, {name, build})}

      # The name is the address's, so the sentence does not repeat it.
      {:error, _not_found_or_forbidden} ->
        {:ok,
         socket
         |> put_flash(:error, "No such build, or not one you may read.")
         |> redirect(to: ~p"/deploy")}
    end
  end

  def mount(params, _session, socket) do
    environments = Deployments.environments(socket.assigns.current_scope)

    # "Deploy" on an application's page names the environment.
    chosen =
      case params do
        %{"environment" => name} when is_binary(name) -> name
        _none -> nil
      end

    chosen = Enum.find_value(environments, &(&1.name == chosen && chosen))

    {:ok,
     socket
     |> assign(:environments, environments)
     |> assign(:form, deploy_form(%{"environment" => chosen, "image" => "", "manifest" => ""}))
     |> assign(:upload_form, to_form(%{}))
     |> assign(:refused, [])
     |> assign(:pending, nil)
     |> assign(:build, nil)
     |> allow_upload(:manifest,
       accept: ~w(.json),
       max_entries: 1,
       max_file_size: Applications.max_manifest_bytes()
     )}
  end

  defp deploy_form(params), do: to_form(params, as: :deployment)

  @impl true
  # A preview is of what the form held: once it changes, there is nothing to confirm until the
  # next one.
  def handle_event("validate", params, socket) do
    fields = fields(params)

    socket =
      if fields == socket.assigns.form.params,
        do: socket,
        else: assign(socket, :pending, nil)

    {:noreply, assign(socket, :form, deploy_form(fields))}
  end

  # Another file chosen is not the one previewed.
  def handle_event("validate-upload", _params, socket) do
    case uploaded_entries(socket, :manifest) do
      {[], []} -> {:noreply, socket}
      _chosen -> {:noreply, assign(socket, :pending, nil)}
    end
  end

  def handle_event("preview", params, socket) do
    fields = fields(params)
    socket = assign(socket, :form, deploy_form(fields))

    case socket.assigns.build do
      # D-146: a build's own image and manifest.
      {_name, build} ->
        {:noreply, preview(socket, fields["environment"], build.image, build.manifest)}

      nil ->
        if String.trim(fields["manifest"]) == "",
          do: {:noreply, refused(socket, ["Paste the manifest, or upload it, first."])},
          else: {:noreply, preview_form(socket, fields["manifest"])}
    end
  end

  # D-146: a build's manifest is its own; a file uploaded beside it is not what would be deployed.
  def handle_event("preview-upload", _params, %{assigns: %{build: {_name, _build}}} = socket),
    do: {:noreply, refused(socket, ["A build is deployed with its own manifest."])}

  # `path` is the temporary file LiveView wrote the upload to, never a path from the client, so
  # Sobelow's traversal warning does not apply.
  # sobelow_skip ["Traversal.FileModule"]
  def handle_event("preview-upload", _params, socket) do
    case uploaded_entries(socket, :manifest) do
      {[], []} ->
        {:noreply, refused(socket, ["Choose a manifest to upload first."])}

      # An entry refused, as too large for one, is never completed, and consuming it would raise.
      # It is cancelled, so that another file can be chosen; one still uploading is left to finish.
      {_completed, [_ | _] = pending} ->
        config = socket.assigns.uploads.manifest
        refused = Enum.filter(pending, &(upload_errors(config, &1) != []))

        message =
          case Enum.flat_map(refused, &upload_errors(config, &1)) do
            [] -> "The file has not finished uploading; preview it again in a moment."
            [error | _] -> upload_error(error) <> ", so it was not read."
          end

        socket = Enum.reduce(refused, socket, &cancel_upload(&2, :manifest, &1.ref))
        {:noreply, refused(socket, [message])}

      {[_ | _], []} ->
        [document] =
          consume_uploaded_entries(socket, :manifest, fn %{path: path}, _entry ->
            {:ok, File.read!(path)}
          end)

        {:noreply, preview_form(socket, document)}
    end
  end

  def handle_event("cancel", _params, socket), do: {:noreply, assign(socket, :pending, nil)}

  def handle_event("deploy", _params, %{assigns: %{pending: nil}} = socket),
    do:
      {:noreply, refused(socket, ["Preview the deployment first: there is nothing to confirm."])}

  def handle_event("deploy", _params, %{assigns: %{build: {name, build}}} = socket) do
    %{preview: preview} = socket.assigns.pending

    socket.assigns.current_scope
    |> Deployments.deploy_build(preview.environment, name, {:id, build.id},
      in_force: preview.in_force
    )
    |> deployed(socket, preview)
  end

  def handle_event("deploy", _params, socket) do
    %{image: image, document: document, preview: preview} = socket.assigns.pending
    environment = preview.environment

    socket.assigns.current_scope
    |> Deployments.deploy(environment, image, document, in_force: preview.in_force)
    |> deployed(socket, preview)
  end

  # A form's fields as strings, whatever an event sent.
  defp fields(params) do
    given =
      case params do
        %{"deployment" => %{} = given} -> given
        _other -> %{}
      end

    for key <- ~w(environment image manifest), into: %{} do
      case given[key] do
        value when is_binary(value) -> {key, value}
        _other -> {key, ""}
      end
    end
  end

  # The environment and the image the form names now.
  defp preview_form(socket, document) do
    %{form: form} = socket.assigns
    preview(socket, form.params["environment"], String.trim(form.params["image"]), document)
  end

  defp preview(socket, name, image, document) do
    %{environments: environments, current_scope: scope} = socket.assigns

    with {:environment, %{} = environment} <-
           {:environment, Enum.find(environments, &(&1.name == name))},
         {:image, true} <- {:image, Ehos.Cluster.pinned?(image)},
         {:ok, preview} <- Deployments.preview(scope, environment, document) do
      socket
      |> assign(:refused, [])
      |> assign(:pending, %{preview: preview, image: image, document: document})
    else
      {:environment, nil} -> refused(socket, ["Choose an environment you may deploy to."])
      {:image, false} -> refused(socket, [image_refused()])
      {:error, :forbidden} -> refused(socket, [forbidden(name)])
      {:error, reasons} when is_list(reasons) -> refused(socket, reasons)
    end
  end

  defp refused(socket, reasons), do: socket |> assign(:refused, reasons) |> assign(:pending, nil)

  # Whatever the decision did, what was previewed is confirmed no more: a second event decides
  # nothing.
  defp deployed({:ok, deployment}, socket, preview) do
    {:noreply,
     socket
     |> assign(:pending, nil)
     |> put_flash(
       :info,
       "Deployed #{preview.application} to #{preview.environment.name}: it is #{deployment.state}."
     )
     |> push_navigate(to: tab(preview))}
  end

  defp deployed({:error, {:cluster_refused, _deployment}}, socket, preview) do
    {:noreply,
     socket
     |> assign(:pending, nil)
     |> put_flash(
       :error,
       "The deployment was decided, but the cluster did not take its objects, so it failed. " <>
         "Its page says what the cluster answered."
     )
     |> push_navigate(to: tab(preview))}
  end

  defp deployed({:error, {:superseded, _deployment}}, socket, preview) do
    {:noreply,
     socket
     |> assign(:pending, nil)
     |> put_flash(
       :error,
       "A later deployment of #{preview.application} there was decided first, so this one " <>
         "was not written."
     )
     |> push_navigate(to: tab(preview))}
  end

  defp deployed({:error, :changed}, socket, preview) do
    message =
      "The version in force in #{preview.environment.name} changed after the preview. " <>
        "Preview again."

    {:noreply, refused(socket, [message])}
  end

  defp deployed({:error, :forbidden}, socket, preview),
    do: {:noreply, refused(socket, [forbidden(preview.environment.name)])}

  # D-146: a build removed, or no longer the one named, since it was previewed: there is nothing
  # left to preview again, and its application's builds say what there is.
  defp deployed({:error, reason}, %{assigns: %{build: {name, _build}}} = socket, _preview)
       when reason in [:build_not_found, :repository_required] do
    {:noreply,
     socket
     |> assign(:pending, nil)
     |> put_flash(:error, "The build is no longer there to deploy: it was removed meanwhile.")
     |> push_navigate(to: ~p"/applications/#{name}?#{[tab: "builds"]}")}
  end

  defp deployed({:error, :not_found}, %{assigns: %{build: {name, _build}}} = socket, preview),
    do:
      {:noreply,
       refused(socket, ["#{preview.environment.name}, or #{name}, was removed meanwhile."])}

  defp deployed({:error, :not_found}, socket, preview),
    do: {:noreply, refused(socket, ["#{preview.environment.name} was removed meanwhile."])}

  # The environment could not take it after all: something changed since the preview. The
  # refusal is said, and a new preview of the same shows what it would do now. The image and the
  # document were checked by the preview, so they are not what is refused.
  defp deployed({:error, reason}, socket, preview) do
    %{image: image, document: document} = socket.assigns.pending
    refused = "The deployment was refused: #{Deployments.summary(reason)}."

    {:noreply,
     socket
     |> preview(preview.environment.name, image, document)
     |> update(:refused, &[refused | &1])}
  end

  defp tab(preview),
    do: ~p"/applications/#{preview.application}?#{[environment: preview.environment.name]}"

  defp image_refused do
    "Name the image by digest: <registry>[:<port>]/<repository>@sha256:<64 hexadecimal " <>
      "digits>, in lowercase ASCII."
  end

  defp forbidden(environment) do
    "Deploying this application to #{environment} needs ehos.application.deploy for it there, " <>
      "and ehos.application.register as well for a manifest that puts another authority in force."
  end

  defp upload_error(:too_large),
    do: "The manifest is larger than #{div(Applications.max_manifest_bytes(), 1_048_576)} MiB"

  defp upload_error(:not_accepted), do: "A manifest is a .json file"
  defp upload_error(:too_many_files), do: "Upload one manifest at a time"
  # Such as a temporary file LiveView could not write.
  defp upload_error(_other), do: "The file could not be uploaded"

  # Each need as a row: a database with its binding (D-54), and each host outside the installation
  # the manifest names (D-135), bound to the application's own proxy in the environment.
  defp need_rows(preview) do
    databases =
      for need <- preview.needs do
        version = if need.asks.version, do: " #{need.asks.version}", else: ""

        %{
          id: "deploy-need-#{need.need}",
          need: need.need,
          asks: "#{need.asks.engine}#{version}",
          binding: need.binding
        }
      end

    # The operator gives the workload a proxy of its own in the environment that admits these hosts.
    # A row is named by its host and port, the host's dots as underscores, which no host has, so a
    # #id selector reaches it.
    hosts =
      for host <- preview.egress do
        %{
          id: "deploy-need-egress-#{String.replace(host.host, ".", "_")}-#{host.port}",
          need: "egress",
          asks: "#{host.host}:#{host.port} over TLS",
          binding:
            {:bound,
             "its own proxy in #{preview.environment.name}, once deployed, for a client that uses it"}
        }
      end

    databases ++ hosts
  end

  defp none_or([]), do: "none"
  defp none_or(names), do: Enum.join(names, ", ")

  # D-143: what its containers ask for, and whether the environment has room for it with a second
  # pod for its rollout; why not is among the refusals below.
  defp compute_said(%{compute: compute, room: %{fits: fits, whose: whose}} = preview) do
    asked =
      if compute,
        do: "Its containers #{Compute.asked(struct!(Compute, compute))}.",
        else: "Its containers take the defaults of #{preview.environment.name}."

    room =
      if fits,
        do: "It fits #{whose}, with room for its rollout.",
        else: "It does not fit #{whose}, as the refusals below say."

    asked <> " " <> room
  end

  # D-141: the hosts it reaches that are the installation's mail relay.
  defp relay_said([host]), do: "#{host} is"
  defp relay_said(hosts), do: Enum.join(hosts, ", ") <> " are"

  defp relay_hosts(preview),
    do: for(%{mail_relay: true} = host <- preview.egress, do: "#{host.host}:#{host.port}")

  # D-140: what the deployment asks of mail, against the deployments in force there, which the
  # authority digest does not show. A mail agreement bounds what is sent whatever is asked.

  defp mail_said(%{mail: nil, mail_in_force: in_force, environment: environment}) do
    "This deployment asks to send no mail: the deployment in force in #{environment.name} asks " <>
      "to #{Mail.asked(struct!(Mail, in_force))}, so the workload stops sending."
  end

  defp mail_said(%{mail: mail, mail_in_force: nil, environment: environment}) do
    "This deployment asks to #{Mail.asked(struct!(Mail, mail))}. Someone who holds " <>
      "ehos.mail.manage agrees in #{environment.name}, on the Installation page, and the workload " <>
      "sends only as far as that agreement allows."
  end

  defp mail_said(%{mail: mail, mail_in_force: in_force, environment: environment}) do
    changes =
      [
        level_change(in_force.level, mail.level),
        domains_change("adds replies to", mail.reply_domains -- in_force.reply_domains),
        domains_change("drops replies to", in_force.reply_domains -- mail.reply_domains)
      ]
      |> Enum.reject(&is_nil/1)

    said =
      case changes do
        [] -> "as the deployment in force there does"
        changes -> Enum.join(changes, "; ")
      end

    "This deployment asks to #{Mail.asked(struct!(Mail, mail))}: #{said}. What is sent stays " <>
      "within the mail agreement in #{environment.name}."
  end

  defp level_change(:internal, :external),
    do: "wider than the deployment in force, which writes to people in EHOS's directory only"

  defp level_change(:external, :internal),
    do: "narrower than the deployment in force, which writes to any address"

  defp level_change(_same, _level), do: nil

  defp domains_change(_verb, []), do: nil
  defp domains_change(verb, domains), do: "#{verb} #{Enum.join(Enum.sort(domains), ", ")}"
end
