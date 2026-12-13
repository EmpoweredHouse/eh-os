defmodule EhosWeb.Authorize do
  @moduledoc """
  Mounts a console page only for someone who holds the capability it names, the console's side of
  `Ehos.Authority.allowed?/3` (D-31).

      defmodule EhosWeb.PeopleLive do
        use EhosWeb, :live_view
        use EhosWeb.Authorize, "ehos.people.read"
      end

  That checks the capability at the whole platform. A page about one application, whose route
  has a `:name` parameter, lets in whoever holds it for that application or in any of its
  environments, and finds the application in `@application`. The page shows each of them what
  their scopes reach:

      use EhosWeb.Authorize, capability: "ehos.application.register", scope: :within_application

  Such a page may name several capabilities, and then lets in whoever holds any of them there; it
  shows each part of itself to those who hold what that part needs:

      use EhosWeb.Authorize,
        capability: ["ehos.application.register", "ehos.application.deploy"],
        scope: :within_application

  A page that lists what its viewer may act on, wherever that is, lets in whoever holds the
  capability at any scope:

      use EhosWeb.Authorize, capability: "ehos.role_binding.manage", scope: :anywhere

  A page about the platform itself lets in whoever holds any of the capabilities that register,
  deploy and run it, at any scope (D-82, `Ehos.Authority.platform_capabilities/0`):

      use EhosWeb.Authorize, capability: :platform_capabilities, scope: :anywhere

  The capability is checked against the catalogue when the LiveView compiles, so a page cannot
  name one that does not exist. `__capability__/0` says which one it named, or the list, and
  `__authorize__/0` names it with its scope. Someone without it is sent to the home page and told which capability
  they lack. An event that changes something is checked again by the function it calls, at that
  event's own scope.
  """

  use EhosWeb, :verified_routes

  alias Ehos.Applications
  alias Ehos.Audit
  alias Ehos.Authority

  @console Authority.capability!("ehos.console.use")

  # What `held/1` gives, and not a person, which is a map too.
  defguardp is_held(held) when is_map(held) and not is_struct(held)

  defmacro __using__(capability) when is_binary(capability) do
    using(capability, :platform)
  end

  defmacro __using__(options) when is_list(options) do
    using(Keyword.fetch!(options, :capability), Keyword.get(options, :scope, :platform))
  end

  defp using(:platform_capabilities, :anywhere),
    do: using(Authority.platform_capabilities(), :anywhere)

  defp using([_ | _] = capabilities, :anywhere) do
    capabilities |> Enum.map(&Authority.capability!/1) |> quoted(:anywhere)
  end

  defp using([_ | _] = capabilities, :within_application) do
    capabilities |> Enum.map(&Authority.capability!/1) |> quoted(:within_application)
  end

  defp using(capability, scope) when scope in [:platform, :within_application, :anywhere] do
    capability |> Authority.capability!() |> quoted(scope)
  end

  defp quoted(capability, scope) do
    quote do
      on_mount {EhosWeb.Authorize, {unquote(capability), unquote(scope)}}

      @doc false
      def __capability__, do: unquote(capability)

      @doc false
      def __authorize__, do: {unquote(capability), unquote(scope)}
    end
  end

  @typedoc "A page's check: the capability it names, or the list of them, with its scope."
  @type check ::
          {String.t() | [String.t()], :platform | :anywhere | :within_application}

  @doc """
  What the person of the page being mounted holds, `Ehos.Authority.held/1`, read once per mount:
  the first hook that asks keeps it in the socket, and every check of the mount after it answers
  from it. A role bound meanwhile counts from the next mount, so an event checks again through the
  function it calls, never through this.
  """
  @spec held(Phoenix.LiveView.Socket.t()) :: {Authority.held(), Phoenix.LiveView.Socket.t()}
  def held(%Phoenix.LiveView.Socket{private: %{ehos_held: held}} = socket), do: {held, socket}

  def held(socket) do
    held = Authority.held(person(socket))
    {held, Phoenix.LiveView.put_private(socket, :ehos_held, held)}
  end

  @doc """
  Whether someone who holds `held` would be let into a page that names `capability` at `scope`,
  without a route's parameters: for the navigation. A page about one application is not reached
  from there.
  """
  @spec permits?(
          Authority.held(),
          {String.t() | [String.t()], :platform | :anywhere}
        ) :: boolean()
  def permits?(held, {capability, :platform}) when is_held(held) and is_binary(capability),
    do: :platform in scopes(held, capability)

  def permits?(held, {capability, :anywhere}) when is_held(held),
    do: capability |> List.wrap() |> Enum.any?(&(scopes(held, &1) != []))

  @doc """
  Whether someone who holds `held` would be let into a page that names `capability` at `scope`,
  for the page of `application` when the scope is `:within_application`: for the tabs of an
  object.
  """
  @spec permits?(Authority.held(), check(), Ehos.Applications.Application.t() | nil) :: boolean()
  def permits?(held, {capability, :within_application}, %{id: application_id})
      when is_held(held) do
    capability
    |> List.wrap()
    |> Enum.flat_map(&scopes(held, &1))
    |> Enum.any?(&Applications.within_application?(&1, application_id))
  end

  def permits?(_held, {_capability, :within_application}, nil), do: false
  def permits?(held, check, _application), do: permits?(held, check)

  # A capability outside the catalogue raises, as `Ehos.Authority.scopes/2` does, so a misspelt
  # check fails rather than hiding what it guards.
  defp scopes(held, capability), do: Map.get(held, Authority.capability!(capability), [])

  @doc """
  Whether someone who holds `held` may open the console (D-131), as `Ehos.Authority.console?/1`
  answers it.
  """
  @spec console?(Authority.held()) :: boolean()
  def console?(held), do: permits?(held, {@console, :anywhere})

  @doc false
  @spec on_mount(
          :console | {String.t() | [String.t()], :platform | :anywhere | :within_application},
          map() | :not_mounted_at_router,
          map(),
          Phoenix.LiveView.Socket.t()
        ) :: {:cont | :halt, Phoenix.LiveView.Socket.t()}
  # D-131: the console itself, for whoever holds `ehos.console.use`. Anyone else is sent to the
  # home page, which lists the applications they may open, in no console's words (D-163); the
  # refusal is recorded as any page's is.
  def on_mount(:console, _params, _session, socket) do
    {held, socket} = held(socket)

    if console?(held) do
      {:cont, socket}
    else
      _ =
        Audit.refused(Map.get(socket.assigns, :current_scope), "page.open", :missing_capability,
          capability: @console,
          details: %{"page" => inspect(socket.view)}
        )

      {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/")}
    end
  end

  def on_mount({capability, scope}, _params, _session, socket)
      when scope in [:platform, :anywhere] do
    {held, socket} = held(socket)

    if permits?(held, {capability, scope}),
      do: {:cont, socket},
      else: refuse(socket, capability)
  end

  def on_mount({capability, :within_application}, %{"name" => name}, _session, socket) do
    {held, socket} = held(socket)
    capabilities = List.wrap(capability)

    case Applications.get_application_by_name(name) do
      nil ->
        # Only someone who could see every application learns that this one does not exist, and
        # is sent to the list of them when they may open it.
        if Enum.any?(capabilities, &permits?(held, {&1, :platform})),
          do: {:halt, redirect_with(socket, "No application is named #{name}.", list(held))},
          else: refuse(socket, capability)

      application ->
        if permits?(held, {capabilities, :within_application}, application),
          do: {:cont, Phoenix.Component.assign(socket, :application, application)},
          else: refuse(socket, capability, scope: {:application, application.id})
    end
  end

  defp list(held) do
    if permits?(held, EhosWeb.ApplicationsLive.__authorize__()),
      do: ~p"/applications",
      else: ~p"/"
  end

  # A page outside a live_session that mounts the scope has none, and is refused.
  defp person(socket) do
    case socket.assigns do
      %{current_scope: %{person: person}} -> person
      _ -> nil
    end
  end

  @doc """
  Refuses the page being mounted to someone without `capability`, or any of a list of them: records
  the refusal (D-39), and sends them to the home page with a sentence that names what they lack.
  `entry` adds to the audit entry, such as its `scope:`. One that names several capabilities is
  recorded with the first, and the others in its details.
  """
  @spec refuse(Phoenix.LiveView.Socket.t(), String.t() | [String.t()], keyword()) ::
          {:halt, Phoenix.LiveView.Socket.t()}
  def refuse(socket, capability, entry \\ []) do
    [first | others] = capabilities = List.wrap(capability)
    details = %{"page" => inspect(socket.view)}
    details = if others == [], do: details, else: Map.put(details, "or", others)

    _ =
      Audit.refused(
        Map.get(socket.assigns, :current_scope),
        "page.open",
        :missing_capability,
        Keyword.merge([capability: first, details: details], entry)
      )

    message =
      case capabilities do
        [one] -> "This page needs #{one}, which you do not hold."
        many -> "This page needs one of #{Enum.join(many, ", ")}, and you hold none."
      end

    {:halt, redirect_with(socket, message, ~p"/")}
  end

  defp redirect_with(socket, message, to) do
    socket
    |> Phoenix.LiveView.put_flash(:error, message)
    |> Phoenix.LiveView.redirect(to: to)
  end
end
