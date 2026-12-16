defmodule EhosWeb.ApplicationPreviewsLive do
  @moduledoc """
  The tab Previews of an application (D-161), at `/applications/:name/previews`: what each
  environment template gives the ephemeral environments made from it, one template at a time
  (`?template=`), each part for its own holders. The secrets it gives them, for whoever manages the
  application's secrets, each set on a form of its own (`&set=default`) that never keeps the value;
  its role entries and standing people agreement (`EhosWeb.ApplicationLive.TemplateEntries`);
  and the service entries that copy a utility service into them
  (`EhosWeb.ApplicationLive.ServiceEntries`).

  The tab is read when it is shown and after each change. A reader to whom it shows nothing, at
  mount or since a change, goes to the Overview, with no refusal recorded.
  """

  use EhosWeb, :live_view

  use EhosWeb.Authorize,
    capability: ["ehos.application.register", "ehos.application.deploy"],
    scope: :within_application

  on_mount {EhosWeb.ObjectHooks, :application}

  import EhosWeb.ApplicationLive.Frame
  import EhosWeb.ApplicationLive.Previews, only: [previews_head: 1, previews_limits: 1]
  import EhosWeb.ApplicationLive.Secrets
  import EhosWeb.ApplicationLive.ServiceEntries
  import EhosWeb.ApplicationLive.TemplateEntries

  alias Ehos.Deployments
  alias EhosWeb.ApplicationLive.Previews
  alias EhosWeb.ApplicationLive.Tabs

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.application_frame
        object={@object}
        application={@application}
        active="previews"
        builds?={@builds? or @by_hand?}
        previews?={templates_tab?(assigns)}
        sentence="This page shows the previews of pull requests, and the values they get."
      />

      <.default_form
        :if={@setting == :default and is_list(@defaults)}
        application={@application}
        defaults={@defaults}
        back={Previews.template_path(@application, @templates, @template)}
        form={@default_form}
      />

      <.previews_head
        :if={
          is_nil(@setting) and own_previews?(@defaults, @entries, @service_entries, @application.kind)
        }
        application={@application}
        templates={@templates}
        template={@template}
      />

      <.template_defaults
        :if={is_nil(@setting) and is_list(@defaults) and @template}
        application={@application}
        defaults={@defaults}
        template={@template}
      />

      <.template_entries
        :if={(is_nil(@setting) and @entries) && @template}
        application={@application}
        entries={@entries}
        template={@template}
        people={@entry_people}
        roles={@entry_roles}
        form={@entry_form}
      />

      <.service_entries
        :if={(is_nil(@setting) and @service_entries) && (@application.kind == :service or @template)}
        application={@application}
        entries={@service_entries}
        template={@template}
        templates={@service_entry_templates}
        sources={@service_entry_sources}
        form={@service_entry_form}
      />

      <.previews_limits
        :if={
          (is_nil(@setting) and @template) &&
            own_previews?(@defaults, @entries, @service_entries, @application.kind)
        }
        secrets?={is_list(@defaults)}
        roles?={match?(%{entries?: true}, @entries)}
        people?={match?(%{people?: true}, @entries)}
        services?={own_services?(@service_entries, @application.kind)}
      />
    </Layouts.app>
    """
  end

  # #2386: whether the reader sees what the application's own previews get. On a utility service's
  # page, its service entries copy it into previews of other applications, and list their
  # environment templates themselves.
  defp own_previews?(defaults, entries, service_entries, kind),
    do: is_list(defaults) or entries != nil or own_services?(service_entries, kind)

  defp own_services?(service_entries, kind), do: is_list(service_entries) and kind != :service

  @impl true
  # #767: the tab, for whoever may manage the application's secrets, and D-161, for whoever may set
  # what a template gives it, as EhosWeb.ObjectHooks answered it; anyone else goes to the Overview.
  def mount(_params, _session, socket) do
    socket = Tabs.assign_frame(socket)

    if socket.assigns.previews?,
      do:
        {:ok,
         socket
         |> Tabs.assign_environments()
         |> assign(templates: [], template: nil, setting: nil, gathered: nil)
         |> assign(defaults: nil, default_form: empty_default_form())
         |> assign_entries_unread()
         |> assign_service_entries_unread()},
      else: {:ok, Tabs.to_overview(socket)}
  end

  @impl true
  # Read again each time it is shown, unless an event just read it (#506), since it may no longer
  # be the person's to manage.
  def handle_params(params, _uri, socket) do
    socket =
      case socket.assigns.gathered do
        :defaults -> assign(socket, :gathered, nil)
        nil -> socket |> assign_defaults() |> assign_entries() |> assign_service_entries()
      end

    if templates_tab?(socket.assigns) do
      templates = Previews.templates(socket.assigns.tabs)

      {:noreply,
       socket
       |> assign(templates: templates, template: Previews.chosen(templates, params["template"]))
       |> setting(params)}
    else
      {:noreply, Tabs.to_overview(socket)}
    end
  end

  # `set=default` opens a template default's form in place of the tab, for whoever may set one,
  # each time emptied. #688: for anyone else, the form's address is the tab's.
  defp setting(socket, params) do
    setting =
      case {params["set"], socket.assigns} do
        {"default", %{defaults: [_ | _]}} -> :default
        _none -> nil
      end

    socket
    |> assign(:setting, setting)
    |> assign(:default_form, empty_default_form(socket.assigns.template))
    |> unoffered(is_binary(params["set"]) and is_nil(setting))
  end

  defp unoffered(%{assigns: %{application: application} = assigns} = socket, true),
    do:
      Tabs.back_to(
        socket,
        Previews.template_path(application, assigns.templates, assigns.template)
      )

  defp unoffered(socket, false), do: socket

  # Whether the reader may manage the application's secret defaults, set what an environment
  # template gives it, or read the service entries that name it or copy services for it (D-188):
  # as EhosWeb.ObjectHooks answered at mount, until the tab or a change on it reads them (#2375).
  defp templates_tab?(%{
         defaults: nil,
         entries_settable?: nil,
         service_entries?: nil,
         previews?: previews?
       }),
       do: previews?

  defp templates_tab?(%{
         defaults: defaults,
         entries_settable?: entries_settable?,
         service_entries?: service_entries?
       }),
       do: is_list(defaults) or entries_settable? == true or service_entries? == true

  # After a change, the Overview when the tab is no longer the reader's.
  defp still_theirs(socket) do
    if templates_tab?(socket.assigns), do: socket, else: Tabs.to_overview(socket)
  end

  @impl true
  # D-99: as an environment's secret is set, the value kept in no assign.
  def handle_event("set_default", params, socket),
    do: Tabs.guard_secret_event(socket, fn -> set_default_event(params, socket) end)

  def handle_event("delete_default", params, socket) do
    %{current_scope: scope, application: application} = socket.assigns
    {template, name} = {to_string(params["template"]), to_string(params["name"])}

    socket =
      case Deployments.delete_secret(scope, application.name, {:template, template}, name) do
        {:ok, _secret} ->
          put_flash(
            socket,
            :info,
            "You deleted the secret #{name} for environment template #{template}, with all its versions."
          )

        {:error, reason} ->
          put_flash(
            socket,
            :error,
            secret_refusal(reason, name, application.name, {:template, template})
          )
      end

    {:noreply, assign_defaults(socket)}
  end

  # D-161: what an environment template gives the application, set by whoever may.
  def handle_event(event, params, socket)
      when event in [
             "set_role_entry",
             "remove_role_entry",
             "agree_template_people",
             "withdraw_template_people"
           ],
      do:
        {:noreply,
         socket
         |> entry_event(event, params)
         |> assign_defaults()
         |> assign_service_entries()
         |> still_theirs()}

  # D-188, D-190: a utility service's entries on environment templates, set and removed by whoever
  # may deploy it.
  def handle_event(event, params, socket)
      when event in ["set_service_entry", "remove_service_entry"],
      do: {:noreply, socket |> service_entry_event(event, params) |> still_theirs()}

  defp set_default_event(params, socket) do
    %{current_scope: scope, application: application} = socket.assigns
    given = if is_map(params["default"]), do: params["default"], else: %{}
    {template, name} = {to_string(given["template"]), given["name"]}

    case Tabs.set_secret(scope, application, {:template, template}, name, given["value"]) do
      {:ok, set} ->
        {:noreply,
         socket
         |> assign(:default_form, empty_default_form())
         |> put_flash(:info, set_said(name, "for environment template #{template}", set))
         |> assign(:template, template)
         |> assign_defaults()
         |> back_to_defaults()}

      # The form stays, with the reason under its field or in the flash, while there are defaults
      # the person may set.
      {:error, reason} ->
        refusal = secret_refusal(reason, name, application.name, {:template, template})

        socket = assign_defaults(socket)
        shown? = socket.assigns.setting == :default and match?([_ | _], socket.assigns.defaults)
        socket = refused_secret_form(socket, :default_form, {reason, refusal}, given, shown?)

        if shown?,
          do: {:noreply, socket},
          else: {:noreply, back_to_defaults(socket)}
    end
  end

  # From the default's form back to the tab, its defaults and entries read again here, inside the
  # event's guard (#506), and the patch told not to read them again. A crafted event from
  # elsewhere changes nothing shown.
  defp back_to_defaults(%{assigns: %{setting: :default, application: application}} = socket) do
    socket
    |> assign_defaults()
    |> assign_entries()
    |> assign(:gathered, :defaults)
    # The template set is named: another may have become the default meanwhile.
    |> Tabs.back_to(
      ~p"/applications/#{application.name}/previews?#{[template: socket.assigns.template]}"
    )
  end

  defp back_to_defaults(socket), do: socket
end
