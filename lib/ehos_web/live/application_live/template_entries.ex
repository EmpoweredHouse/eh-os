defmodule EhosWeb.ApplicationLive.TemplateEntries do
  @moduledoc """
  What each environment template holds for the application, on its environment templates' tab
  (`EhosWeb.ApplicationLive`, D-161): the role entries, for a holder of `ehos.role_binding.manage`
  over the application, with "Add role entry" and "Remove role entry"; and the standing people
  agreement, for a holder of `ehos.people.manage` at the whole platform, with "Give" and
  "Withdraw". Each change is decided by `Ehos.TemplateEntries`, and refused there as EHOS's API
  refuses it.

  The page knows at mount only whether the tab is the reader's (`entries_settable?`); what the
  templates hold, and the people and roles the form offers, are read when the tab is shown and
  after each change.
  """

  use EhosWeb, :html

  import EhosWeb.ApplicationLive.Format, only: [at: 1]
  import Phoenix.LiveView, only: [put_flash: 3]

  alias Ehos.Applications
  alias Ehos.TemplateEntries
  alias EhosWeb.TemplateEntryController

  attr :application, :map, required: true
  attr :entries, :map, required: true, doc: "an `Ehos.TemplateEntries.on_application/2`"
  attr :people, :list, required: true, doc: "the people a role entry may name"
  attr :roles, :list, required: true, doc: "the roles of the application's newest version"
  attr :form, :any, required: true

  @doc """
  For each environment template, the role entries of the application and its standing people
  agreement, each for whoever may set it, with the controls that set it.
  """
  @spec template_entries(map()) :: Phoenix.LiveView.Rendered.t()
  # D-161, rules 3, 4, 6, 7 and 8: what an environment made from a template gets, and when.
  def template_entries(assigns) do
    ~H"""
    <.section id="template-entries" title="Role entries and people agreements">
      <:description>
        An environment template can give {@application.name} role bindings and a people agreement in an ephemeral environment made from it, unless the person who made the environment cleared that choice.
        <span :if={@entries.entries?}>
          A role entry is a person and a role. When the first version of {@application.name} is in force in such an environment, EHOS binds the role to the person there. EHOS skips an entry if that version does not declare the role, if the person holds it there already, if the person who set the entry can no longer bind the role, or if the person of the entry is disabled or has not joined. A role binding from a role entry gives no right to grant roles through the application.
        </span>
        <span :if={@entries.people?}>
          When a person deploys a version that asks to read the people to such an environment, EHOS gives the people agreement there. EHOS does not give it if a people agreement for {@application.name} was withdrawn there before, or if the person who gave the standing people agreement no longer manages people. While a deployment by a pipeline is in force there, or one failed after the active deployment, the application cannot read the people through it.
        </span>
        <span :if={@entries.entries?}>
          A change to a role entry does not change an ephemeral environment that had a version in force already.
        </span>
        <span :if={@entries.people?}>
          A change to the standing people agreement does not change an ephemeral environment that has a people agreement already, or that had one before.
        </span>
      </:description>

      <p :if={@entries.templates == []} id="no-template-entries" class="text-sm text-fg-tertiary">
        This installation has no environment template. A person who manages environments makes one on the Environment templates page.
      </p>

      <%= if @entries.entries? and @entries.templates != [] do %>
        <p :if={@roles == []} id="no-entry-roles" class="text-sm text-fg-tertiary">
          The newest version of {@application.name} declares no role, so there is no role to add.
        </p>
        <.form
          :if={@roles != []}
          for={@form}
          id="role-entry-form"
          phx-submit="set_role_entry"
          class="flex flex-wrap items-end gap-2"
        >
          <.input
            field={@form[:template]}
            type="select"
            label="Environment template"
            options={Enum.map(@entries.templates, & &1.template.name)}
            required
          />
          <.input
            field={@form[:person]}
            type="select"
            label="Person"
            options={@people}
            prompt="Choose a person"
            required
          />
          <.input
            field={@form[:role]}
            type="select"
            label="Role"
            options={Enum.map(@roles, &{&1.label, &1.name})}
            prompt="Choose a role"
            required
          />
          <.button id="add-role-entry" type="submit">Add role entry</.button>
        </.form>
      <% end %>

      <div
        :for={held <- @entries.templates}
        id={"entries-#{held.template.name}"}
        class="space-y-2"
      >
        <h3 class="text-sm font-medium">
          Environment template <span class="font-mono">{held.template.name}</span>
        </h3>

        <p
          :if={held.role_entries == []}
          id={"no-role-entries-#{held.template.name}"}
          class="text-sm text-fg-tertiary"
        >
          No role entries. A role entry shows here when a person who manages the role bindings of {@application.name} adds one.
        </p>
        <.table
          :if={held.role_entries not in [nil, []]}
          id={"role-entries-#{held.template.name}"}
          rows={held.role_entries}
          row_id={&"role-entry-#{&1.entry.id}"}
        >
          <:col :let={listed} label="Person">{listed.person || "someone removed"}</:col>
          <:col :let={listed} label="Role"><span class="font-mono">{listed.entry.role}</span></:col>
          <:col :let={listed} label="Set">
            {at(listed.entry.inserted_at)}{if listed.set_by, do: " by #{listed.set_by}"}
          </:col>
          <:col :let={listed} label="">
            <.button
              id={"remove-role-entry-#{listed.entry.id}"}
              variant="danger"
              phx-click="remove_role_entry"
              phx-value-template={held.template.name}
              phx-value-entry={listed.entry.id}
              data-confirm={"Remove the role entry #{listed.entry.role} for #{listed.person || "someone removed"} from the environment template #{held.template.name}? An ephemeral environment made from it no longer gets this role binding when its first version is in force. Role bindings that exist already stay."}
            >
              Remove role entry
            </.button>
          </:col>
        </.table>

        <div
          :if={@entries.people?}
          id={"template-people-#{held.template.name}"}
          class="flex flex-wrap items-center gap-4 text-sm"
        >
          <%= if held.agreement do %>
            <span id={"template-people-state-#{held.template.name}"}>
              Standing people agreement given {at(held.agreement.agreement.inserted_at)}{if held.agreement.agreed_by,
                do: " by #{held.agreement.agreed_by}"}.
            </span>
            <.button
              id={"withdraw-template-people-#{held.template.name}"}
              variant="danger"
              phx-click="withdraw_template_people"
              phx-value-template={held.template.name}
              data-confirm={"Withdraw the standing people agreement of #{@application.name} from the environment template #{held.template.name}? An ephemeral environment made from it no longer gets a people agreement from it. People agreements that exist already stay."}
            >
              Withdraw standing people agreement
            </.button>
          <% else %>
            <span id={"template-people-state-#{held.template.name}"} class="text-fg-tertiary">
              No standing people agreement.
            </span>
            <.button
              id={"give-template-people-#{held.template.name}"}
              phx-click="agree_template_people"
              phx-value-template={held.template.name}
            >
              Give standing people agreement
            </.button>
          <% end %>
        </div>
      </div>
    </.section>
    """
  end

  @doc """
  Assigns `entries_settable?`, whether the reader may set role entries or a standing people
  agreement for the application, without reading them: what the page needs at mount.
  """
  @spec assign_entries_settable(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def assign_entries_settable(socket) do
    %{current_scope: scope, application: application} = socket.assigns

    socket
    |> assign(:entries_settable?, TemplateEntries.settable?(scope, application))
    |> assign(entries: nil, entry_people: [], entry_roles: [])
    |> assign(:entry_form, empty_entry_form())
  end

  @doc """
  Assigns `entries`, what each environment template holds for the application as
  `Ehos.TemplateEntries.on_application/2` gives it, or nil for a reader who may set none of it;
  `entries_settable?` to match; and the people and roles a role entry may name.
  """
  @spec assign_entries(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def assign_entries(socket) do
    %{current_scope: scope, application: application} = socket.assigns
    entries = TemplateEntries.on_application(scope, application)
    entries? = match?(%{entries?: true}, entries)

    socket
    |> assign(:entries, entries)
    |> assign(:entries_settable?, entries != nil)
    |> assign(:entry_people, if(entries?, do: TemplateEntries.person_options(scope), else: []))
    |> assign(:entry_roles, if(entries?, do: roles(application), else: []))
  end

  @doc "The form that adds a role entry, empty."
  @spec empty_entry_form() :: Phoenix.HTML.Form.t()
  def empty_entry_form, do: to_form(%{}, as: :role_entry)

  @doc """
  Decides one of the tab's events, `set_role_entry`, `remove_role_entry`,
  `agree_template_people` or `withdraw_template_people`, says what came of it, and reads what the
  templates hold again. A role entry refused is shown again with what the form held.
  """
  @spec entry_event(Phoenix.LiveView.Socket.t(), String.t(), map()) ::
          Phoenix.LiveView.Socket.t()
  def entry_event(socket, event, params) do
    %{current_scope: scope, application: %{name: application}} = socket.assigns
    template = text(params, "template")
    decided = decided(event, scope, application, template, params)

    decided
    |> said(socket, event, application, template)
    |> assign(:entry_form, form_after(event, decided, params))
    |> assign_entries()
  end

  defp form_after("set_role_entry", {:error, _reason}, %{"role_entry" => %{} = given}),
    do: to_form(Map.take(given, ["template", "person", "role"]), as: :role_entry)

  defp form_after(_event, _decided, _params), do: empty_entry_form()

  defp decided("set_role_entry", scope, application, template, params),
    do:
      TemplateEntries.set_role_entry(
        scope,
        application,
        template,
        text(params, "person"),
        text(params, "role")
      )

  defp decided("remove_role_entry", scope, application, template, params),
    do: TemplateEntries.remove_role_entry(scope, application, template, text(params, "entry"))

  defp decided("agree_template_people", scope, application, template, _params),
    do: TemplateEntries.agree_people(scope, application, template)

  defp decided("withdraw_template_people", scope, application, template, _params),
    do: TemplateEntries.withdraw_people(scope, application, template)

  defp said({:ok, done}, socket, event, application, template),
    do: put_flash(socket, :info, done_said(event, done, application, template))

  defp said({:error, :forbidden}, socket, event, application, template),
    do: put_flash(socket, :error, forbidden(event, application, template))

  defp said({:error, reason}, socket, _event, application, template),
    do: put_flash(socket, :error, TemplateEntryController.message(reason, application, template))

  defp done_said("set_role_entry", entry, _application, template),
    do:
      "You added the role entry #{entry.role} to the environment template #{template}. An " <>
        "ephemeral environment made from it gets this role binding when its first version is " <>
        "in force there, unless EHOS skips the entry then."

  defp done_said("remove_role_entry", entry, _application, template),
    do:
      "You removed the role entry #{entry.role} from the environment template #{template}. " <>
        "Role bindings that exist already stay."

  defp done_said("agree_template_people", _agreement, application, template),
    do:
      "You gave the standing people agreement of #{application} on the environment template " <>
        "#{template}. An ephemeral environment made from it, also one that exists already, can " <>
        "get the people agreement when a person deploys a version that asks to read the people."

  defp done_said("withdraw_template_people", _agreement, application, template),
    do:
      "You withdrew the standing people agreement of #{application} from the environment " <>
        "template #{template}. People agreements that exist already stay."

  defp forbidden(event, application, _template)
       when event in ["set_role_entry", "remove_role_entry"],
       do:
         "You cannot change the role entries of #{application}. It needs " <>
           "ehos.role_binding.manage over #{application}. Ask a person who manages role " <>
           "bindings for a role that grants it."

  defp forbidden(_event, _application, _template),
    do:
      "You cannot change a standing people agreement. It needs ehos.people.manage on the " <>
        "whole platform. Ask a person who manages role bindings on the whole platform for a " <>
        "role that grants it."

  # The roles of the newest version, which an entry most likely names; one that the version in
  # force does not declare is skipped when an environment takes it (D-161, rule 3).
  defp roles(application) do
    case Applications.latest_version(application) do
      nil -> []
      version -> Applications.described_roles(version)
    end
  end

  defp text(params, key) do
    case params do
      %{"role_entry" => %{^key => value}} when is_binary(value) -> value
      %{^key => value} when is_binary(value) -> value
      _other -> ""
    end
  end
end
