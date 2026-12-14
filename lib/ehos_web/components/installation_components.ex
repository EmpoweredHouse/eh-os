defmodule EhosWeb.InstallationComponents do
  @moduledoc """
  The frame of the installation's pages (D-223): its header and its one row of tabs, from the
  `@object` that `on_mount {EhosWeb.ObjectHooks, :installation}` assigns.

  A tab of the installation has its name as the title and no path. A page under a tab, such as one
  shared environment, has its own name as the title, the path to it above, and a switcher to its
  siblings; the row of tabs marks the tab it is under.
  """

  use Phoenix.Component
  use EhosWeb, :verified_routes

  import EhosDesign.Components, only: [object_header: 1, object_tabs: 1]

  @doc """
  The installation's header and tabs. `active` is the id of the tab the page shows or is under.

  ## Examples

      <.installation_frame object={@object} active="resources" />

      <.installation_frame
        object={@object}
        active="resources"
        title={@resource.name}
        path={[{"Resources", ~p"/installation/resources"}]}
        switcher={@switcher}
      />
  """
  attr :object, :map, required: true, doc: "the `@object` of `EhosWeb.ObjectHooks`"
  attr :active, :string, required: true, doc: "the id of the tab the page shows or is under"

  attr :title, :string,
    default: nil,
    doc: "the page's own name, under a tab; the installation's by default"

  attr :path, :list, default: [], doc: "the tab above a page under it, as `{label, to}`"
  attr :switcher, :map, default: nil, doc: "the siblings, as `<.object_header>` takes them"
  attr :tabs, :list, default: nil, doc: "the object's tabs, changed by the page, such as to patch"

  slot :actions, doc: "the actions of the page, at the right of the title"

  @spec installation_frame(map()) :: Phoenix.LiveView.Rendered.t()
  def installation_frame(assigns) do
    assigns =
      assign(assigns,
        shown_title: assigns.title || assigns.object.title,
        shown_path:
          if(assigns.path == [],
            do: [],
            else: [{"Installation", first_tab(assigns.object)} | assigns.path]
          ),
        shown_tabs: assigns.tabs || assigns.object.tabs
      )

    ~H"""
    <div class="space-y-4">
      <.object_header title={@shown_title} path={@shown_path} switcher={@switcher}>
        <:actions :if={@actions != []}>{render_slot(@actions)}</:actions>
      </.object_header>
      <.object_tabs tabs={@shown_tabs} active={@active} />
    </div>
    """
  end

  # The installation leads to the first tab the person may open, as the menu does.
  defp first_tab(%{tabs: [first | _others]}), do: first.to
end
