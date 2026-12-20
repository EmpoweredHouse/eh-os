defmodule EhosWeb.Layouts do
  @moduledoc """
  Renders the console's shell (D-42, D-223): a menu with the links the signed-in person may follow,
  which a phone opens under one button, and at its foot the account box, whose menu opens the
  account and holds Sign out. Above each page, a banner leads to a page where the person has
  something to do, such as the License page while the installation waits for its registration;
  that page does not show it. Every page shows the flash notices. Someone signed out sees only
  the name, the theme and a way to log in, in a top bar.
  """
  use EhosWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc "The HTML document every page is rendered in: its head, its assets and its body."
  @spec root(map()) :: Phoenix.LiveView.Rendered.t()
  def root(assigns)

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://hexdocs.pm/phoenix/scopes.html)"

  attr :navigation, :list,
    default: [],
    doc: "the links the signed-in person may follow, from `EhosWeb.Navigation`"

  attr :log_in, :boolean,
    default: true,
    doc: "whether someone signed out is offered to log in: not on the pages that log in (#832)"

  attr :theme_toggle, :boolean,
    default: true,
    doc: "whether someone signed out finds the theme in the top bar: not on a page that holds it"

  slot :inner_block, required: true

  @spec app(map()) :: Phoenix.LiveView.Rendered.t()
  def app(assigns) do
    assigns =
      assigns
      |> assign(:person, assigns.current_scope && assigns.current_scope.person)
      |> assign(
        :notices,
        Enum.filter(assigns.navigation, &(&1.group == :notice and not &1.active?))
      )

    ~H"""
    <div class="flex min-h-screen flex-col md:flex-row">
      <aside
        :if={@person}
        id="sidebar"
        class="flex shrink-0 flex-col gap-4 border-b border-line-faint px-3.5 pt-5 pb-4 md:sticky md:top-0 md:h-screen md:w-57 md:gap-5 md:border-r md:border-b-0"
      >
        <div class="flex items-center justify-between gap-3">
          <.lockup />
          <%!-- On a phone the menu opens under one button. --%>
          <button
            id="menu-toggle"
            type="button"
            aria-controls="menu"
            aria-expanded="false"
            class="btn btn-secondary btn-sm md:hidden"
            phx-click={
              JS.toggle_class("max-md:hidden", to: "#menu")
              |> JS.toggle_attribute({"aria-expanded", "true", "false"})
            }
          >
            <.icon name="hero-bars-3" class="size-4" /> Menu
          </button>
        </div>
        <div id="menu" class="flex min-h-0 flex-1 flex-col gap-5 max-md:hidden">
          <nav
            :if={Enum.any?(@navigation, &(&1.group == :main))}
            id="navigation"
            aria-label="Menu"
            class="flex min-h-0 flex-col gap-4 md:mt-1 md:overflow-y-auto"
          >
            <div data-group="main" class="flex flex-col gap-0.5">
              <.menu_link :for={link <- @navigation} :if={link.group == :main} link={link} />
            </div>
            <div
              :if={Enum.any?(@navigation, &(&1.group == :more))}
              data-group="more"
              class="flex flex-col gap-0.5"
            >
              <div class="px-2.5 pb-1.5 font-mono text-[10px] uppercase tracking-[0.08em] text-fg-tertiary">
                More
              </div>
              <.menu_link :for={link <- @navigation} :if={link.group == :more} link={link} />
            </div>
          </nav>
          <div class="md:mt-auto">
            <.account person={@person} navigation={@navigation} />
          </div>
        </div>
      </aside>

      <div class="flex min-w-0 flex-1 flex-col">
        <header class="flex items-center justify-between gap-6 px-5 pt-4.5 pb-4 sm:px-7">
          <%!-- #830: a page of sign-in leads nowhere else, the console included. --%>
          <.lockup :if={!@person} link={@log_in} />
          <div class="ml-auto flex items-center gap-3">
            <.link
              :if={!@person and @log_in}
              id="log-in"
              href={~p"/people/log-in"}
              class="btn btn-secondary btn-sm"
            >
              Sign in
            </.link>
            <.theme_toggle :if={!@person and @theme_toggle} />
          </div>
        </header>

        <main id="main" class="flex-1 px-5 pb-10 sm:px-7">
          <div class={["max-w-5xl space-y-6", !@person && "mx-auto pt-10"]}>
            <section
              :if={@notices != []}
              id="notices"
              aria-label="Notices"
              class="space-y-2"
            >
              <.link
                :for={notice <- @notices}
                id={notice.id}
                navigate={notice.to}
                class="focus-ring flex items-center gap-3 rounded-lg border border-accent-border bg-accent-soft px-4 py-3 text-[13.5px] font-medium text-accent-ink transition-colors duration-200 ease-eh hover:brightness-95"
              >
                <.icon name={notice.icon} class="size-5 shrink-0" />
                <span class="flex-1">{notice.label}</span>
                <.icon name="hero-arrow-right" class="size-4 shrink-0" />
              </.link>
            </section>
            {render_slot(@inner_block)}
          </div>
        </main>
      </div>
    </div>

    <.flash_group flash={@flash} />
    """
  end

  attr :link, :map, required: true

  defp menu_link(assigns) do
    ~H"""
    <.link
      id={@link.id}
      navigate={@link.to}
      aria-current={@link.active? && "page"}
      class={[
        "group flex items-center gap-2.5 rounded-sm border px-2.5 py-2 text-sm transition-colors duration-200",
        @link.active? && "border-line-faint bg-surface-2 font-medium text-fg",
        !@link.active? && "border-transparent text-fg-secondary hover:bg-surface-1 hover:text-fg"
      ]}
    >
      <.icon name={@link.icon} class="size-4 shrink-0 opacity-85" />
      <span>{@link.label}</span>
      <span class={[
        "ml-auto hidden size-1.25 rounded-full bg-accent-ink md:block",
        !@link.active? && "opacity-0"
      ]} />
    </.link>
    """
  end

  attr :link, :boolean, default: true

  # The console's name as text, since whether the marks may be in this repository is open (D-42),
  # and under it the installation's, so that a person with several installations open can tell
  # their consoles apart.
  defp lockup(assigns) do
    assigns = assign(assigns, :installation, Ehos.Installation.display_name())

    ~H"""
    <.link :if={@link} id="lockup" navigate={~p"/"} class="flex min-w-0 flex-col gap-1 px-2.5">
      <.lockup_text installation={@installation} />
    </.link>
    <span :if={!@link} id="lockup" class="flex min-w-0 flex-col gap-1 px-2.5">
      <.lockup_text installation={@installation} />
    </span>
    """
  end

  attr :installation, :string, required: true

  defp lockup_text(assigns) do
    ~H"""
    <span class="flex items-baseline gap-2.5">
      <span class="text-[17px] font-medium tracking-[-0.012em] text-fg">EHOS</span>
      <span class="font-mono text-[9.5px] uppercase tracking-[0.08em] text-fg-tertiary">
        Console
      </span>
    </span>
    <%!-- The whole name wraps rather than being cut: two names alike at the start must differ
    here, on a phone too, where nothing hovers. --%>
    <span
      id="installation-name"
      class="flex min-w-0 items-start gap-1.5 font-mono text-[11px] text-fg-secondary"
    >
      <.icon name="hero-server-stack" class="mt-px size-3.5 shrink-0 text-fg-tertiary" />
      <span class="sr-only">Installation</span>
      <span class="min-w-0 break-all">{@installation}</span>
    </span>
    """
  end

  @doc """
  The browser tab's title: the installation's name before the page's, so that the tabs of several
  installations' consoles differ where a narrow tab still shows its title.
  """
  @spec title_prefix() :: String.t()
  def title_prefix, do: "#{Ehos.Installation.display_name()} · "

  attr :person, :map, required: true
  attr :navigation, :list, required: true

  # Who is signed in, a link to their account and Sign out, in a menu that opens from the foot of
  # the menu (D-223). The account shows its own row of tabs, so the menu does not repeat them: its
  # link opens the first tab the person may open, and is marked on each page of the account.
  defp account(assigns) do
    tabs = Enum.filter(assigns.navigation, &(&1.group == :account))
    assigns = assign(assigns, first: List.first(tabs), here?: Enum.any?(tabs, & &1.active?))

    ~H"""
    <details
      id="account"
      class="group relative"
      phx-click-away={JS.remove_attribute("open", to: "#account")}
    >
      <summary class="flex w-full cursor-pointer list-none items-center gap-2.5 rounded-md border border-line-faint px-2.5 py-2 transition-colors duration-200 hover:border-line-soft hover:bg-surface-2 group-open:border-line-soft group-open:bg-surface-2 [&::-webkit-details-marker]:hidden">
        <span class="flex size-7 shrink-0 items-center justify-center rounded-full border border-line-soft bg-surface-3 font-mono text-[10px] tracking-[0.04em] text-fg-secondary">
          {initials(@person.email)}
        </span>
        <span
          id="signed-in-as"
          class="min-w-0 flex-1 truncate font-mono text-[11px] text-fg-secondary"
        >
          {@person.email}
        </span>
        <.icon name="hero-chevron-up-down" class="size-3.5 shrink-0 text-fg-tertiary" />
      </summary>
      <div class="absolute top-[calc(100%+8px)] right-0 left-0 z-40 rounded-md border border-line-soft bg-surface-2 p-1.25 md:top-auto md:bottom-[calc(100%+8px)]">
        <%!-- Marked with a hairline and surface-3, as the menu marks its link: surface-3 alone is
             close to the menu's own surface-2 in the light theme. --%>
        <.link
          :if={@first}
          id="account-open"
          navigate={@first.to}
          aria-current={@here? && "page"}
          class={[
            "flex items-center gap-2.5 rounded-sm border px-2.25 py-2 text-[13px] transition-colors duration-200 hover:bg-surface-3 hover:text-fg",
            @here? && "border-line-soft bg-surface-3 font-medium text-fg",
            !@here? && "border-transparent text-fg-secondary"
          ]}
        >
          <.icon name="hero-user-circle" class="size-4" /> Account
        </.link>
        <.link
          id="log-out"
          href={~p"/people/log-out"}
          method="delete"
          class="mt-1 flex items-center gap-2.5 rounded-sm border-t border-line-faint px-2.25 py-2.25 text-[13px] text-error-ink transition-colors duration-200 hover:bg-error-soft"
        >
          <.icon name="hero-arrow-right-start-on-rectangle" class="size-4" /> Sign out
        </.link>
      </div>
    </details>
    """
  end

  defp initials(email) do
    email |> String.split("@") |> hd() |> String.slice(0, 2) |> String.upcase()
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  @spec flash_group(map()) :: Phoenix.LiveView.Rendered.t()
  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite" class="fixed top-4 right-4 z-50 flex flex-col gap-2">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={show(".phx-client-error #client-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={show(".phx-server-error #server-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  The colour theme: the system's, light or dark, as a segmented control.

  `priv/static/js/theme.js` sets `data-theme` on `<html>`, or removes it to follow the system, which
  is how the design system selects its themes. It runs before the page paints.
  """
  @spec theme_toggle(map()) :: Phoenix.LiveView.Rendered.t()
  def theme_toggle(assigns) do
    # Each segment; the chosen one is raised by a variant on the theme `<html>` carries.
    assigns =
      assign(
        assigns,
        :segment,
        "flex cursor-pointer rounded-sm border border-transparent p-1.25 text-fg-tertiary " <>
          "transition-colors duration-200 hover:text-fg"
      )

    ~H"""
    <div
      id="theme-toggle"
      role="group"
      aria-label="Colour theme"
      class="inline-flex gap-0.5 rounded-md border border-line-faint bg-surface-1 p-0.75"
    >
      <button
        type="button"
        class={[
          @segment,
          "[:root:not([data-theme])_&]:border-line-soft [:root:not([data-theme])_&]:bg-surface-3 [:root:not([data-theme])_&]:text-fg"
        ]}
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
        aria-label="Follow the system"
        title="Follow the system"
      >
        <.icon name="hero-computer-desktop-micro" class="size-4" />
      </button>

      <button
        type="button"
        class={[
          @segment,
          "[[data-theme=light]_&]:border-line-soft [[data-theme=light]_&]:bg-surface-3 [[data-theme=light]_&]:text-fg"
        ]}
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
        aria-label="Light"
        title="Light"
      >
        <.icon name="hero-sun-micro" class="size-4" />
      </button>

      <button
        type="button"
        class={[
          @segment,
          "[[data-theme=dark]_&]:border-line-soft [[data-theme=dark]_&]:bg-surface-3 [[data-theme=dark]_&]:text-fg"
        ]}
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
        aria-label="Dark"
        title="Dark"
      >
        <.icon name="hero-moon-micro" class="size-4" />
      </button>
    </div>
    """
  end
end
