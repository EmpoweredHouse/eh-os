defmodule EhosWeb.EhosYamlLive do
  @moduledoc """
  Checks an `ehos.yaml`, pasted or uploaded, or an application manifest generated from one, and
  shows what EHOS makes of it (D-51): each reason it is refused, with its path and line, or what
  EHOS reads from it, defaults applied, and the keys the generator adds when it makes the manifest.

  It needs no capability and records nothing: it decides nothing, and anyone signed in may use it.
  It is a page of Applications, linked from "Register an application" (D-223).
  `POST /api/v1/ehos-yaml/check` does the same for CI and `ehosctl`.

  Pasting and uploading are two forms, so that choosing a file does not send the pasted text with
  it. A message over the websocket is at most 256 KiB (`config.exs`); a larger file is uploaded.
  """

  use EhosWeb, :live_view

  alias Ehos.Applications
  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.EhosYaml.{Compute, Mail, People, Service}
  alias EhosWeb.{DocumentChecks, Duration, Forms}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.object_header
        title="Check an ehos.yaml"
        path={if @applications?, do: [{"Applications", ~p"/applications"}], else: []}
      />
      <p id="check-intro" class="-mt-3 max-w-[72ch] text-sm text-fg-secondary">
        Paste or upload an ehos.yaml, or an application manifest made from one. EHOS checks the
        file and shows what it reads from it. EHOS records nothing. The schema of ehos.yaml is at <span class="font-mono">{@schema_path}</span>.
        <.docs_link path="ehos-yaml.md">ehos.yaml, what a workload needs</.docs_link>
      </p>

      <.form for={@form} id="check-form" phx-change="typed" phx-submit="check">
        <.input
          field={@form[:document]}
          type="textarea"
          label="File"
          rows="14"
          spellcheck="false"
          phx-debounce="blur"
          class="w-full textarea font-mono text-xs"
        />
        <.button variant="primary" id="check-pasted" phx-disable-with="Checking...">
          Check pasted file
        </.button>
      </.form>

      <.form
        for={@upload_form}
        id="check-upload"
        phx-change="validate-upload"
        phx-submit="check-upload"
      >
        <label for={@uploads.document.ref} class="label">
          Or upload an ehos.yaml or an application manifest
        </label>
        <.live_file_input upload={@uploads.document} class="file-input" />
        <%= for entry <- @uploads.document.entries, error <- upload_errors(@uploads.document, entry) do %>
          <p class="text-[13px] text-error-ink">{upload_error(error)}.</p>
        <% end %>
        <.button id="check-uploaded" phx-disable-with="Checking...">
          Check uploaded file
        </.button>
      </.form>

      <.notice :if={@outcome == :empty} id="check-empty" kind={:error}>
        {@empty}
      </.notice>

      <section :if={@outcome == :refused} id="check-refused" class="space-y-3">
        <.notice kind={:error}>
          EHOS refuses the file for {if length(@errors) == 1, do: "this reason", else: "these reasons"}.
          Correct the file and check it again.
        </.notice>
        <.table
          id="check-errors"
          rows={@errors}
          row_id={fn {_error, index} -> "check-error-#{index}" end}
        >
          <:col :let={{error, _index}} label="Line">
            <span class="font-mono">{error.line || "—"}</span>
          </:col>
          <:col :let={{error, _index}} label="Where">
            <span class="font-mono">{if error.path == "", do: "the file", else: error.path}</span>
          </:col>
          <:col :let={{error, _index}} label="Reason">{error.message}</:col>
        </.table>
      </section>

      <section :if={@outcome == :ehos_yaml} id="check-valid" class="space-y-4">
        <.notice>
          The file is a valid <span class="font-mono">{@model.version}</span>. EHOS reads the
          values below from it, with the defaults applied.
        </.notice>

        <.list>
          <:item title="application">
            <span id="check-application" class={@model.application && "font-mono"}>
              {@model.application || "From the contract, when the manifest is generated"}
            </span>
          </:item>
        </.list>

        <.runtime model={@model} />

        <div>
          <h2 class="eh-eyebrow mb-2">
            {if @model.kind == :service,
              do: "What the console adds to the manifest",
              else: "What the generator adds to the manifest"}
          </h2>
          <.table
            id="check-manifest-adds"
            rows={@manifest_adds}
            row_id={fn {key, _source} -> "check-adds-#{key}" end}
          >
            <:col :let={{key, _source}} label="Key"><span class="font-mono">{key}</span></:col>
            <:col :let={{_key, source}} label="Value">{source}</:col>
          </.table>
        </div>
      </section>

      <section :if={@outcome == :manifest} id="check-manifest" class="space-y-4">
        <.notice>
          The manifest is a valid <span class="font-mono">{@manifest.version}</span>. EHOS acts on
          the values below.
        </.notice>
        <.list>
          <:item title="application">
            <span id="check-application" class="font-mono">{@manifest.application}</span>
          </:item>
          <:item title="digest">
            <span id="check-digest" class="font-mono break-all">{@manifest.digest}</span>
          </:item>
          <:item title="authority digest">
            <span id="check-authority-digest" class="font-mono break-all">
              {@manifest.authority_digest}
            </span>
          </:item>
          <:item :if={@manifest.runtime} title="ehos_yaml">
            <span id="check-ehos-yaml" class="font-mono">{@manifest.runtime.version}</span>
          </:item>
        </.list>
        <.table id="check-roles" rows={@manifest.roles} row_id={&"check-role-#{&1.name}"}>
          <:col :let={role} label="Role"><span class="font-mono">{role.name}</span></:col>
          <:col :let={role} label="Grants">
            <span class="font-mono">{Enum.join(role.capabilities, ", ")}</span>
          </:col>
          <:empty>The manifest declares no roles.</:empty>
        </.table>
        <.runtime :if={@manifest.runtime} model={@manifest.runtime} />
      </section>
    </Layouts.app>
    """
  end

  # What EHOS reads from an ehos.yaml's needs, serves, health and sign_in, defaults applied: a
  # file's, or the keys an ehos.manifest/v2 or later carries. Only one result is shown at a time, so the ids are
  # unique on the page.
  attr :model, EhosYaml, required: true

  defp runtime(assigns) do
    ~H"""
    <.list>
      <:item :if={EhosYaml.kind?(@model.version)} title="kind">
        <span id="check-kind">{kind(@model.kind)}</span>
      </:item>
      <:item title="needs.database">
        <span id="check-database">{database(@model.database)}</span>
      </:item>
      <:item title="health">
        <span id="check-health" class="font-mono text-[12.5px]">
          port {@model.health.port} · ready {@model.health.ready} · live {@model.health.live}
        </span>
      </:item>
      <:item :if={EhosYaml.needs_people?(@model.version)} title="needs.people">
        <span id="check-people">{people(@model.people)}</span>
      </:item>
      <:item :if={EhosYaml.needs_secrets?(@model.version)} title="needs.secrets">
        <span id="check-secrets">{secrets(@model.secrets)}</span>
      </:item>
      <:item :if={EhosYaml.needs_egress?(@model.version)} title="needs.egress">
        <span id="check-egress">{egress(@model.egress)}</span>
      </:item>
      <:item :if={EhosYaml.needs_mail?(@model.version)} title="needs.mail">
        <span id="check-mail">{mail(@model.mail)}</span>
      </:item>
      <:item :if={EhosYaml.needs_compute?(@model.version)} title="needs.compute">
        <span id="check-compute">{compute(@model.compute)}</span>
      </:item>
      <:item :if={EhosYaml.needs_services?(@model.version)} title="needs.services">
        <span id="check-services">{services(@model.services)}</span>
      </:item>
      <:item title="sign_in">
        <span id="check-sign-in">{sign_in(@model.sign_in)}</span>
      </:item>
    </.list>

    <div>
      <h2 class="eh-eyebrow mb-2">serves</h2>
      <.table id="check-serves" rows={@model.serves} row_id={&"check-serve-#{&1.name}"}>
        <:col :let={serve} label="Name"><span class="font-mono">{serve.name}</span></:col>
        <:col :let={serve} label="Port"><span class="font-mono">{serve.port}</span></:col>
        <:col :let={serve} label="Exposure">
          {if serve.public, do: "Asks to be public", else: "Inside the installation only"}
        </:col>
        <:empty><span id="check-no-serves">The workload serves only its health port.</span></:empty>
      </.table>
    </div>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    # D-223: the page is under Applications, a link only for whoever may open them.
    {held, socket} = EhosWeb.Authorize.held(socket)

    {:ok,
     socket
     |> assign(
       :applications?,
       EhosWeb.Authorize.permits?(held, EhosWeb.ApplicationsLive.__authorize__())
     )
     |> assign(:page_title, "Check an ehos.yaml")
     |> assign(:form, check_form(""))
     |> assign(:upload_form, to_form(%{}))
     |> assign(:schema_path, "/schemas/#{EhosYaml.latest()}.json")
     |> show_result(nil)
     # Browsers name YAML's type in different ways, and MIME knows no `.yaml`. Any file is taken:
     # it is read as text and checked, and never kept.
     |> allow_upload(:document,
       accept: :any,
       max_entries: 1,
       max_file_size: Applications.max_manifest_bytes()
     )}
  end

  @impl true
  def handle_event("check", params, socket) do
    pasted =
      case params do
        %{"check" => %{"document" => document}} when is_binary(document) -> document
        # Anything else, which the form never sends, is nothing pasted.
        _other -> ""
      end

    # Nothing pasted is said under the field; what the check says of a document is about its
    # content, and stays listed under the form.
    if String.trim(pasted) == "",
      do:
        {:noreply,
         socket
         |> assign(:form, check_form(pasted, document: "Paste a file first."))
         |> show_result(nil)},
      else:
        {:noreply,
         socket
         |> assign(:form, check_form(pasted))
         |> show_result(check(socket, pasted, "Try again"))}
  end

  # What is typed is kept, so that nothing a re-render of the form sends back is older; what was
  # said under the field is about what was checked, and goes with it.
  def handle_event("typed", %{"check" => %{"document" => typed}}, socket) when is_binary(typed),
    do: {:noreply, assign(socket, :form, check_form(typed))}

  def handle_event("typed", _params, socket), do: {:noreply, socket}

  def handle_event("validate-upload", _params, socket), do: {:noreply, socket}

  # `path` is the temporary file LiveView wrote the upload to, never a path from the client, so
  # Sobelow's traversal warning does not apply.
  # sobelow_skip ["Traversal.FileModule"]
  def handle_event("check-upload", _params, socket) do
    case uploaded_entries(socket, :document) do
      {[], []} ->
        {:noreply, show_result(socket, {:empty, "Choose a file to upload first."})}

      # An entry refused, as too large for one, is never completed, and consuming it would raise.
      # It is cancelled, so that another file can be chosen; one still uploading is left to finish.
      {_completed, [_ | _] = pending} ->
        config = socket.assigns.uploads.document
        refused = Enum.filter(pending, &(upload_errors(config, &1) != []))

        message = unchecked_upload(Enum.flat_map(refused, &upload_errors(config, &1)))
        socket = Enum.reduce(refused, socket, &cancel_upload(&2, :document, &1.ref))
        {:noreply, show_result(socket, {:empty, message})}

      {[_ | _], []} ->
        [document] =
          consume_uploaded_entries(socket, :document, fn %{path: path}, _entry ->
            {:ok, File.read!(path)}
          end)

        # The upload was consumed, so the page has no file to check again.
        {:noreply, show_result(socket, check(socket, document, "Choose the file again"))}
    end
  end

  # Counted with the person's checks through the API; past the limit, the document is not validated,
  # and `again` says what the person does after the wait.
  defp check(socket, document, again) do
    case DocumentChecks.hit(socket.assigns.current_scope.person.id) do
      :ok ->
        Applications.check_document(document)

      {:error, retry_after_ms} ->
        wait = Duration.seconds(div(retry_after_ms, 1000) + 1)
        {:empty, "EHOS did not check the file. You made too many checks. #{again} in #{wait}."}
    end
  end

  defp check_form(pasted, errors \\ []),
    do:
      Forms.form(%{document: :string}, %{"document" => pasted},
        as: :check,
        errors: errors,
        max_bytes: [document: Applications.max_manifest_bytes()]
      )

  defp show_result(socket, result) do
    {outcome, assigns} =
      case result do
        nil ->
          {nil, []}

        {:empty, message} ->
          {:empty, empty: message}

        {:error, errors} ->
          {:refused, errors: Enum.with_index(errors)}

        {:ok, {:ehos_yaml, model}} ->
          {:ehos_yaml, model: model, manifest_adds: EhosYaml.manifest_additions(model)}

        {:ok, {:manifest, manifest}} ->
          {:manifest, manifest: manifest}
      end

    socket
    |> assign(empty: nil, errors: [], model: nil, manifest: nil, manifest_adds: [])
    |> assign(assigns)
    |> assign(:outcome, outcome)
  end

  # D-175: what the workload is. A utility service has no contract, and applications share it.
  defp kind(:application), do: "Application. The workload has a contract."

  defp kind(:service),
    do:
      "Utility service. The workload has no contract. " <>
        "The applications of its environment share it, each with a service agreement."

  # D-175: asking lets the workload call nothing until the service's side agrees, so the page
  # says what the workload asks.
  defp services([]), do: "None. The workload calls no utility service."

  defp services(services) do
    "Asks to call #{Service.asked(services)}. In each environment, each call waits until a " <>
      "service agreement for that utility service holds."
  end

  # D-81: asking grants nothing until someone who manages people agrees.
  defp people(nil), do: "None. The workload does not read the people directory."

  defp people(:read),
    do:
      "The workload reads the people directory as itself, after a people manager agrees. " <>
        "EHOS gives it a key to identify itself."

  # D-259: both parts, each with what it asks.
  defp people(%People{list: list, capabilities: capabilities}),
    do:
      "The workload asks to list #{listed(list)}#{checked(capabilities)}. " <>
        "A people manager agrees to each part, or to less. EHOS gives the workload a key to " <>
        "identify itself."

  defp listed(:company), do: "everyone in the company"
  defp listed(:application), do: "only the people with a role in this application"

  defp checked(nil), do: ""
  defp checked(:check), do: ", and to check which capabilities of the application they hold"

  # D-140: asking sends nothing until someone who holds ehos.mail.manage agrees, so the page says
  # what the workload asks.
  defp mail(nil), do: "None. The workload sends no mail through EHOS."

  defp mail(mail) do
    "Asks to #{Mail.asked(mail)}. A person who manages mail gives a mail agreement for each " <>
      "environment. Through EHOS, the workload sends only what that mail agreement allows."
  end

  # D-143: what its containers ask for; without it, the environment's defaults.
  defp compute(nil),
    do: "None. The containers of the workload use the defaults of their environment."

  defp compute(compute), do: "Its containers #{Compute.asked(compute)}."

  # D-69: whether its pages sign people in through EHOS, and for which other applications.
  defp sign_in(nil), do: "None. The pages of the workload sign nobody in through EHOS."

  defp sign_in(%{applications: []}),
    do: "The pages of the workload sign people in, with credentials for its own application."

  defp sign_in(%{applications: applications}),
    do:
      "The pages of the workload sign people in, with credentials for its own application. " <>
        "With a sign-in agreement from each, they also give credentials for " <>
        "#{Enum.join(applications, ", ")}."

  # D-99: each secret as the variable the workload is given, and its version when it is pinned.
  defp secrets([]), do: "None. EHOS gives the workload no secret."

  defp secrets(secrets) do
    given =
      Enum.map_join(secrets, ", ", fn secret ->
        variable = String.upcase(secret.name)
        if secret.version, do: "#{variable} (version #{secret.version})", else: variable
      end)

    "EHOS gives them as #{given}. Each value comes from the environment, or from the default " <>
      "of its environment template."
  end

  # D-135: each host with its port, which the workload reaches through a proxy of its own in each
  # environment it is deployed to.
  defp egress([]), do: "None. The workload reaches no host outside the installation."

  defp egress(egress) do
    hosts = Enum.map_join(egress, ", ", &"#{&1.host}:#{&1.port}")

    "Asks to reach #{hosts} over TLS. It reaches no other host outside the installation. " <>
      "In each environment, EHOS gives the workload a proxy of its own. " <>
      "A client that uses the proxy, through EHOS_EGRESS_PROXY or HTTPS_PROXY, reaches these " <>
      "hosts at a public address. " <>
      "To change this list, a person needs a role that lets them register the application."
  end

  defp database(nil), do: "None. The workload needs no database."

  defp database(database) do
    version = if database.version, do: " #{database.version}", else: ", any version"

    migrate =
      case database.migrate do
        [] -> "no migration runs"
        command -> "migrated first by #{Enum.join(command, " ")}"
      end

    # D-98: a seed runs in an ephemeral environment only, which the page says.
    seed =
      case database.seed do
        [] -> ""
        command -> "; seeded by #{Enum.join(command, " ")} in an ephemeral environment only"
      end

    "#{database.engine}#{version}; #{migrate}#{seed}"
  end

  defp unchecked_upload([]),
    do: "The upload of the file is not complete. Wait a moment and check it again."

  defp unchecked_upload([error | _]), do: upload_error(error) <> ". EHOS did not check it."

  defp upload_error(:too_large),
    do: "The file is larger than #{div(Applications.max_manifest_bytes(), 1_048_576)} MiB"

  # Such as a temporary file LiveView could not write.
  defp upload_error(_other), do: "EHOS could not upload the file"
end
