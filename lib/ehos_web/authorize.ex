defmodule EhosWeb.Authorize do
  @moduledoc """
  The console's side of `Ehos.Authority.allowed?/3` (D-31): a LiveView names the capability its
  page needs, and is mounted only for someone who holds it.

      defmodule EhosWeb.PeopleLive do
        use EhosWeb, :live_view
        use EhosWeb.Authorize, "ehos.people.manage"
      end

  That checks the capability at the whole platform. A page about one application, whose route
  has a `:name` parameter, checks it for that application instead, and finds the application in
  `@application`:

      use EhosWeb.Authorize, capability: "ehos.application.register", scope: :application

  The capability is checked against the catalogue when the LiveView compiles, so a page cannot
  name one that does not exist, and `__capability__/0` says which one it named. Someone without it
  is sent to the home page and told which capability they lack. An event that changes something
  is checked again by the function it calls, at that event's own scope.
  """

  use EhosWeb, :verified_routes

  alias Ehos.Applications
  alias Ehos.Authority

  defmacro __using__(capability) when is_binary(capability) do
    using(capability, :platform)
  end

  defmacro __using__(options) when is_list(options) do
    using(Keyword.fetch!(options, :capability), Keyword.get(options, :scope, :platform))
  end

  defp using(capability, scope) when scope in [:platform, :application] do
    capability = Authority.capability!(capability)

    quote do
      on_mount {EhosWeb.Authorize, {unquote(capability), unquote(scope)}}

      @doc false
      def __capability__, do: unquote(capability)
    end
  end

  @doc false
  def on_mount({capability, :platform}, _params, _session, socket) do
    if Authority.allowed?(person(socket), capability, :platform),
      do: {:cont, socket},
      else: refuse(socket, capability)
  end

  def on_mount({capability, :application}, %{"name" => name}, _session, socket) do
    person = person(socket)

    case Applications.get_application_by_name(name) do
      nil ->
        # Only someone who could see every application learns that this one does not exist.
        if Authority.allowed?(person, capability, :platform),
          do:
            {:halt, redirect_with(socket, "No application is named #{name}.", ~p"/applications")},
          else: refuse(socket, capability)

      application ->
        if Authority.allowed?(person, capability, {:application, application.id}),
          do: {:cont, Phoenix.Component.assign(socket, :application, application)},
          else: refuse(socket, capability)
    end
  end

  # A page outside a live_session that mounts the scope has none, and is refused.
  defp person(socket) do
    case socket.assigns do
      %{current_scope: %{person: person}} -> person
      _ -> nil
    end
  end

  # Step 5 records the refusal.
  defp refuse(socket, capability) do
    {:halt, redirect_with(socket, "This page needs #{capability}, which you do not hold.", ~p"/")}
  end

  defp redirect_with(socket, message, to) do
    socket
    |> Phoenix.LiveView.put_flash(:error, message)
    |> Phoenix.LiveView.redirect(to: to)
  end
end
