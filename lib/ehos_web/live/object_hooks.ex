defmodule EhosWeb.ObjectHooks do
  @moduledoc """
  Reads the object a page belongs to, checks that the person may open it, and assigns it as
  `@object`: its kind, its title and the tabs this person may open, for `<.object_header>` and
  `<.object_tabs>` (D-223).

      defmodule EhosWeb.InstallationLive do
        use EhosWeb, :live_view
        use EhosWeb.Authorize, capability: :platform_capabilities, scope: :anywhere

        on_mount {EhosWeb.ObjectHooks, :installation}
      end

  - `:application` reads the application of the route's `:name` into `@application` through
    `EhosWeb.Authorize`, with every capability its tabs name, and lets in whoever may open one of
    its tabs. On a page that already read it, it reads it again only when the names differ.
  - `:installation` lets in whoever may open one of its tabs.
  - `:account` lets in whoever is signed in, and names the account by the person's name, or
    their email address while they have none.

  A page keeps its own `EhosWeb.Authorize` check: the hook decides who sees the object, the page
  who sees the page. Both, and the menu, answer from the person's roles as the mount read them once
  (`EhosWeb.Authorize.held/1`).
  """

  use EhosWeb, :verified_routes

  alias Ehos.Accounts.Person
  alias EhosWeb.Authorize
  alias EhosWeb.Objects

  @typedoc "The object of a page, as `@object`."
  @type object :: %{
          kind: :application | :installation | :account,
          title: String.t(),
          tabs: [Objects.tab()]
        }

  @doc false
  @spec on_mount(
          :application | :installation | :account,
          map() | :not_mounted_at_router,
          map(),
          Phoenix.LiveView.Socket.t()
        ) :: {:cont | :halt, Phoenix.LiveView.Socket.t()}
  def on_mount(:application, %{"name" => name} = params, session, socket) do
    case socket.assigns do
      %{application: %{name: ^name}} -> application(socket)
      _not_read -> read_application(params, session, socket)
    end
  end

  def on_mount(:installation, _params, _session, socket) do
    {held, socket} = Authorize.held(socket)

    case Objects.tabs(:installation, person(socket), held) do
      [] ->
        Authorize.refuse(socket, Objects.installation_capabilities())

      tabs ->
        {:cont, assign_object(socket, :installation, Ehos.Installation.display_name(), tabs)}
    end
  end

  def on_mount(:account, _params, _session, socket) do
    case person(socket) do
      %Person{} = person ->
        {held, socket} = Authorize.held(socket)

        {:cont,
         assign_object(
           socket,
           :account,
           Objects.account_title(person),
           Objects.tabs(:account, person, held)
         )}

      nil ->
        {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/people/log-in")}
    end
  end

  defp read_application(params, session, socket) do
    check = {Objects.application_capabilities(), :within_application}

    case Authorize.on_mount(check, params, session, socket) do
      {:cont, socket} -> application(socket)
      halted -> halted
    end
  end

  defp application(socket) do
    application = socket.assigns.application
    {held, socket} = Authorize.held(socket)

    case Objects.tabs(:application, person(socket), held, application) do
      [] ->
        Authorize.refuse(socket, Objects.application_capabilities(),
          scope: {:application, application.id}
        )

      tabs ->
        {:cont, assign_object(socket, :application, application.name, tabs)}
    end
  end

  defp assign_object(socket, kind, title, tabs),
    do: Phoenix.Component.assign(socket, :object, %{kind: kind, title: title, tabs: tabs})

  defp person(socket) do
    case socket.assigns do
      %{current_scope: %{person: person}} -> person
      _ -> nil
    end
  end
end
