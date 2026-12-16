defmodule EhosWeb.InstallationComponents do
  @moduledoc """
  The frame of the installation's pages (D-223): its header and its one row of tabs, from the
  `@object` that `on_mount {EhosWeb.ObjectHooks, :installation}` assigns.

  The header is the installation's on every page, with no path (D-239). A page under a tab, such
  as one shared environment, keeps it, and gets a line of its own under the tabs: a link back to
  the tab, its own name, a switcher to its siblings, and its actions; the row of tabs marks the
  tab it is under.
  """

  use Phoenix.Component
  use EhosWeb, :verified_routes

  import EhosDesign.Components, only: [object_header: 1, object_tabs: 1, level_header: 1]

  @doc """
  The installation's header and tabs. `active` is the id of the tab the page shows or is under.

  ## Examples

      <.installation_frame object={@object} active="resources" />

      <.installation_frame
        object={@object}
        active="resources"
        title={@resource.name}
        back={{"All resources", ~p"/installation/resources"}}
        switcher={@switcher}
      />
  """
  attr :object, :map, required: true, doc: "the `@object` of `EhosWeb.ObjectHooks`"
  attr :active, :string, required: true, doc: "the id of the tab the page shows or is under"

  attr :title, :string,
    default: nil,
    doc: "the name of a page under a tab, in the line under the tabs; none on a tab"

  attr :back, :any,
    default: nil,
    doc: "under a tab, the page above it, as `{label, to}`; required with `title`"

  attr :patch, :boolean, default: false, doc: "whether the same LiveView shows the page above"
  attr :switcher, :map, default: nil, doc: "the siblings, as `<.level_header>` takes them"

  slot :actions, doc: "the actions of the tab, or of the page under it, at the right of its title"

  @spec installation_frame(map()) :: Phoenix.LiveView.Rendered.t()
  def installation_frame(assigns) do
    ~H"""
    <div class="space-y-4">
      <.object_header title={@object.title}>
        <:actions :if={is_nil(@title) and @actions != []}>{render_slot(@actions)}</:actions>
      </.object_header>
      <.object_tabs tabs={@object.tabs} active={@active} />
      <.level_header :if={@title} title={@title} back={@back} patch={@patch} switcher={@switcher}>
        <:actions :if={@actions != []}>{render_slot(@actions)}</:actions>
      </.level_header>
    </div>
    """
  end
end
