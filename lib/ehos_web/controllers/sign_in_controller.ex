defmodule EhosWeb.SignInController do
  @moduledoc """
  The OpenID Connect endpoints a workload's pages sign people in through (D-64), over
  `Ehos.SignIn`. Each is mounted by name in the router, so nothing else of the protocol is
  reachable: no registration, PAR, introspection, revocation, device flow or CIBA.

  The authorization endpoint runs in the browser's session, so the person signed in to the
  console is the person signed in to the application. Where the request may not be redirected, or
  the person may not sign in, EHOS shows its own page instead.
  """

  use EhosWeb, :controller

  alias Ehos.SignIn

  @doc false
  def authorize(conn, params) do
    params = with_every_resource(conn, params)

    case SignIn.authorize(params, conn.assigns.current_scope) do
      {:redirect, url} ->
        redirect(conn, external: url)

      {:sign_in, _why} ->
        conn
        |> put_session(:person_return_to, ~p"/oauth/authorize/continue?#{again(params)}")
        |> redirect(to: ~p"/people/log-in")

      {:refused, refusal, details} ->
        conn
        |> put_status(if(refusal == :no_role, do: :forbidden, else: :bad_request))
        |> render(:refused,
          refusal: refusal,
          granted: details[:granted] || [],
          navigation: EhosWeb.Navigation.links(person(conn))
        )
    end
  end

  @doc false
  # Where a sign-in at EHOS returns: a page that makes the request again, as a navigation of its
  # own. Returned to directly, the redirect to the application would end the redirects that
  # followed the sign-in form, and the console's `form-action 'self'` makes the browser refuse it.
  def continue(conn, params) do
    render(conn, :continue,
      authorize: ~p"/oauth/authorize?#{params}",
      navigation: EhosWeb.Navigation.links(person(conn))
    )
  end

  defp person(conn), do: conn.assigns.current_scope && conn.assigns.current_scope.person

  # The request, made again once the person has signed in. Without `prompt=login`, which that
  # sign-in has satisfied: asked again, it would send them to sign in for ever.
  defp again(params) do
    prompt =
      case params["prompt"] do
        prompt when is_binary(prompt) -> String.split(prompt, " ", trim: true)
        _none -> []
      end

    case prompt -- ["login"] do
      [] -> Map.delete(params, "prompt")
      rest -> Map.put(params, "prompt", Enum.join(rest, " "))
    end
  end

  # RFC 8707 §2: a request names several applications by repeating `resource`, where Plug keeps
  # only the last of a repeated key.
  defp with_every_resource(conn, params) do
    case for({"resource", value} <- URI.query_decoder(conn.query_string), do: value) do
      [] -> params
      [one] -> Map.put(params, "resource", one)
      many -> Map.put(params, "resource", many)
    end
  end
end
