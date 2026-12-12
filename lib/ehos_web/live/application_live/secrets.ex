defmodule EhosWeb.ApplicationLive.Secrets do
  @moduledoc """
  Shows and sets the secrets on an application's page (`EhosWeb.ApplicationLive`): those of an
  environment, on its tab, and those for the ephemeral environments made from each environment
  template, on a tab of their own (D-99, D-103); each set on a form of its own, which never keeps
  a value; and what the page and EHOS's API say of a refused change.
  """

  use EhosWeb, :html

  import EhosWeb.ApplicationLive.Format, only: [at: 1]
  import Phoenix.LiveView, only: [put_flash: 3]

  alias Ehos.Environments.Templates
  alias Ehos.Secrets
  alias EhosWeb.Forms

  attr :application, :map, required: true
  attr :environment, :map, required: true
  attr :secrets, :list, required: true
  attr :manage?, :boolean, required: true
  attr :form, :any, default: nil, doc: "the form that sets a secret, while it is open"

  @doc """
  The secrets of the application in the environment: each one's name, version, and who set it
  when; "Set a secret", which opens its form under the head of the card, and "Delete secret" for
  whoever may manage them there.
  """
  @spec secrets(map()) :: Phoenix.LiveView.Rendered.t()
  # D-99, D-103: what is set, and by whom, never a value; a value is set on a form of its own.
  def secrets(assigns) do
    ~H"""
    <.table_card id="secrets" title="Secrets" count={length(@secrets)}>
      <:description>
        This list shows the secrets that {@application.name} gets in {@environment.name}. EHOS does not show the value of a secret. The list shows the version of each secret, who set it, and when.
        If you set a new value, EHOS restarts the deployments in force here that use the secret
        without a pinned version.{if(@environment.type == :production,
          do: " No promotion is necessary, because the image stays the same.",
          else: ""
        )} You cannot delete a secret while a deployment that is in force, or about to be, uses it.
      </:description>
      <:actions :if={@manage? and is_nil(@form)}>
        <.button
          id="new-secret"
          class="btn btn-secondary btn-sm"
          patch={
            ~p"/applications/#{@application.name}?#{[tab: "secrets", environment: @environment.name, set: "secret"]}"
          }
        >
          Set a secret
        </.button>
      </:actions>
      <:form :if={@form}>
        <.secret_form application={@application} environment={@environment} form={@form} />
      </:form>
      <:empty>
        <span id="no-secrets">
          No secrets. A secret shows here when a person who manages the secrets of {@application.name} sets one in {@environment.name}.
        </span>
      </:empty>

      <.table id="secrets-list" rows={@secrets} row_id={&"secret-#{&1.name}"}>
        <:col :let={secret} label="Name"><span class="font-mono">{secret.name}</span></:col>
        <:col :let={secret} label="Version">{secret.version}</:col>
        <:col :let={secret} label="Set">
          {set_when(secret)}
        </:col>
        <:col :let={secret} :if={@manage?} label="">
          <.button
            id={"delete-secret-#{secret.name}"}
            variant="danger"
            phx-click="delete_secret"
            phx-value-name={secret.name}
            data-confirm={"Delete the secret #{secret.name} in #{@environment.name}, with all its versions? EHOS refuses this while a deployment that is in force, or about to be, uses the secret. You cannot undo this."}
          >
            Delete secret
          </.button>
        </:col>
      </.table>
    </.table_card>
    """
  end

  attr :application, :map, required: true
  attr :environment, :map, required: true
  attr :form, :any, required: true

  # D-99: the form sends a value once, and is emptied whatever happens.
  defp secret_form(assigns) do
    ~H"""
    <section id="secret-setting" class="space-y-3">
      <h3 class="text-sm font-medium text-fg">Set a secret in {@environment.name}</h3>
      <p class="text-sm">
        EHOS keeps each new value as a new version of the secret. Deployments that use the secret without a pinned version restart with the new version. EHOS does not show the value again.
      </p>
      <.form for={@form} id="secret-form" phx-submit="set_secret" class="space-y-3">
        <.input field={@form[:name]} type="text" label="Name" autocomplete="off" />
        <.input field={@form[:value]} type="password" label="Value" autocomplete="new-password" />
        <div class="flex items-center gap-3">
          <.button variant="primary" id="set-secret" type="submit">Set secret</.button>
          <.link
            id="back-to-secrets"
            patch={
              ~p"/applications/#{@application.name}?#{[tab: "secrets", environment: @environment.name]}"
            }
            class="text-sm underline"
          >
            Cancel
          </.link>
        </div>
      </.form>
    </section>
    """
  end

  attr :application, :map, required: true
  attr :defaults, :list, required: true
  attr :environments, :list, required: true

  @doc """
  The secrets for ephemeral environments: for each environment template, the ephemeral
  environments made from it and the values of the application's secrets it gives them.
  """
  @spec template_defaults(map()) :: Phoenix.LiveView.Rendered.t()
  # D-98, D-99: what an ephemeral environment made from each environment template resolves a secret
  # to when it has no value of its own; for whoever manages the application's secrets, never a
  # value. #1134: each environment template names the ephemeral environments made from it that the
  # page already has a tab for, and no other.
  def template_defaults(assigns) do
    ~H"""
    <.section id="template-defaults" title="Secrets for ephemeral environments">
      <:description>
        Each environment template below can have values for the secrets of {@application.name}. An ephemeral environment made from that environment template gets these values, if it has no value of its own. Production never gets them.
        If you set a new value, EHOS restarts the deployments in force in those ephemeral
        environments that use the secret without a pinned version. You cannot delete a value while a
        deployment that is in force, or about to be, uses it.
      </:description>
      <:actions>
        <.button
          :if={@defaults != []}
          id="new-default"
          class="btn btn-secondary btn-sm"
          patch={~p"/applications/#{@application.name}?#{[tab: "template-defaults", set: "default"]}"}
        >
          Set a secret
        </.button>
      </:actions>

      <p :if={@defaults == []} id="no-template-defaults" class="text-sm text-fg-tertiary">
        This installation has no environment template. A person who manages environments makes one on the Environment templates page.
      </p>

      <div
        :for={%{template: template, template_id: template_id, secrets: secrets} <- @defaults}
        id={"defaults-#{template}"}
        class="space-y-2"
      >
        <h3 class="text-sm font-medium">
          Environment template <span class="font-mono">{template}</span>
        </h3>
        <p id={"template-environments-#{template}"} class="text-sm text-fg-secondary">
          <%= case made_from(@environments, template_id) do %>
            <% [] -> %>
              No ephemeral environment that you can open is made from it.
            <% made -> %>
              Ephemeral environments made from it:
              <.link
                :for={environment <- made}
                patch={~p"/applications/#{@application.name}?#{[environment: environment.name]}"}
                class="ml-2 whitespace-nowrap font-mono underline"
              >
                {environment.name}
              </.link>
          <% end %>
        </p>
        <p :if={secrets == []} id={"no-defaults-#{template}"} class="text-sm text-fg-tertiary">
          No secret of {@application.name} has a value for this environment template.
        </p>
        <.table
          :if={secrets != []}
          id={"defaults-list-#{template}"}
          rows={secrets}
          row_id={&"default-#{template}-#{&1.name}"}
        >
          <:col :let={secret} label="Secret"><span class="font-mono">{secret.name}</span></:col>
          <:col :let={secret} label="Version">{secret.version}</:col>
          <:col :let={secret} label="Last set">{set_when(secret)}</:col>
          <:col :let={secret} label="">
            <.button
              id={"delete-default-#{template}-#{secret.name}"}
              variant="danger"
              phx-click="delete_default"
              phx-value-template={template}
              phx-value-name={secret.name}
              data-confirm={"Delete the secret #{secret.name} for environment template #{template}, with all its versions? Ephemeral environments made from #{template} no longer get this value. You cannot undo this."}
            >
              Delete secret
            </.button>
          </:col>
        </.table>
      </div>
    </.section>
    """
  end

  # The ephemeral environments among the page's tabs made from an environment template.
  defp made_from(environments, template_id),
    do: Enum.filter(environments, &(&1.type == :ephemeral and &1.template_id == template_id))

  attr :application, :map, required: true
  attr :defaults, :list, required: true
  attr :form, :any, required: true

  @doc "The form that sets a secret of the application for an environment template."
  @spec default_form(map()) :: Phoenix.LiveView.Rendered.t()
  # D-98, D-99: as an environment's secret is set, the value sent once and the form emptied.
  def default_form(assigns) do
    ~H"""
    <.section id="default-setting" title="Set a secret for an environment template">
      <:description>
        An ephemeral environment made from the environment template gets this value, if it has no value of its own. Production never gets it. Nobody can read the value back after you set it.
        <.link
          id="back-to-defaults"
          patch={~p"/applications/#{@application.name}?#{[tab: "template-defaults"]}"}
          class="underline"
        >
          Back to the secrets for ephemeral environments
        </.link>
      </:description>
      <.form for={@form} id="default-form" phx-submit="set_default">
        <.input
          field={@form[:template]}
          type="select"
          label="Environment template"
          options={Enum.map(@defaults, & &1.template)}
        />
        <.input field={@form[:name]} type="text" label="Secret name" autocomplete="off" />
        <.input field={@form[:value]} type="password" label="Value" autocomplete="new-password" />
        <.button variant="primary" id="set-default" type="submit">Set secret</.button>
      </.form>
    </.section>
    """
  end

  @doc """
  Assigns `secrets`, the application's secrets in the environment or `nil`, and `secrets_manage?`,
  whether the reader may manage them there.
  """
  @spec assign_secrets(Phoenix.LiveView.Socket.t(), map(), map()) :: Phoenix.LiveView.Socket.t()
  # D-103: the list for whoever may manage or deploy there; nothing for anyone else.
  def assign_secrets(socket, application, environment) do
    scope = socket.assigns.current_scope

    secrets =
      if Secrets.listable?(scope, application, environment) do
        case Secrets.list(scope, application.name, {:environment, environment.name}) do
          {:ok, secrets} -> secrets
          {:error, _reason} -> nil
        end
      end

    socket
    |> assign(:secrets, secrets)
    |> assign(:secrets_manage?, Secrets.manageable?(scope, application, environment))
  end

  defp set_when(%{versions: [latest | _]}),
    do: "#{at(latest.set_at)}#{if latest.set_by, do: " by #{latest.set_by}"}"

  defp set_when(_secret), do: ""

  @secret_fields %{name: :string, value: :string}
  @default_fields %{template: :string, name: :string, value: :string}

  @doc "The form that sets an environment's secret, empty."
  @spec empty_secret_form() :: Phoenix.HTML.Form.t()
  def empty_secret_form, do: Forms.form(@secret_fields, %{}, as: :secret)

  @doc "The form that sets an environment template's secret, empty."
  @spec empty_default_form() :: Phoenix.HTML.Form.t()
  def empty_default_form, do: Forms.form(@default_fields, %{}, as: :default)

  @doc """
  Assigns the form `form` (`:secret_form` or `:default_form`) after the refusal `refusal` of what
  was `given`. A refused name or value is said under its field when `shown?`; any other refusal,
  or one with no form shown, empties the form and is said in the flash.
  """
  @spec refused_secret_form(
          Phoenix.LiveView.Socket.t(),
          :secret_form | :default_form,
          {term(), String.t()},
          map(),
          boolean()
        ) :: Phoenix.LiveView.Socket.t()
  # D-99: the value is kept in no assign, so the form loses it either way, and so does a refused
  # name, which may be a value pasted in the wrong field. A refused name or value is said under its
  # field while the form is shown; any other refusal, or one with no form to show it, empties the
  # form and is said in the flash.
  def refused_secret_form(socket, form, {{:invalid, field, _rule}, refusal}, given, true)
      when field in ["name", "value"] do
    {fields, as} = secret_form_fields(form)
    drop = if field == "name", do: [:name, :value], else: [:value]
    errors = [{String.to_existing_atom(field), refusal}]

    assign(socket, form, Forms.form(fields, given, as: as, drop: drop, errors: errors))
  end

  def refused_secret_form(socket, form, {_reason, refusal}, _given, _shown?) do
    {fields, as} = secret_form_fields(form)

    socket
    |> assign(form, Forms.form(fields, %{}, as: as))
    |> put_flash(:error, refusal)
  end

  defp secret_form_fields(:secret_form), do: {@secret_fields, :secret}
  defp secret_form_fields(:default_form), do: {@default_fields, :default}

  @doc """
  Assigns `defaults`: for each environment template, the application's secrets it gives, or
  `nil` for a reader who may not manage the application's secrets.
  """
  @spec assign_defaults(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  # D-98, D-99: each template's defaults for the application, for whoever manages its secrets.
  def assign_defaults(socket) do
    %{current_scope: scope, application: application} = socket.assigns

    defaults =
      if Secrets.manageable?(scope, application, :application) do
        for template <- Templates.list_templates(),
            {:ok, secrets} <- [Secrets.list(scope, application.name, {:template, template.name})],
            do: %{template: template.name, template_id: template.id, secrets: secrets}
      end

    assign(socket, :defaults, defaults)
  end

  @doc "What the page says of a secret `name` set `where`, and the deployments it restarts."
  @spec set_said(String.t(), String.t(), %{
          required(:version) => pos_integer(),
          required(:rotated) => list(),
          optional(atom()) => term()
        }) :: String.t()
  # D-99: a setting moves the deployments given the secret unpinned to its new version.
  def set_said(name, where, %{version: version, rotated: rotated}) do
    rolled =
      case length(rotated) do
        0 -> ""
        1 -> " 1 deployment restarts with the new version."
        count -> " #{count} deployments restart with the new version."
      end

    "You set the secret #{name} #{where}, version #{version}.#{rolled}"
  end

  @doc """
  The sentence for a secret `name` of the application `application` refused for `reason`, in an
  environment or for an environment template: the page's, and EHOS's API's for the same reason
  (`EhosWeb.SecretController`).
  """
  @spec secret_refusal(
          term(),
          String.t() | nil,
          String.t(),
          {:environment | :template, String.t()}
        ) ::
          String.t()
  def secret_refusal(:forbidden, _name, application, {:template, _template}),
    do:
      "You cannot manage the secrets of #{application} for ephemeral environments. This needs ehos.secret.manage on #{application}."

  def secret_refusal(:forbidden, _name, application, {:environment, environment}),
    do:
      "You cannot manage the secrets of #{application} in #{environment}. Ask a person who manages role bindings for a role that grants ehos.secret.manage there."

  def secret_refusal(:not_found, name, _application, {:template, template}),
    do:
      "No secret #{name} has a value for environment template #{template}, or the environment template does not exist. Reload the page."

  def secret_refusal(:not_found, name, _application, {:environment, environment}),
    do: "No secret #{name} exists in #{environment}. Reload the page."

  def secret_refusal({:invalid, field, rule}, _name, _application, _place),
    do: "The #{field} of the secret is not valid. It must be #{rule}."

  def secret_refusal({:in_use, _deployments}, name, _application, {:template, template}),
    do:
      "A deployment that is in force, or about to be, uses #{name} from environment template #{template}, so EHOS did not delete it. Delete it when no such deployment uses it."

  def secret_refusal({:in_use, _deployments}, name, _application, {:environment, environment}),
    do:
      "A deployment that is in force, or about to be, uses #{name} in #{environment}, so EHOS did not delete it. Delete it when no such deployment uses it."

  def secret_refusal(:secrets_unavailable, _name, _application, _place),
    do: "The secret store did not answer, so EHOS did not make the change. Try again."
end
