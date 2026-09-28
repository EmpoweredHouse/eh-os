defmodule EhosWeb.Authorize do
  @moduledoc """
  The console's side of `Ehos.Authority.allowed?/3` (D-31): a LiveView names the capability its
  page needs, and is mounted only for someone who holds it.

      defmodule EhosWeb.PeopleLive do
        use EhosWeb, :live_view
        use EhosWeb.Authorize, "ehos.people.manage"
      end

  That checks the capability at the whole platform. A page about one application, whose route
  has a `:name` parameter, lets in whoever holds it for that application or in any of its
  environments, and finds the application in `@application`. The page shows each of them what
  their scopes reach:

      use EhosWeb.Authorize, capability: "ehos.application.register", scope: :within_application

  A page that lists what its viewer may act on, wherever that is, lets in whoever holds the
  capability at any scope:

      use EhosWeb.Authorize, capability: "ehos.role_binding.manage", scope: :anywhere

  The capability is checked against the catalogue when the LiveView compiles, so a page cannot
  name one that does not exist. `__capability__/0` says which one it named, and `__authorize__/0`
  names it with its scope. Someone without it is sent to the home page and told which capability
  they lack. An event that changes something is checked again by the function it calls, at that
  event's own scope.
  """

  use EhosWeb, :verified_routes

  alias Ehos.Applications
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Text

  defmacro __using__(capability) when is_binary(capability) do
    using(capability, :platform)
  end

  defmacro __using__(options) when is_list(options) do
    using(Keyword.fetch!(options, :capability), Keyword.get(options, :scope, :platform))
  end

  defp using(capability, scope) when scope in [:platform, :within_application, :anywhere] do
    capability = Authority.capability!(capability)

    quote do
      on_mount {EhosWeb.Authorize, {unquote(capability), unquote(scope)}}

      @doc false
      def __capability__, do: unquote(capability)

      @doc false
      def __authorize__, do: {unquote(capability), unquote(scope)}
    end
  end

  @doc """
  Whether `person` would be let into a page that names `capability` at `scope`, without a route's
  parameters: for the navigation. A page about one application is not reached from there.
  """
  @spec permits?(Ehos.Accounts.Person.t() | nil, {String.t(), :platform | :anywhere}) :: boolean()
  def permits?(person, {capability, :platform}),
    do: Authority.allowed?(person, capability, :platform)

  def permits?(person, {capability, :anywhere}), do: Authority.scopes(person, capability) != []

  @doc false
  def on_mount({capability, :platform}, _params, _session, socket) do
    if Authority.allowed?(person(socket), capability, :platform),
      do: {:cont, socket},
      else: refuse(socket, capability)
  end

  def on_mount({capability, :anywhere}, _params, _session, socket) do
    if permits?(person(socket), {capability, :anywhere}),
      do: {:cont, socket},
      else: refuse(socket, capability)
  end

  def on_mount({capability, :within_application}, %{"name" => name}, _session, socket) do
    person = person(socket)

    case Applications.get_application_by_name(name) do
      nil ->
        # Only someone who could see every application learns that this one does not exist.
        if Authority.allowed?(person, capability, :platform),
          do:
            {:halt,
             redirect_with(socket, "No application is named #{shown(name)}.", ~p"/applications")},
          else: refuse(socket, capability)

      application ->
        if person
           |> Authority.scopes(capability)
           |> Enum.any?(&Applications.within_application?(&1, application.id)),
           do: {:cont, Phoenix.Component.assign(socket, :application, application)},
           else: refuse(socket, capability, scope: {:application, application.id})
    end
  end

  # A path is decoded without checking UTF-8, and the page the flash is shown on sends it as JSON,
  # which cannot carry bytes that are not UTF-8, and as HTML, which drops a NUL: such a name is
  # shown escaped, as "a\xFFb" or "a\0b".
  defp shown(name),
    do: if(Text.storable?(name), do: name, else: inspect(name, binaries: :as_strings))

  # A page outside a live_session that mounts the scope has none, and is refused.
  defp person(socket) do
    case socket.assigns do
      %{current_scope: %{person: person}} -> person
      _ -> nil
    end
  end

  # D-39: a refused page is a refused decision, and is recorded like any other.
  defp refuse(socket, capability, entry \\ []) do
    details = %{"page" => inspect(socket.view)}

    _ =
      Audit.refused(
        Map.get(socket.assigns, :current_scope),
        "page.open",
        :missing_capability,
        Keyword.merge([capability: capability, details: details], entry)
      )

    {:halt, redirect_with(socket, "This page needs #{capability}, which you do not hold.", ~p"/")}
  end

  defp redirect_with(socket, message, to) do
    socket
    |> Phoenix.LiveView.put_flash(:error, message)
    |> Phoenix.LiveView.redirect(to: to)
  end
end
