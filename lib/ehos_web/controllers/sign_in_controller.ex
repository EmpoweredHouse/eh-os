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
        |> put_session(:person_return_to, return_path(params))
        |> redirect(to: ~p"/people/log-in")

      {:refused, refusal, details} ->
        person = conn.assigns.current_scope && conn.assigns.current_scope.person

        conn
        |> put_status(if(refusal == :no_role, do: :forbidden, else: :bad_request))
        |> render(:refused,
          refusal: refusal,
          granted: details[:granted] || [],
          navigation: EhosWeb.Navigation.links(person)
        )
    end
  end

  # The request, made again once the person has signed in. Without `prompt=login`, which that
  # sign-in has satisfied: asked again, it would send them to sign in for ever.
  defp return_path(params) do
    prompt =
      case params["prompt"] do
        prompt when is_binary(prompt) -> String.split(prompt, " ", trim: true)
        _none -> []
      end

    params =
      case prompt -- ["login"] do
        [] -> Map.delete(params, "prompt")
        rest -> Map.put(params, "prompt", Enum.join(rest, " "))
      end

    ~p"/oauth/authorize?#{params}"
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
