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

  # A request a browser carries, and EHOS keeps in the session cookie while the person signs in:
  # far below the cookie's 4 KB, and far above what a client sends.
  @max_query_bytes 2_048

  @doc false
  def authorize(conn, params) do
    cond do
      byte_size(conn.query_string) > @max_query_bytes -> refused(conn, :too_large, %{})
      repeated(conn) != [] -> refused(conn, :repeated_parameter, %{})
      true -> decide(conn, with_every_resource(conn, params))
    end
  end

  defp decide(conn, params) do
    case SignIn.authorize(params, conn.assigns.current_scope) do
      {:redirect, url} ->
        redirect(conn, external: url)

      {:sign_in, _why} ->
        conn
        |> put_session(:person_return_to, ~p"/oauth/authorize/continue?#{again(params)}")
        |> redirect(to: ~p"/people/log-in")

      {:refused, refusal, details} ->
        refused(conn, refusal, details)
    end
  end

  defp refused(conn, refusal, _details) do
    conn
    |> put_status(if(refusal == :no_role, do: :forbidden, else: :bad_request))
    |> render(:refused, refusal: refusal, navigation: EhosWeb.Navigation.links(person(conn)))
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

  # The request, made again once the person has signed in. Without `prompt=login` or `max_age`,
  # which that sign-in has satisfied: asked again, they could send the person to sign in for ever,
  # `max_age=0` whenever the return crosses a second.
  defp again(params) do
    prompt =
      case params["prompt"] do
        prompt when is_binary(prompt) -> String.split(prompt, " ", trim: true)
        _none -> []
      end

    params = Map.delete(params, "max_age")

    case Enum.reject(prompt, &(&1 == "login")) do
      [] -> Map.delete(params, "prompt")
      rest -> Map.put(params, "prompt", Enum.join(rest, " "))
    end
  end

  # RFC 6749 §3.1: a parameter is sent at most once, except `resource` (RFC 8707). Plug keeps the
  # last of a repeated key, where something in front of EHOS may read the first.
  defp repeated(conn) do
    conn.query_string
    |> URI.query_decoder()
    |> Enum.map(&elem(&1, 0))
    |> Enum.reject(&(&1 == "resource"))
    |> Enum.frequencies()
    |> Enum.filter(fn {_key, count} -> count > 1 end)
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
