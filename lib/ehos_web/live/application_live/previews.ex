defmodule EhosWeb.ApplicationLive.Previews do
  @moduledoc """
  The frame of an application's Previews tab (`EhosWeb.ApplicationLive`, `?tab=template-defaults`):
  the environment template the tab shows, chosen from a segmented control that counts the previews
  made from each; one sentence on what the tab sets; and, under the cards of
  `EhosWeb.ApplicationLive.Secrets`, `EhosWeb.ApplicationLive.TemplateEntries` and
  `EhosWeb.ApplicationLive.ServiceEntries`, when a preview gets what they set, and when not.
  """

  use EhosWeb, :html

  alias Ehos.Environments.Templates

  attr :application, :map, required: true
  attr :templates, :list, required: true, doc: "as `templates/1` gives them"
  attr :template, :string, default: nil, doc: "the name of the environment template shown"

  @doc """
  The environment templates as a segmented control, each with the number of the application's
  previews made from it that the reader can open, and the sentence that says what the tab sets.
  """
  @spec previews_head(map()) :: Phoenix.LiveView.Rendered.t()
  def previews_head(assigns) do
    assigns =
      assign(assigns, :shown, Enum.find(assigns.templates, &(&1.name == assigns.template)))

    ~H"""
    <div id="previews-head" class="space-y-3">
      <p :if={@templates == []} id="no-templates" class="text-sm text-fg-tertiary">
        This installation has no environment template. A person who manages environments makes one on the Environment templates page.
      </p>

      <div :if={@templates != []} class="flex flex-wrap items-center gap-x-4 gap-y-2">
        <nav
          id="template-switcher"
          aria-label="Environment templates"
          class="inline-flex gap-0.5 rounded-md border border-line-faint bg-surface-1 p-0.75"
        >
          <.link
            :for={template <- @templates}
            id={"template-switch-#{template.name}"}
            patch={template_path(@application, @templates, template.name)}
            aria-current={template.name == @template && "page"}
            class={[
              "inline-flex items-baseline gap-1.5 rounded-sm border border-transparent px-3 py-1.5",
              "text-[13px] font-medium text-fg-secondary transition-colors duration-200 ease-eh",
              "hover:text-fg focus-ring",
              "aria-[current=page]:border-line-soft aria-[current=page]:bg-surface-3 aria-[current=page]:text-fg"
            ]}
          >
            <span class="font-mono">{template.name}</span>
            <span class="text-xs font-normal text-fg-tertiary">
              {previews_said(template.previews)}
            </span>
          </.link>
        </nav>

        <.link
          :if={@shown && @shown.previews > 0}
          id="template-previews"
          patch={~p"/applications/#{@application.name}?#{[tab: "environments"]}"}
          class="text-sm underline"
        >
          See the {previews_said(@shown.previews)}
        </.link>
      </div>

      <p :if={@template} id="previews-explained" class="text-sm text-fg-secondary">
        A preview of {@application.name} made from <span class="font-mono">{@template}</span>
        gets what this page sets. Production never gets it.
      </p>
    </div>
    """
  end

  attr :secrets?, :boolean, default: false, doc: "whether the reader sees the secrets"
  attr :roles?, :boolean, default: false, doc: "whether the reader sees the role entries"
  attr :people?, :boolean, default: false, doc: "whether the reader sees the people agreement"
  attr :services?, :boolean, default: false, doc: "whether the reader sees the utility services"

  # D-98, D-99, D-161 rules 3, 4, 6, 7 and 8, D-188: when an environment made from a template
  # gets what it holds, and when it does not.
  @doc """
  When a preview gets what each card the reader sees sets, and when it does not, behind a
  disclosure.
  """
  @spec previews_limits(map()) :: Phoenix.LiveView.Rendered.t()
  def previews_limits(assigns) do
    ~H"""
    <.disclosure id="previews-limits" title="When a preview gets these, and when it does not">
      <ul class="list-disc space-y-1.5 pl-5 text-sm text-fg-secondary">
        <li :if={@secrets?} id="previews-limits-secrets">
          A preview uses its own value of a secret first. If you set a new value here, EHOS restarts the deployments in the previews that use the secret without a pinned version. You cannot delete a value while a deployment that is in force, or about to be, uses it.
        </li>
        <li :if={@roles? or @people? or @services?} id="previews-limits-off">
          When a person makes a preview, they can turn off {off_said(@roles?, @people?, @services?)} of the environment template for it.
        </li>
        <li :if={@roles?} id="previews-limits-roles">
          EHOS gives a role when the first version runs in the preview. A preview that ran a version before you gave or removed a role keeps the roles it had.
        </li>
        <li :if={@roles?}>
          EHOS skips a role if that version does not declare it, or if the person holds it there already.
        </li>
        <li :if={@roles?}>
          EHOS also skips it if the person has not joined or is disabled, or if the person who gave it can no longer give it.
        </li>
        <li :if={@roles?}>
          A role from this page gives no right to grant roles through the application.
        </li>
        <li :if={@people?} id="previews-limits-people">
          A preview gets the people agreement when a person deploys a version there that asks to read the people, also a preview that exists already.
        </li>
        <li :if={@people?}>
          It does not get it if a people agreement was withdrawn there before, or if the person who agreed no longer manages people.
        </li>
        <li :if={@people?}>
          While a deployment by a pipeline is in force in the preview, or one failed after the active deployment, the application cannot read the people there.
        </li>
        <li :if={@services?} id="previews-limits-services">
          At its next deployment, a preview gets a copy of each service listed here that its version asks for. At that deployment, EHOS withdraws a copy that the preview no longer gets.
        </li>
        <li :if={@services?}>
          EHOS skips a copy if production does not run the service, if the service needs a database, or if the person who added it can no longer deploy it.
        </li>
        <li :if={@services?}>
          EHOS also skips a copy if the service sends data to a host outside the installation that nobody agreed to, or if the person who agreed can no longer approve releases.
        </li>
        <li :if={@services?}>
          A person who can approve the releases of the application agrees to those hosts on the page For you.
        </li>
      </ul>
    </.disclosure>
    """
  end

  defp off_said(roles?, people?, services?) do
    [
      roles? && "the roles",
      people? && "the people agreement",
      services? && "the utility services"
    ]
    |> Enum.filter(& &1)
    |> join_said()
  end

  defp join_said([one]), do: one
  defp join_said([one, two]), do: "#{one} and #{two}"
  defp join_said([one, two, three]), do: "#{one}, #{two} and #{three}"

  @doc """
  The environment templates the tab offers, in the order of their names, each with its `name`,
  its `id`, and the number of `previews`: the application's ephemeral environments made from it
  among `environments`, the environments the page has a tab for.
  """
  @spec templates([map()]) :: [
          %{name: String.t(), id: Ecto.UUID.t(), previews: non_neg_integer()}
        ]
  def templates(environments) do
    made =
      Enum.frequencies_by(Enum.filter(environments, &(&1.type == :ephemeral)), & &1.template_id)

    for template <- Templates.ids_and_names(),
        do: %{name: template.name, id: template.id, previews: Map.get(made, template.id, 0)}
  end

  @doc """
  The environment template the tab shows: the one `given` names, if there is one by that name, or
  else the default (`default/1`).
  """
  @spec chosen([%{name: String.t()}], String.t() | nil) :: String.t() | nil
  def chosen(templates, given) do
    if Enum.any?(templates, &(&1.name == given)), do: given, else: default(templates)
  end

  @doc """
  The template the tab shows when its address names none: the one with the most previews, and of
  those, the first by name. Nil when there is no template.
  """
  @spec default([%{name: String.t(), previews: non_neg_integer()}]) :: String.t() | nil
  def default([]), do: nil
  def default(templates), do: Enum.max_by(templates, & &1.previews, &>=/2).name

  @doc """
  The tab's address for the environment template `name`. The default template has the tab's own
  address, which names no template.
  """
  @spec template_path(map(), [map()], String.t() | nil) :: String.t()
  def template_path(application, templates, name) do
    if is_nil(name) or name == default(templates),
      do: ~p"/applications/#{application.name}?#{[tab: "template-defaults"]}",
      else: ~p"/applications/#{application.name}?#{[tab: "template-defaults", template: name]}"
  end

  defp previews_said(1), do: "1 preview"
  defp previews_said(count), do: "#{count} previews"
end
