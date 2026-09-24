defmodule EhosWeb.Authorize do
  @moduledoc """
  The console's side of `Ehos.Authority.allowed?/3` (D-31): a LiveView names the capability its
  page needs, and is mounted only for someone who holds it.

      defmodule EhosWeb.PeopleLive do
        use EhosWeb, :live_view
        use EhosWeb.Authorize, "ehos.people.manage"
      end

  The capability is checked against the catalogue when the LiveView compiles, so a page cannot
  name one that does not exist, and `__capability__/0` says which one it named. Someone without it
  is sent to the home page and told which capability they lack.

  The check is at the whole platform. A page scoped to one application checks that scope itself,
  with `Ehos.Authority.allowed?/3`, once applications exist (step 3). An event that changes
  something checks again when it runs.
  """

  use EhosWeb, :verified_routes

  alias Ehos.Authority

  defmacro __using__(capability) do
    capability = Authority.capability!(capability)

    quote do
      on_mount {EhosWeb.Authorize, unquote(capability)}

      @doc false
      def __capability__, do: unquote(capability)
    end
  end

  @doc false
  def on_mount(capability, _params, _session, socket) do
    # A page outside a live_session that mounts the scope has none, and is refused.
    person =
      case socket.assigns do
        %{current_scope: %{person: person}} -> person
        _ -> nil
      end

    if Authority.allowed?(person, capability, :platform) do
      {:cont, socket}
    else
      # Step 5 records the refusal.
      {:halt,
       socket
       |> Phoenix.LiveView.put_flash(
         :error,
         "This page needs #{capability}, which you do not hold."
       )
       |> Phoenix.LiveView.redirect(to: ~p"/")}
    end
  end
end
