defmodule EhosWeb.ApplicationLive.TemplateEntries do
  @moduledoc """
  What each environment template holds for the application, on its tab Previews
  (`EhosWeb.ApplicationPreviewsLive`, D-161): the role entries, for a holder of
  `ehos.role_binding.manage` over the application, with "Add role entry" and "Remove role entry";
  and the standing people agreement, for a holder of `ehos.people.manage` at the whole platform,
  with both of its parts (D-259), "Give", "Change" and "Withdraw". Each change is decided by
  `Ehos.TemplateEntries`, and refused there as EHOS's API refuses it.

  The tab reads nothing of it at mount; whether the tab is the reader's (`entries_settable?`),
  what the templates hold, and the people and roles the form offers, are read when the tab is
  shown and after each change.
  """

  use EhosWeb, :html

  import EhosWeb.ApplicationLive.Format, only: [at: 1]
  import Phoenix.LiveView, only: [put_flash: 3]

  alias Ehos.Applications
  alias Ehos.People.Parts
  alias Ehos.TemplateEntries
  alias EhosWeb.PeopleParts
  alias EhosWeb.TemplateEntryController

  attr :application, :map, required: true
  attr :entries, :map, required: true, doc: "an `Ehos.TemplateEntries.on_application/2`"
  attr :template, :string, required: true, doc: "the name of the environment template shown"
  attr :people, :list, required: true, doc: "the people a role entry may name"
  attr :roles, :list, required: true, doc: "the roles of the application's newest version"
  attr :form, :any, required: true

  @doc """
  What one environment template holds for the application: its role entries and its standing
  people agreement, each for whoever may set it, with the controls that set it.
  """
  @spec template_entries(map()) :: Phoenix.LiveView.Rendered.t()
  # D-161, rules 3, 4, 6, 7 and 8: what an environment made from a template gets, and when. When it
  # does not get them is said under the cards (`EhosWeb.ApplicationLive.Previews`, #2386).
  def template_entries(assigns) do
    assigns =
      assign(
        assigns,
        :held,
        Enum.find(assigns.entries.templates, &(&1.template.name == assigns.template))
      )

    ~H"""
    <.table_card
      :if={@held}
      id="template-entries"
      title="People and roles"
      count={length(@held.role_entries || [])}
    >
      <:description>
        <%= if @entries.entries? do %>
          EHOS gives these roles when the first version of {@application.name} runs in a preview.
        <% else %>
          Whether a preview of {@application.name} may read the list of people.
        <% end %>
      </:description>
      <:actions :if={@entries.entries? and @roles != []}>
        <.button
          id="give-role"
          class="btn btn-secondary btn-sm"
          phx-click={JS.toggle_class("hidden", to: "#role-entry-form")}
          aria-controls="role-entry-form"
        >
          Give a role
        </.button>
      </:actions>
      <:form :if={@entries.entries? and @roles != []}>
        <.form
          for={@form}
          id="role-entry-form"
          phx-submit="set_role_entry"
          class={["form-row", !given?(@form) && "hidden"]}
        >
          <input type="hidden" name={@form[:template].name} value={@template} />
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
          <.button id="add-role-entry" variant="primary" type="submit">Give role</.button>
        </.form>
      </:form>
      <:empty>
        <span :if={@entries.entries? and @roles == []} id="no-entry-roles">
          The newest version of {@application.name} declares no role, so there is no role to give.
        </span>
        <span :if={@entries.entries? and @roles != []} id={"no-role-entries-#{@template}"}>
          No roles. A role shows here when a person who manages the role bindings of {@application.name} gives one.
        </span>
        <span :if={!@entries.entries?} id={"no-role-entries-#{@template}"}>
          A person who manages the role bindings of {@application.name} gives roles here.
        </span>
      </:empty>
      <:foot :if={@entries.people?}>
        <div
          id={"template-people-#{@template}"}
          class="flex flex-wrap items-center justify-between gap-2"
        >
          <%= if @held.agreement do %>
            <span id={"template-people-state-#{@template}"}>
              When a person deploys a version of {@application.name} in a preview, it may {PeopleParts.said(
                Parts.of(@held.agreement.agreement)
              )}, as far as that version asks. {agreed_said(@held.agreement)}
            </span>
          <% else %>
            <span id={"template-people-state-#{@template}"} class="text-fg-tertiary">
              A preview may not read the list of people.
            </span>
          <% end %>
          <div class="flex flex-wrap items-center gap-2">
            <.actions_menu
              id={"template-people-actions-#{@template}"}
              label={if @held.agreement, do: "Change people agreement", else: "Give people agreement"}
            >
              <PeopleParts.agree_items
                id={"give-template-people-#{@template}"}
                menu={"template-people-actions-#{@template}"}
                phx-click="agree_template_people"
                agreed={@held.agreement && Parts.of(@held.agreement.agreement)}
                phx-value-template={@template}
              />
            </.actions_menu>
            <.button
              :if={@held.agreement}
              id={"withdraw-template-people-#{@template}"}
              variant="danger"
              phx-click="withdraw_template_people"
              phx-value-template={@template}
              data-confirm={"Withdraw the people agreement of #{@application.name} for the previews made from #{@template}? A preview that does not have it yet no longer gets it. Previews that have it already keep it."}
            >
              Withdraw people agreement
            </.button>
          </div>
        </div>
        <p id={"template-people-learnt-#{@template}"} class="text-sm text-fg-tertiary">
          <PeopleParts.learnt />
        </p>
      </:foot>
      <.table
        id={"role-entries-#{@template}"}
        rows={@held.role_entries || []}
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
            phx-value-template={@template}
            phx-value-entry={listed.entry.id}
            data-confirm={"Remove the role #{listed.entry.role} for #{listed.person || "someone removed"} from the previews made from #{@template}? A preview where no version has run yet no longer gets it. Role bindings that exist already stay."}
          >
            Remove role
          </.button>
        </:col>
      </.table>
    </.table_card>
    """
  end

  # Whether the form holds what a person gave, as after a refusal: then it shows open.
  defp given?(form), do: form.params not in [nil, %{}]

  defp agreed_said(%{agreement: agreement, agreed_by: agreed_by}),
    do: "Agreed #{at(agreement.inserted_at)}#{if agreed_by, do: " by #{agreed_by}"}."

  @doc """
  Assigns no entries, and `entries_settable?` as `nil`, not yet read: what the page holds at
  mount, where `EhosWeb.ObjectHooks` answered already whether the tab is the reader's.
  """
  @spec assign_entries_unread(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def assign_entries_unread(socket) do
    socket
    |> assign(entries_settable?: nil, entries: nil, entry_people: [], entry_roles: [])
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

  defp decided("agree_template_people", scope, application, template, params),
    do:
      TemplateEntries.agree_people(
        scope,
        application,
        template,
        Map.take(params, ["list", "capabilities"])
      )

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
      "You gave the role #{entry.role} in the previews made from #{template}. A preview gets " <>
        "it when its first version runs there, unless EHOS skips it then."

  defp done_said("remove_role_entry", entry, _application, template),
    do:
      "You removed the role #{entry.role} from the previews made from #{template}. Role " <>
        "bindings that exist already stay."

  defp done_said("agree_template_people", %{agreement: agreement}, application, template) do
    parts = Parts.of(agreement)

    "You agreed that #{application} may #{PeopleParts.said(parts)}, in the " <>
      "previews made from #{template}.#{PeopleParts.named_only(parts)} A preview gets the " <>
      "agreement when a person deploys a version that asks to read the people, also in a " <>
      "preview that exists already. One that has a people agreement keeps it."
  end

  defp done_said("withdraw_template_people", _agreement, application, template),
    do:
      "You withdrew the people agreement of #{application} for the previews made from " <>
        "#{template}. Previews that have it already keep it."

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
