defmodule EhosWeb.CoreComponents do
  @moduledoc """
  Provides the console's core UI components: flashes, buttons, inputs, headers, sections, tables,
  lists, badges, notices and icons, imported into every page by `use EhosWeb, :html`.

  At first glance, this module may seem daunting, but its goal is to provide
  core building blocks for your application, such as tables, forms, and
  inputs. The components consist mostly of markup and are well-documented
  with doc strings and declarative assigns. You may customize and style
  them in any way you want, based on your application growth and needs.

  The foundation for styling is Tailwind CSS, a utility-first CSS framework,
  augmented with daisyUI, a Tailwind CSS plugin that provides UI components
  and themes. Both are styled from the EmpoweredHouse design system's tokens
  (D-42): utilities such as `bg-surface-1`, `text-fg-secondary` and
  `border-line-faint` name them, and `docs/DESIGN.md` says how to use them.
  Here are useful references:

    * [daisyUI](https://daisyui.com/docs/intro/) - a good place to get
      started and see the available components.

    * [Tailwind CSS](https://tailwindcss.com) - the foundational framework
      we build on. You will use it for layout, sizing, flexbox, grid, and
      spacing.

    * [Heroicons](https://heroicons.com) - see `icon/1` for usage.

    * [Phoenix.Component](https://hexdocs.pm/phoenix_live_view/Phoenix.Component.html) -
      the component system used by Phoenix. Some components, such as `<.link>`
      and `<.form>`, are defined there.

  """
  use Phoenix.Component
  use Gettext, backend: EhosWeb.Gettext

  alias Phoenix.HTML.Form
  alias Phoenix.LiveView.JS

  @doc """
  Renders flash notices.

  ## Examples

      <.flash kind={:info} flash={@flash} />
      <.flash kind={:info} phx-mounted={show("#flash")}>Welcome Back!</.flash>
  """
  attr :id, :string, doc: "the optional id of flash container"
  attr :flash, :map, default: %{}, doc: "the map of flash messages to display"
  attr :title, :string, default: nil
  attr :kind, :atom, values: [:info, :error], doc: "used for styling and flash lookup"
  attr :rest, :global, doc: "the arbitrary HTML attributes to add to the flash container"

  slot :inner_block, doc: "the optional inner block that renders the flash message"

  @spec flash(map()) :: Phoenix.LiveView.Rendered.t()
  def flash(assigns) do
    assigns = assign_new(assigns, :id, fn -> "flash-#{assigns.kind}" end)

    ~H"""
    <div
      :if={msg = render_slot(@inner_block) || Phoenix.Flash.get(@flash, @kind)}
      id={@id}
      phx-click={JS.push("lv:clear-flash", value: %{key: @kind}) |> hide("##{@id}")}
      role="alert"
      class="w-80 sm:w-96"
      {@rest}
    >
      <div class={[
        "flex gap-3 rounded-md border bg-surface-2 px-3.5 py-3 text-[13.5px] leading-snug text-fg",
        @kind == :info && "border-line-soft",
        @kind == :error && "border-error-border"
      ]}>
        <.icon
          :if={@kind == :info}
          name="hero-information-circle"
          class="size-5 shrink-0 text-fg-tertiary"
        />
        <.icon
          :if={@kind == :error}
          name="hero-exclamation-circle"
          class="size-5 shrink-0 text-error-ink"
        />
        <div class="min-w-0 flex-1 text-wrap">
          <p :if={@title} class="font-medium">{@title}</p>
          <p class={@title && "text-fg-secondary"}>{msg}</p>
        </div>
        <button
          type="button"
          class="group self-start cursor-pointer text-fg-tertiary hover:text-fg"
          aria-label={gettext("close")}
        >
          <.icon name="hero-x-mark" class="size-4" />
        </button>
      </div>
    </div>
    """
  end

  @doc """
  Renders a button with navigation support.

  ## Examples

      <.button>Send!</.button>
      <.button phx-click="go" variant="primary">Send!</.button>
      <.button navigate={~p"/"}>Home</.button>

  One primary action per view. Without a variant a button is secondary: a raised surface with a
  hairline. `danger` is a secondary one in the error colour, for what removes something for good,
  as signing out is in the account menu. With a variant, `class` adds to it, a size say; without
  one, it is the whole class.
  """
  attr :rest, :global, include: ~w(href navigate patch method download name value disabled)
  attr :class, :any, default: nil
  attr :variant, :string, values: ~w(primary danger)
  slot :inner_block, required: true

  @spec button(map()) :: Phoenix.LiveView.Rendered.t()
  def button(%{rest: rest} = assigns) do
    variants = %{
      "primary" => "btn-primary",
      # ehos_design's .btn-secondary comes after the utilities in their layer, so its border and
      # hover are taken over with `!`.
      "danger" => "btn-secondary border-error-border! text-error-ink hover:bg-error-soft!",
      nil => "btn-secondary"
    }

    assigns =
      assign(
        assigns,
        :class,
        case {assigns[:variant], assigns.class} do
          {nil, nil} -> ["btn", "btn-secondary"]
          {nil, class} -> class
          {variant, class} -> ["btn", Map.fetch!(variants, variant), class]
        end
      )

    if rest[:href] || rest[:navigate] || rest[:patch] do
      ~H"""
      <.link class={@class} {@rest}>
        {render_slot(@inner_block)}
      </.link>
      """
    else
      ~H"""
      <button class={@class} {@rest}>
        {render_slot(@inner_block)}
      </button>
      """
    end
  end

  @doc """
  Renders an input with label and error messages.

  A `Phoenix.HTML.FormField` may be passed as argument,
  which is used to retrieve the input name, id, and values.
  Otherwise all attributes may be passed explicitly.

  ## Types

  This function accepts all HTML input types, considering that:

    * You may also set `type="select"` to render a `<select>` tag

    * `type="checkbox"` is used exclusively to render boolean values

    * For live file uploads, see `Phoenix.Component.live_file_input/1`

  See https://developer.mozilla.org/en-US/docs/Web/HTML/Element/input
  for more information. Unsupported types, such as hidden and radio,
  are best written directly in your templates.

  ## Examples

      <.input field={@form[:email]} type="email" />
      <.input name="my-input" errors={["oh no!"]} />
  """
  attr :id, :any, default: nil
  attr :name, :any
  attr :label, :string, default: nil
  attr :value, :any

  attr :type, :string,
    default: "text",
    values: ~w(checkbox color date datetime-local email file month number password
               search select tel text textarea time url week)

  attr :field, Phoenix.HTML.FormField,
    doc: "a form field struct retrieved from the form, for example: @form[:email]"

  attr :errors, :list, default: []
  attr :checked, :boolean, doc: "the checked flag for checkbox inputs"
  attr :prompt, :string, default: nil, doc: "the prompt for select inputs"
  attr :options, :list, doc: "the options to pass to Phoenix.HTML.Form.options_for_select/2"
  attr :multiple, :boolean, default: false, doc: "the multiple flag for select inputs"
  attr :class, :string, default: nil, doc: "the input class to use over defaults"
  attr :error_class, :string, default: nil, doc: "the input error class to use over defaults"

  attr :rest, :global,
    include: ~w(accept autocomplete capture cols disabled form list max maxlength min minlength
                multiple pattern placeholder readonly required rows size step)

  @spec input(map()) :: Phoenix.LiveView.Rendered.t()
  def input(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    errors = if Phoenix.Component.used_input?(field), do: field.errors, else: []

    assigns
    |> assign(field: nil, id: assigns.id || field.id)
    |> assign(:errors, Enum.map(errors, &translate_error(&1)))
    |> assign_new(:name, fn -> if assigns.multiple, do: field.name <> "[]", else: field.name end)
    |> assign_new(:value, fn -> field.value end)
    |> input()
  end

  def input(%{type: "checkbox"} = assigns) do
    assigns =
      assign_new(assigns, :checked, fn ->
        Form.normalize_value("checkbox", assigns[:value])
      end)

    ~H"""
    <div class="fieldset mb-2">
      <label>
        <input type="hidden" name={@name} value="false" disabled={@rest[:disabled]} />
        <span class="label">
          <input
            type="checkbox"
            id={@id}
            name={@name}
            value="true"
            checked={@checked}
            class={@class || "checkbox checkbox-sm"}
            {@rest}
          />{@label}
        </span>
      </label>
      <.field_errors id={@id && "#{@id}-errors"} errors={@errors} />
    </div>
    """
  end

  def input(%{type: "select"} = assigns) do
    ~H"""
    <div class="fieldset mb-2">
      <label>
        <span :if={@label} class="label mb-1">{@label}</span>
        <select
          id={@id}
          name={@name}
          class={[@class || "w-full select", @errors != [] && (@error_class || "select-error")]}
          multiple={@multiple}
          {@rest}
        >
          <option :if={@prompt} value="">{@prompt}</option>
          {Form.options_for_select(@options, @value)}
        </select>
      </label>
      <.field_errors id={@id && "#{@id}-errors"} errors={@errors} />
    </div>
    """
  end

  def input(%{type: "textarea"} = assigns) do
    ~H"""
    <div class="fieldset mb-2">
      <label>
        <span :if={@label} class="label mb-1">{@label}</span>
        <textarea
          id={@id}
          name={@name}
          class={[
            @class || "w-full textarea",
            @errors != [] && (@error_class || "textarea-error")
          ]}
          {@rest}
        >{Form.normalize_value("textarea", @value)}</textarea>
      </label>
      <.field_errors id={@id && "#{@id}-errors"} errors={@errors} />
    </div>
    """
  end

  # All other inputs text, datetime-local, url, password, etc. are handled here...
  def input(assigns) do
    ~H"""
    <div class="fieldset mb-2">
      <label>
        <span :if={@label} class="label mb-1">{@label}</span>
        <input
          type={@type}
          name={@name}
          id={@id}
          value={Form.normalize_value(@type, @value)}
          class={[
            @class || "w-full input",
            @errors != [] && (@error_class || "input-error")
          ]}
          {@rest}
        />
      </label>
      <.field_errors id={@id && "#{@id}-errors"} errors={@errors} />
    </div>
    """
  end

  @doc """
  The errors of a field, or of a group of fields, under it. An input names them `<its id>-errors`,
  so a test finds the error of one field (#1215).
  """
  attr :id, :string, default: nil
  attr :errors, :list, required: true
  attr :class, :string, default: nil

  @spec field_errors(map()) :: Phoenix.LiveView.Rendered.t()
  def field_errors(assigns) do
    ~H"""
    <div :if={@errors != []} id={@id} class={@class}>
      <p :for={msg <- @errors} class="mt-1.5 flex gap-2 items-center text-[13px] text-error-ink">
        <.icon name="hero-exclamation-circle" class="size-4" />
        {msg}
      </p>
    </div>
    """
  end

  @doc """
  A link to a page of EHOS's documentation, `path` under `docs/`, as it is at the version that runs
  (`EhosWeb.Docs`). It opens beside the console.

      <.docs_link path="architecture/operation/promotion.md">How promotion works</.docs_link>
  """
  attr :path, :string, required: true
  attr :rest, :global
  slot :inner_block, required: true

  @spec docs_link(map()) :: Phoenix.LiveView.Rendered.t()
  def docs_link(assigns) do
    ~H"""
    <a
      href={EhosWeb.Docs.url(@path)}
      target="_blank"
      rel="noopener noreferrer"
      class="underline"
      {@rest}
    >
      <%!-- Inline, so a long title wraps in a narrow card rather than leaving it. --%>
      <.icon name="hero-book-open" class="mr-1 size-3.5 align-[-0.15em]" />{render_slot(@inner_block)}
    </a>
    """
  end

  @doc """
  Renders a header with title.
  """
  slot :inner_block, required: true
  slot :subtitle
  slot :actions

  @spec header(map()) :: Phoenix.LiveView.Rendered.t()
  def header(assigns) do
    ~H"""
    <header class={[@actions != [] && "flex items-center justify-between gap-6", "pb-2"]}>
      <div>
        <h1 class="text-[21px] font-medium leading-tight tracking-[-0.018em] text-fg">
          {render_slot(@inner_block)}
        </h1>
        <p :if={@subtitle != []} class="mt-1 text-[13px] text-fg-tertiary">
          {render_slot(@subtitle)}
        </p>
      </div>
      <div class="flex-none">{render_slot(@actions)}</div>
    </header>
    """
  end

  @doc """
  A section of a page: its heading, the sentence under it that says what the section shows, and
  what it holds (`docs/DESIGN.md`, "A section says what it shows"). The sentence is required, so
  no section is left without one (#760); its id is `<id>-explained` unless `explained` names
  another. `:actions` sits beside the heading.

  ## Examples

      <.section id="secrets" title="Secrets">
        <:description>The secrets ledger gets in staging, by name and version.</:description>
        <:actions><.button id="new-secret">Set a secret</.button></:actions>
        <.table id="secrets-list" rows={@secrets}>...</.table>
      </.section>
  """
  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :explained, :string, default: nil, doc: "the sentence's id, `<id>-explained` by default"

  slot :description, required: true
  slot :actions
  slot :inner_block

  @spec section(map()) :: Phoenix.LiveView.Rendered.t()
  def section(assigns) do
    ~H"""
    <section id={@id} class="space-y-3">
      <div class={[@actions != [] && "flex flex-wrap items-center justify-between gap-x-6 gap-y-2"]}>
        <h2 class="text-base font-medium tracking-[-0.012em] text-fg">{@title}</h2>
        {render_slot(@actions)}
      </div>
      <p id={@explained || "#{@id}-explained"} class="text-sm">{render_slot(@description)}</p>
      {render_slot(@inner_block)}
    </section>
    """
  end

  @doc """
  The head of an object's page: the path to it above, its title, and its actions at the right
  (`docs/DESIGN.md`, "The console's layout"). `<.object_tabs>` goes under it.

  `path` is a list of `{label, to}`, from the outermost. `switcher` makes the title a menu to the
  title's siblings, on the page of a level under a tab such as one environment, whose siblings are
  the other environments of its application. The header of the application, the installation or
  the account has no switcher:

    - `sections`: a list of `{label, items}`, production first; each item is a map with `:id`,
      `:label`, `:to`, and optionally `:state` and `:variant` (`:live`, `:neutral` or `:error`,
      as `EhosDesign.Components.badge/1` takes it), shown as a badge on its row;
    - `current`: the id of the item this page shows;
    - `all`: `{label, to}`, the last row, to the full list.

  The ids are `object-header`, `object-path`, `object-switcher` and `object-switcher-<item id>`,
  with `object-switcher-all` for the last row.

  ## Examples

      <.object_header title={@application.name} path={[{"Applications", ~p"/applications"}]}>
        <:actions><.button id="deploy">Deploy</.button></:actions>
      </.object_header>
      <.object_tabs tabs={@object.tabs} active="overview" />

  The page of one environment, under the tab Environments of its application:

      <.object_header
        title={@environment.name}
        path={[{"Applications", ~p"/applications"}, {@application.name, ~p"/applications/billing"}]}
        switcher={%{
          sections: [
            {"Production", [%{id: "production", label: "production", to: ~p"/environments/production", state: "Running", variant: :live}]},
            {"Previews", [%{id: "pr-12", label: "pr-12", to: ~p"/environments/pr-12", state: "Failed", variant: :error}]}
          ],
          current: @environment.name,
          all: {"All environments", ~p"/environments"}
        }}
      />
  """
  attr :title, :string, required: true
  attr :path, :list, default: [], doc: "the pages above this one, as `{label, to}`"

  attr :switcher, :map,
    default: nil,
    doc: "the title's siblings: `%{sections: [{label, items}], current: id, all: {label, to}}`"

  slot :actions, doc: "the actions of the object, at the right of the title"

  @spec object_header(map()) :: Phoenix.LiveView.Rendered.t()
  def object_header(assigns) do
    ~H"""
    <header id="object-header" class="space-y-1.5">
      <nav :if={@path != []} id="object-path" aria-label="Path" class="text-[12.5px] text-fg-tertiary">
        <%= for {{label, to}, index} <- Enum.with_index(@path) do %>
          <span :if={index > 0} aria-hidden="true" class="px-1">›</span>
          <.link navigate={to} class="hover:text-fg">{label}</.link>
        <% end %>
      </nav>
      <%!-- As tall as a button (ehos_design's field size, 35 px), so that the tabs under it stay in
           place whether or not a tab has actions. If the button's height changes, change this too.
           A title too long to sit beside the actions puts them on the next line, and breaks where
           it must, as a long address does on a narrow screen. --%>
      <div class="flex min-h-9 flex-wrap items-start justify-between gap-x-6 gap-y-3">
        <h1 class="min-w-0 text-[21px] font-medium leading-tight tracking-[-0.018em] text-fg [overflow-wrap:anywhere]">
          <%= if @switcher do %>
            <.object_switcher title={@title} switcher={@switcher} />
          <% else %>
            {@title}
          <% end %>
        </h1>
        <div :if={@actions != []} class="ml-auto flex flex-none items-center gap-2">
          {render_slot(@actions)}
        </div>
      </div>
    </header>
    """
  end

  attr :title, :string, required: true
  attr :switcher, :map, required: true

  # A native `<details>`, so it opens from the keyboard and without a script.
  defp object_switcher(assigns) do
    ~H"""
    <details
      id="object-switcher"
      class="group relative inline-block"
      phx-click-away={JS.remove_attribute("open", to: "#object-switcher")}
    >
      <summary class="inline-flex cursor-pointer list-none items-center gap-1.5 [&::-webkit-details-marker]:hidden">
        {@title}
        <.icon name="hero-chevron-up-down" class="size-4 text-fg-tertiary" />
      </summary>
      <div class="absolute top-[calc(100%+6px)] left-0 z-40 w-72 rounded-md border border-line-soft bg-surface-2 p-1.25 text-[13px] font-normal tracking-normal">
        <div :for={{label, items} <- @switcher.sections} data-section={label} class="py-1">
          <div class="px-2.25 pt-1 pb-1.5 font-mono text-[10px] uppercase tracking-[0.08em] text-fg-tertiary">
            {label}
          </div>
          <.link
            :for={item <- items}
            id={"object-switcher-#{item.id}"}
            navigate={item.to}
            aria-current={item.id == @switcher.current && "page"}
            class={[
              "flex items-center justify-between gap-3 rounded-sm px-2.25 py-2 text-fg-secondary transition-colors duration-200 hover:bg-surface-3 hover:text-fg",
              item.id == @switcher.current && "bg-surface-3 text-fg"
            ]}
          >
            <span class="min-w-0 truncate">{item.label}</span>
            <EhosDesign.Components.badge
              :if={Map.get(item, :state)}
              variant={Map.get(item, :variant, :neutral)}
              inline
            >
              {item.state}
            </EhosDesign.Components.badge>
          </.link>
        </div>
        <.link
          :if={@switcher[:all]}
          id="object-switcher-all"
          navigate={elem(@switcher.all, 1)}
          class="mt-1 flex border-t border-line-faint px-2.25 pt-2.5 pb-2 text-fg-secondary hover:text-fg"
        >
          {elem(@switcher.all, 0)}
        </.link>
      </div>
    </details>
    """
  end

  @doc """
  The one row of tabs of an object, under `<.object_header>`; on a phone the row scrolls. `tabs`
  are those of `@object.tabs`, which `EhosWeb.ObjectHooks` assigns: a list of maps with `:id`,
  `:label` and `:to`. A page may set `:patch` to `true` on a tab that the same LiveView shows, so
  that it patches rather than mounts again; `EhosWeb.Objects` sets it on none. `active` is the id
  of the tab this page shows. Each tab's id is `object-tab-<id>`.

  ## Examples

      <.object_tabs tabs={@object.tabs} active="secrets" />
  """
  attr :tabs, :list, required: true
  attr :active, :string, default: nil, doc: "the id of the tab this page shows"

  @spec object_tabs(map()) :: Phoenix.LiveView.Rendered.t()
  def object_tabs(assigns) do
    ~H"""
    <nav
      id="object-tabs"
      aria-label="Tabs"
      class="-mx-5 flex gap-1 overflow-x-auto border-b border-line-faint px-5 sm:-mx-7 sm:px-7"
    >
      <%= for tab <- @tabs do %>
        <.link
          :if={Map.get(tab, :patch, false)}
          id={"object-tab-#{tab.id}"}
          patch={tab.to}
          aria-current={tab.id == @active && "page"}
          class={object_tab_class(tab.id == @active)}
        >
          {tab.label}
        </.link>
        <.link
          :if={!Map.get(tab, :patch, false)}
          id={"object-tab-#{tab.id}"}
          navigate={tab.to}
          aria-current={tab.id == @active && "page"}
          class={object_tab_class(tab.id == @active)}
        >
          {tab.label}
        </.link>
      <% end %>
    </nav>
    """
  end

  defp object_tab_class(active?) do
    [
      "-mb-px shrink-0 whitespace-nowrap border-b-2 px-2.5 py-2.5 text-[13.5px] transition-colors duration-200",
      if(active?,
        do: "border-accent-ink font-medium text-fg",
        else: "border-transparent text-fg-secondary hover:text-fg"
      )
    ]
  end

  @doc """
  A list as a card (`docs/DESIGN.md`, "Lists"). Its head holds the title, one sentence, the search
  and the actions, which stay on the title's line in a card of 28rem or more (`ehos_design`'s
  `.eh-card-head`). Under the head come
  `:notice`, for what holds for the whole card, and `:form`, the form that adds a row, or the filters of a list read
  only on request. Then the
  body, the table, or `:empty` when `count` is 0, and `:foot`, a link such as "Show all (N)".

  `count` is the number of rows. Past 8, and when `search` names an event, the head has a search
  field, `<id>-search`, beside the actions. In a card narrower than 56rem, as on a laptop with a
  side panel open or on a phone, the field takes the last line of the head, so that the sentence
  keeps about 40 characters on a line and the buttons keep their place beside the title. In a card
  narrower than 28rem the buttons take a line of their own under the sentence too. It sends
  that event with the text as `query`; `query` holds what it shows.

  The ids are `id`, `<id>-explained` for the sentence, `<id>-empty` and `<id>-foot`.

  ## Examples

      <.table_card id="secrets" title="Secrets" count={length(@secrets)}>
        <:description>The secrets that billing reads in staging.</:description>
        <:actions><.button id="set-secret">Set a secret</.button></:actions>
        <:empty>No secrets. A secret shows here when a person sets one.</:empty>
        <.table id="secrets-table" rows={@secrets}>...</.table>
      </.table_card>
  """
  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :count, :integer, required: true, doc: "the number of rows the card lists"
  attr :search, :string, default: nil, doc: "the event a search past 8 rows sends"
  attr :query, :string, default: "", doc: "what the search field holds"

  slot :description, required: true
  slot :actions
  slot :notice
  slot :form
  slot :empty, required: true
  slot :foot
  slot :inner_block, required: true

  @spec table_card(map()) :: Phoenix.LiveView.Rendered.t()
  def table_card(assigns) do
    ~H"""
    <div
      id={@id}
      role="region"
      aria-labelledby={"#{@id}-title"}
      class="@container rounded-lg border border-line-faint bg-surface-1"
    >
      <%!-- The search sits in the head beside the actions. In a card narrower than 56rem it takes
           a line of its own under the sentence, and the actions keep their place beside the title:
           beside a field of 14rem and the actions, the sentence would get a column of a few
           words. In a card narrower than 28rem the actions take a line of their own under the
           sentence too, for the same reason. The card's width decides, not the window's, as a
           side panel narrows the card. --%>
      <div class="eh-card-head @max-4xl:flex-wrap">
        <div class="eh-card-head-text @max-4xl:basis-0">
          <h2 id={"#{@id}-title"} class="text-base font-medium tracking-[-0.012em] text-fg">
            {@title}
          </h2>
          <p id={"#{@id}-explained"} class="mt-0.5 text-sm text-fg-secondary">
            {render_slot(@description)}
          </p>
        </div>
        <form
          :if={searchable?(assigns)}
          id={"#{@id}-search"}
          phx-change={@search}
          phx-submit={@search}
          role="search"
          class="@max-4xl:order-last @max-4xl:basis-full @4xl:ml-auto"
        >
          <input
            type="search"
            name="query"
            value={@query}
            aria-label={"Search #{String.downcase(@title)}"}
            phx-debounce="300"
            class="input input-sm w-full @4xl:w-56"
          />
        </form>
        <div :if={@actions != []} class="eh-card-head-actions @max-md:basis-full">
          {render_slot(@actions)}
        </div>
      </div>
      <div :if={@notice != []} class="border-t border-line-faint px-4 py-3">
        {render_slot(@notice)}
      </div>
      <%!-- A form opened by a button in the head starts hidden: so does its band. --%>
      <div :if={@form != []} class="border-t border-line-faint px-4 py-3 has-[>.hidden]:hidden">
        {render_slot(@form)}
      </div>
      <%!-- A `<.table>` in the body draws no panel of its own: the card is its panel. --%>
      <div
        :if={@count > 0}
        class="border-t border-line-faint [&>div]:rounded-none [&>div]:border-0 [&>div]:bg-transparent"
      >
        {render_slot(@inner_block)}
      </div>
      <p
        :if={@count == 0}
        id={"#{@id}-empty"}
        class="border-t border-line-faint px-4 py-3.5 text-sm text-fg-secondary"
      >
        {render_slot(@empty)}
      </p>
      <div :if={@foot != []} id={"#{@id}-foot"} class="border-t border-line-faint px-4 py-3 text-sm">
        {render_slot(@foot)}
      </div>
    </div>
    """
  end

  # Past 8 rows, or while a query narrows them, so the field is not gone under the text typed.
  defp searchable?(%{search: search, count: count, query: query}),
    do: is_binary(search) and (count > 8 or query != "")

  @doc """
  Renders a table with generic styling.

  `:empty` is what the table says when it has no rows, in place of a row. `loading` shows
  placeholder rows instead, while what fills the table is still being read, so the page does not
  jump when it arrives. `align="middle"` centres the cells of a row on each other, for rows that
  hold a control taller than a line of text.

  `:detail` is what a row opens in a row of its own under it, the table's whole width, for what is
  too long for a cell (#1209). Each row and its detail are then a `<tbody>` of their own, with the
  row's id, and the detail row, `<row id>-detail`, starts hidden: `<.detail_toggle>` in a cell of
  the row opens and closes it. Such a table needs a row id, for its toggles to name, and takes
  neither `loading`, since in a stream LiveView would keep the placeholder rows once loaded, nor
  `row_link`, since the row opens with its toggle instead.

  `row_link` makes a row open its object, as docs/DESIGN.md, "Lists", asks: given a row, it gives
  `{:navigate, path}`, `{:patch, path}`, or `nil` for a row that opens nothing. The row's last cell
  then holds a link with a chevron, `<row id>-open`, which covers the whole row, so a click or a
  tap anywhere on the row follows it. A link or a button in another cell stays above it and does
  its own action, and so does text with a `title`, whose tooltip still shows. `row_label` gives the
  link's name, which a screen reader reads, such as "Promotion of billing to production"; such a
  table also needs a row id. A row needs no "Open" link of its own.

  ## Examples

      <.table id="users" rows={@users}>
        <:col :let={user} label="id">{user.id}</:col>
        <:col :let={user} label="username">{user.username}</:col>
        <:empty>No users yet.</:empty>
      </.table>
  """
  attr :id, :string, required: true
  attr :rows, :list, required: true
  attr :row_id, :any, default: nil, doc: "the function for generating the row id"

  attr :row_link, :any,
    default: nil,
    doc: "given a row, `{:navigate, path}` or `{:patch, path}` that the row opens, or `nil`"

  attr :row_label, :any, default: nil, doc: "given a row, the name of the link that opens it"

  attr :loading, :boolean,
    default: false,
    doc: "shows placeholder rows in place of the rows, hiding any already shown"

  attr :align, :string, values: ~w(top middle), default: "top"

  attr :row_item, :any,
    default: &Function.identity/1,
    doc: "the function for mapping each row before calling the :col and :action slots"

  slot :col, required: true do
    attr :label, :string
  end

  slot :action, doc: "the slot for showing user actions in the last table column"
  slot :empty, doc: "what the table says when it has no rows"
  slot :detail, doc: "what a row opens in a row of its own under it, given the row's item"

  @spec table(map()) :: Phoenix.LiveView.Rendered.t()
  def table(assigns) do
    assigns =
      with %{rows: %Phoenix.LiveView.LiveStream{}} <- assigns do
        assign(assigns, row_id: assigns.row_id || fn {id, _item} -> id end)
      end

    assigns =
      assign(assigns,
        th_class: table_head_class(),
        td_class: [
          table_cell_class(),
          if(assigns.align == "middle", do: "align-middle", else: "align-top")
        ],
        span:
          length(assigns.col) + if(assigns.action == [], do: 0, else: 1) +
            if(assigns.row_link, do: 1, else: 0)
      )

    :ok = detailed!(assigns)
    :ok = linked!(assigns)

    ~H"""
    <.detail_table
      :if={@detail != []}
      id={@id}
      rows={@rows}
      row_id={@row_id}
      row_item={@row_item}
      col={@col}
      action={@action}
      empty={@empty}
      detail={@detail}
      th_class={@th_class}
      td_class={@td_class}
      span={@span}
    />
    <%!-- relative: the actions column's sr-only label is absolute, and would otherwise widen the page. --%>
    <div
      :if={@detail == []}
      class="relative overflow-x-auto rounded-lg border border-line-faint bg-surface-1"
    >
      <table class="w-full border-collapse text-[13px]">
        <thead>
          <tr>
            <th :for={col <- @col} class={@th_class}>{col[:label]}</th>
            <th :if={@action != []} class={@th_class}>
              <span class="sr-only">{gettext("Actions")}</span>
            </th>
            <th :if={@row_link} class={@th_class}></th>
          </tr>
        </thead>
        <%!-- Hidden while loading, so the placeholders stand in place of rows already there. --%>
        <tbody
          id={@id}
          phx-update={is_struct(@rows, Phoenix.LiveView.LiveStream) && "stream"}
          class={@loading && "hidden"}
        >
          <%!-- A stream's container keeps what is not one of its items, so the row is always
               rendered, and shown only while it is the container's only child: once connected,
               LiveView puts it after the rows, so nothing here may rely on which is last. Its id
               parts from the table's with `_`, which no row's id built from a name holds. --%>
          <tr :if={@empty != []} id={"#{@id}_empty"} class="hidden only:table-row">
            <td colspan={@span} class="px-4 py-5 text-center text-[13px] text-fg-tertiary">
              {render_slot(@empty)}
            </td>
          </tr>
          <tr
            :for={row <- @rows}
            id={@row_id && @row_id.(row)}
            class={[
              "transition-colors duration-200 hover:bg-surface-2",
              @row_link && @row_link.(row) && "row-opens"
            ]}
          >
            <td :for={col <- @col} class={@td_class}>
              {render_slot(col, @row_item.(row))}
            </td>
            <td :if={@action != []} class={[@td_class, "w-0 text-right"]}>
              <div class="flex justify-end gap-4 whitespace-nowrap font-medium text-fg">
                <%= for action <- @action do %>
                  {render_slot(action, @row_item.(row))}
                <% end %>
              </div>
            </td>
            <%!-- The chevron stands in the middle of its row, however tall the row's cells are. --%>
            <td :if={@row_link} class={[table_cell_class(), "w-0 text-right align-middle"]}>
              <.row_open id={@row_id.(row)} link={@row_link.(row)} label={@row_label.(row)} />
            </td>
          </tr>
        </tbody>
        <%!-- Apart from the rows, which a stream would keep: it goes when the rows come. --%>
        <tbody :if={@loading} id={"#{@id}_loading"} aria-busy="true">
          <tr :for={width <- ~w(w-3/4 w-1/2)}>
            <td :for={_col <- @col} class={@td_class}>
              <span class={[
                "block h-3.5 rounded-sm bg-surface-3 motion-safe:animate-pulse",
                width
              ]} />
            </td>
            <td :if={@action != []} class={@td_class} />
            <td :if={@row_link} class={@td_class} />
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  # What a table with `:detail` cannot do is refused, rather than drawn wrong (#1209).
  defp detailed!(%{detail: []}), do: :ok

  defp detailed!(%{loading: true}),
    do: raise(ArgumentError, "a table with :detail does not take loading")

  defp detailed!(%{row_link: link}) when not is_nil(link),
    do: raise(ArgumentError, "a table with :detail does not take row_link")

  defp detailed!(%{row_id: nil}),
    do: raise(ArgumentError, "a table with :detail needs row_id, or a stream")

  defp detailed!(_assigns), do: :ok

  # The link of a row is named by row_label, and its id is the row's.
  defp linked!(%{row_link: link, row_label: nil}) when not is_nil(link),
    do: raise(ArgumentError, "a table with row_link needs row_label")

  defp linked!(%{row_link: link, row_id: nil}) when not is_nil(link),
    do: raise(ArgumentError, "a table with row_link needs row_id, or a stream")

  defp linked!(_assigns), do: :ok

  # The link that covers a row which opens its object (`row_link`); a row that opens nothing has
  # none, and its cell stays empty.
  attr :id, :string, required: true
  attr :link, :any, required: true
  attr :label, :string, required: true

  defp row_open(%{link: nil} = assigns), do: ~H""

  defp row_open(%{link: {kind, path}} = assigns) when kind in [:navigate, :patch] do
    assigns = assign(assigns, navigate: kind == :navigate && path, patch: kind == :patch && path)

    ~H"""
    <.link
      id={"#{@id}-open"}
      navigate={@navigate || nil}
      patch={@patch || nil}
      data-row-link
      class="ml-auto flex w-fit rounded-sm text-fg-tertiary focus-ring"
    >
      <span class="sr-only">{@label}</span>
      <.icon name="hero-chevron-right" class="size-4" />
    </.link>
    """
  end

  # The table with a row of its own under each row (#1209). A stream's container is then the
  # table, since each item is a `<tbody>`; LiveView keeps what is not an item, its head and the
  # empty body, after the items once connected, so nothing here relies on the order:
  # the head is drawn on top wherever it is, and the empty body asks whether a row is there.
  defp detail_table(assigns) do
    ~H"""
    <div class="relative overflow-x-auto rounded-lg border border-line-faint bg-surface-1">
      <table
        id={@id}
        phx-update={is_struct(@rows, Phoenix.LiveView.LiveStream) && "stream"}
        class="w-full border-collapse text-[13px]"
      >
        <thead id={"#{@id}-head"}>
          <tr>
            <th :for={col <- @col} class={@th_class}>{col[:label]}</th>
            <th :if={@action != []} class={@th_class}>
              <span class="sr-only">{gettext("Actions")}</span>
            </th>
          </tr>
        </thead>
        <tbody
          :if={@empty != []}
          id={"#{@id}_empty"}
          class="hidden [table:not(:has(>tbody.detail-row))_&]:table-row-group"
        >
          <tr>
            <td colspan={@span} class="px-4 py-5 text-center text-[13px] text-fg-tertiary">
              {render_slot(@empty)}
            </td>
          </tr>
        </tbody>
        <tbody
          :for={row <- @rows}
          id={@row_id.(row)}
          class="detail-row"
        >
          <tr class="transition-colors duration-200 hover:bg-surface-2">
            <td :for={col <- @col} class={@td_class}>{render_slot(col, @row_item.(row))}</td>
            <td :if={@action != []} class={[@td_class, "w-0 text-right"]}>
              <div class="flex justify-end gap-4 whitespace-nowrap font-medium text-fg">
                <%= for action <- @action do %>
                  {render_slot(action, @row_item.(row))}
                <% end %>
              </div>
            </td>
          </tr>
          <tr id={"#{@row_id.(row)}-detail"} hidden>
            <td colspan={@span} class="px-4 pb-4">
              {render_slot(@detail, @row_item.(row))}
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  @doc """
  The control in a row of `<.table>` that opens and closes the row's `:detail` (#1209), for the
  row whose id is `for`: a button with a chevron and its label, which says what opens.
  """
  attr :for, :string, required: true, doc: "the id of the row"
  slot :inner_block, required: true

  @spec detail_toggle(map()) :: Phoenix.LiveView.Rendered.t()
  def detail_toggle(assigns) do
    ~H"""
    <button
      type="button"
      id={"#{@for}-toggle"}
      aria-expanded="false"
      aria-controls={"#{@for}-detail"}
      phx-click={
        {"hidden", "hidden"}
        # By attribute, not `#id`: an id may hold a dot or a colon that a selector would read.
        |> JS.toggle_attribute(to: ~s([id="#{@for}-detail"]))
        |> JS.toggle_attribute({"aria-expanded", "true", "false"}, to: ~s([id="#{@for}-toggle"]))
      }
      class="group inline-flex cursor-pointer items-center gap-1 whitespace-nowrap rounded-sm text-fg focus-ring"
    >
      <.icon
        name="hero-chevron-right"
        class="size-4 text-fg-tertiary transition-transform duration-200 ease-eh group-aria-expanded:rotate-90"
      />
      {render_slot(@inner_block)}
    </button>
    """
  end

  @doc """
  The classes of a table's column head and of its cell, for a table `table/1` cannot draw, such as
  the audit record's. Column heads are mono eyebrows; cells are secondary text, each row parted
  from the one above it by a hairline, which the head's own line covers on the first row, so no
  rule depends on which row is last.
  """
  @spec table_head_class() :: String.t()
  def table_head_class,
    do:
      "border-b border-line-soft px-4 py-3 text-left align-bottom font-mono text-[10px] " <>
        "font-normal uppercase tracking-[0.07em] whitespace-nowrap text-fg-tertiary"

  @doc "See `table_head_class/0`."
  @spec table_cell_class() :: String.t()
  def table_cell_class, do: "border-t border-line-faint px-4 py-3 text-fg-secondary"

  @doc """
  Renders a data list.

  ## Examples

      <.list>
        <:item title="Title">{@post.title}</:item>
        <:item title="Views">{@post.views}</:item>
      </.list>
  """
  slot :item, required: true do
    attr :title, :string, required: true
  end

  @spec list(map()) :: Phoenix.LiveView.Rendered.t()
  def list(assigns) do
    ~H"""
    <dl class="rounded-lg border border-line-faint bg-surface-1 px-5">
      <div
        :for={item <- @item}
        class="flex flex-col gap-1 border-b border-line-faint py-3.5 last:border-b-0 sm:flex-row sm:gap-6"
      >
        <dt class="shrink-0 font-mono text-[11px] tracking-[0.04em] text-fg-tertiary sm:w-40 sm:pt-0.5">
          {item.title}
        </dt>
        <%!-- It takes the rest of the row, not the width of what it holds: a size container in a
        value, such as `capability_grid/1`'s, needs a width from outside, since its content gives
        none. --%>
        <dd class="min-w-0 text-[13.5px] text-fg sm:flex-1">{render_slot(item)}</dd>
      </div>
    </dl>
    """
  end

  @doc """
  Renders a short label in a pill. `:accent` carries the lime signal and is for the one state a
  reader should notice; `:error` is for something that failed or no longer holds; everything else
  is `:neutral`.

  ## Examples

      <.badge>invited</.badge>
      <.badge kind={:accent}>administrator</.badge>
  """
  attr :kind, :atom, values: [:neutral, :accent, :error], default: :neutral
  attr :class, :any, default: nil
  attr :rest, :global
  slot :inner_block, required: true

  @spec badge(map()) :: Phoenix.LiveView.Rendered.t()
  def badge(assigns) do
    ~H"""
    <span
      class={[
        "inline-flex items-center gap-1.5 whitespace-nowrap rounded-full border px-2.5 py-0.5",
        "font-mono text-[10px] uppercase tracking-[0.07em]",
        @kind == :neutral && "border-line-soft bg-surface-2 text-fg-tertiary",
        @kind == :accent && "border-accent-border bg-accent-soft text-accent-ink",
        @kind == :error && "border-error-border bg-error-soft text-error-ink",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </span>
    """
  end

  @doc """
  Renders a panel of text the reader should read before going on: a link to pass on, a warning
  about what an action will do. `:error` is for what went wrong.

  ## Examples

      <.notice id="invitation-link">Give them this link.</.notice>
  """
  attr :kind, :atom, values: [:info, :error], default: :info
  attr :class, :any, default: nil
  attr :rest, :global
  slot :inner_block, required: true

  @spec notice(map()) :: Phoenix.LiveView.Rendered.t()
  def notice(assigns) do
    ~H"""
    <div
      class={[
        "space-y-2 rounded-lg border bg-surface-1 px-4 py-3.5 text-[13.5px] leading-relaxed text-fg-secondary",
        @kind == :info && "border-line-soft",
        @kind == :error && "border-error-border",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </div>
    """
  end

  @doc """
  Renders a panel that opens on its title, for what a reader looks up rather than reads every
  time. It is a native `<details>`, so it opens from the keyboard and without a script, and it
  stays open while the page is patched.

  ## Examples

      <.disclosure id="platform-roles" title="What the platform roles grant">…</.disclosure>
  """
  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :rest, :global
  slot :inner_block, required: true

  @spec disclosure(map()) :: Phoenix.LiveView.Rendered.t()
  def disclosure(assigns) do
    ~H"""
    <details
      id={@id}
      phx-mounted={JS.ignore_attributes("open")}
      class="group rounded-lg border border-line-faint bg-surface-1"
      {@rest}
    >
      <summary class={[
        "flex cursor-pointer list-none items-center gap-2 rounded-lg px-4 py-3 select-none",
        "text-[13.5px] font-medium text-fg transition-colors duration-200 ease-eh",
        "hover:bg-surface-2 group-open:rounded-b-none [&::-webkit-details-marker]:hidden",
        "focus-ring"
      ]}>
        <.icon
          name="hero-chevron-right"
          class="size-4 text-fg-tertiary transition-transform duration-200 ease-eh group-open:rotate-90"
        />
        {@title}
      </summary>
      <div class="border-t border-line-faint px-4 py-4">{render_slot(@inner_block)}</div>
    </details>
    """
  end

  @doc """
  Renders a [Heroicon](https://heroicons.com).

  Heroicons come in three styles – outline, solid, and mini.
  By default, the outline style is used, but solid and mini may
  be applied by using the `-solid` and `-mini` suffix.

  You can customize the size and colors of the icons by setting
  width, height, and background color classes.

  Icons are extracted from the `deps/heroicons` directory and bundled within
  your compiled app.css by the plugin in `assets/vendor/heroicons.js`.

  ## Examples

      <.icon name="hero-x-mark" />
      <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
  """
  attr :name, :string, required: true
  attr :class, :string, default: "size-4"

  @spec icon(map()) :: Phoenix.LiveView.Rendered.t()
  def icon(%{name: "hero-" <> _} = assigns) do
    ~H"""
    <span class={[@name, @class]} />
    """
  end

  @doc "Shows the element at `selector`, sliding and fading it in, added to `js`."
  # `map()`, not `JS.t()`: dialyzer refuses the opaque `%JS{}` of the default argument.
  @spec show(String.t()) :: map()
  @spec show(map(), String.t()) :: map()
  def show(js \\ %JS{}, selector) do
    JS.show(js,
      to: selector,
      time: 300,
      transition:
        {"transition-all ease-out duration-300",
         "opacity-0 translate-y-4 sm:translate-y-0 sm:scale-95",
         "opacity-100 translate-y-0 sm:scale-100"}
    )
  end

  @doc "Hides the element at `selector`, sliding and fading it out, added to `js`."
  @spec hide(String.t()) :: map()
  @spec hide(map(), String.t()) :: map()
  def hide(js \\ %JS{}, selector) do
    JS.hide(js,
      to: selector,
      time: 200,
      transition:
        {"transition-all ease-in duration-200", "opacity-100 translate-y-0 sm:scale-100",
         "opacity-0 translate-y-4 sm:translate-y-0 sm:scale-95"}
    )
  end

  @doc """
  Translates an error message using gettext.
  """
  @spec translate_error({String.t(), keyword()}) :: String.t()
  def translate_error({msg, opts}) do
    # When using gettext, we typically pass the strings we want
    # to translate as a static argument:
    #
    #     # Translate the number of files with plural rules
    #     dngettext("errors", "1 file", "%{count} files", count)
    #
    # However the error messages in our forms and APIs are generated
    # dynamically, so we need to translate them by calling Gettext
    # with our gettext backend as first argument. Translations are
    # available in the errors.po file (as we use the "errors" domain).
    if count = opts[:count] do
      Gettext.dngettext(EhosWeb.Gettext, "errors", msg, msg, count, opts)
    else
      Gettext.dgettext(EhosWeb.Gettext, "errors", msg, opts)
    end
  end

  @doc """
  Translates the errors for a field from a keyword list of errors.
  """
  @spec translate_errors(keyword(), atom()) :: [String.t()]
  def translate_errors(errors, field) when is_list(errors) do
    for {^field, {msg, opts}} <- errors, do: translate_error({msg, opts})
  end
end
