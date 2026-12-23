defmodule EhosWeb do
  @moduledoc """
  Makes a module of the web layer a router, a controller, a LiveView, a component or a channel,
  with the imports, uses and aliases each kind needs:

      use EhosWeb, :controller
      use EhosWeb, :html

  The quoted code runs in every such module, so it holds imports, uses and aliases only; a
  function belongs in a module of its own, imported here.
  """

  use Boundary,
    deps: [Ehos, Ehos.Clock, Ehos.Cluster],
    exports: [Endpoint, Health, Internal, LargeBodies, Telemetry, TLSCertificate, TLSTransport]

  @doc "The top-level paths under `priv/static` the endpoint serves, which `~p` checks."
  @spec static_paths() :: [String.t()]
  def static_paths, do: ~w(assets images js robots.txt)

  @doc "What `use EhosWeb, :router` puts in the router."
  @spec router() :: Macro.t()
  def router do
    quote do
      use Phoenix.Router, helpers: false

      # Import common connection and controller functions to use in pipelines
      import Plug.Conn
      import Phoenix.Controller
      import Phoenix.LiveView.Router
    end
  end

  @doc "What `use EhosWeb, :channel` puts in a channel."
  @spec channel() :: Macro.t()
  def channel do
    quote do
      use Phoenix.Channel
    end
  end

  @doc "What `use EhosWeb, :controller` puts in a controller: Gettext, `Plug.Conn` and `~p`."
  @spec controller() :: Macro.t()
  def controller do
    quote do
      use Phoenix.Controller, formats: [:html, :json]

      use Gettext, backend: EhosWeb.Gettext

      import Plug.Conn

      unquote(verified_routes())
    end
  end

  @doc """
  What `use EhosWeb, :live_view` puts in a LiveView: the helpers of HTML, and the notice of an
  upgrade in progress (`EhosWeb.UpgradeInProgress`).
  """
  @spec live_view() :: Macro.t()
  def live_view do
    quote do
      use Phoenix.LiveView

      on_mount EhosWeb.UpgradeInProgress

      unquote(html_helpers())
    end
  end

  @doc "What `use EhosWeb, :live_component` puts in a LiveComponent: the helpers of HTML."
  @spec live_component() :: Macro.t()
  def live_component do
    quote do
      use Phoenix.LiveComponent

      unquote(html_helpers())
    end
  end

  @doc """
  What `use EhosWeb, :html` puts in a module of function components: `EhosWeb.CoreComponents`,
  the frame and the table card of `EhosDesign.Components`, Gettext, `~p` and the aliases
  templates use.
  """
  @spec html() :: Macro.t()
  def html do
    quote do
      use Phoenix.Component

      # Import convenience functions from controllers
      import Phoenix.Controller,
        only: [get_csrf_token: 0, view_module: 1, view_template: 1]

      # Include general helpers for rendering HTML
      unquote(html_helpers())
    end
  end

  defp html_helpers do
    quote do
      # Translation
      use Gettext, backend: EhosWeb.Gettext

      # HTML escaping functionality
      import Phoenix.HTML
      # Core UI components
      import EhosWeb.CoreComponents
      # D-86: the frame of an object's page and the table card, from the design system.
      import EhosDesign.Components,
        only: [object_header: 1, object_tabs: 1, level_header: 1, table_card: 1]

      # Common modules used in templates
      alias EhosWeb.Layouts
      alias Phoenix.LiveView.JS

      # Routes generation with the ~p sigil
      unquote(verified_routes())
    end
  end

  @doc "What `use EhosWeb, :verified_routes` puts in a module: `~p`, checked against the router."
  @spec verified_routes() :: Macro.t()
  def verified_routes do
    quote do
      use Phoenix.VerifiedRoutes,
        endpoint: EhosWeb.Endpoint,
        router: EhosWeb.Router,
        statics: EhosWeb.static_paths()
    end
  end

  @doc """
  Puts in the calling module what `which` names: `:router`, `:controller`, `:live_view`,
  `:live_component`, `:html`, `:channel` or `:verified_routes`.
  """
  defmacro __using__(which) when is_atom(which) do
    apply(__MODULE__, which, [])
  end
end
