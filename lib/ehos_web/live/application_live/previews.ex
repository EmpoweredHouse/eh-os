defmodule EhosWeb.ApplicationLive.Previews do
  @moduledoc """
  The frame of an application's Previews tab (`EhosWeb.ApplicationLive`, `?tab=template-defaults`):
  the environment template the tab shows, chosen from a segmented control that counts the previews
  made from each; one sentence on what the tab sets; and, under the cards of
  `EhosWeb.ApplicationLive.Secrets`, `EhosWeb.ApplicationLive.TemplateEntries` and
  `EhosWeb.ApplicationLive.ServiceEntries`, when a preview does not get what they set (#2386).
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
        A new preview of {@application.name} made from <span class="font-mono">{@template}</span>
        gets what this page sets. Production never gets it.
      </p>
    </div>
    """
  end

  attr :people?, :boolean, default: false, doc: "whether the reader sees the people agreement"
  attr :roles?, :boolean, default: false, doc: "whether the reader sees the role entries"

  @doc "When a preview does not get what the tab sets, behind a disclosure."
  @spec previews_limits(map()) :: Phoenix.LiveView.Rendered.t()
  # D-161, rules 3, 4, 6, 7 and 8: what an environment made from a template skips, and when.
  def previews_limits(assigns) do
    ~H"""
    <.disclosure id="previews-limits" title="When a preview does not get these">
      <ul class="list-disc space-y-1.5 pl-5 text-sm text-fg-secondary">
        <li>The person who made the preview turned these off for it.</li>
        <li :if={@roles?}>
          The version in the preview does not declare the role, or the person holds it there already.
        </li>
        <li :if={@roles?}>
          The person has not joined yet or is disabled, or the person who gave the role can no longer give it.
        </li>
        <li :if={@roles?}>
          A role from this page gives no right to grant roles through the application.
        </li>
        <li :if={@people?}>
          Someone withdrew the agreement to read the people in that preview before, or the person who agreed no longer manages people.
        </li>
        <li :if={@people?}>
          While a deployment by a pipeline is in force in the preview, or one failed after the active deployment, the application cannot read the people there.
        </li>
        <li>
          A preview that runs a version already keeps what it got. A change here applies to new previews.
        </li>
      </ul>
    </.disclosure>
    """
  end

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

    for template <- Templates.list_templates(),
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
