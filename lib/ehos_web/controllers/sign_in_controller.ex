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

  # A request a browser carries, and EHOS keeps in the session cookie while the person signs in,
  # as it would be sent again: well below the cookie's 4 KB once signed and encoded, and far above
  # what a client sends.
  @max_request_bytes 1_536

  @doc false
  def authorize(conn, _params) do
    pairs = pairs(conn)

    cond do
      byte_size(conn.query_string) > @max_request_bytes -> refused(conn, :too_large)
      malformed?(names(pairs), ["resource"]) -> refused(conn, :repeated_parameter)
      true -> decide(conn, pairs)
    end
  end

  defp decide(conn, pairs) do
    case SignIn.authorize(params(pairs), conn.assigns.current_scope, sign_in_sid(conn)) do
      {:redirect, url} ->
        redirect(conn, external: url)

      {:sign_in, _why} ->
        return_to = "/oauth/authorize/continue?" <> URI.encode_query(again(pairs))

        if byte_size(return_to) > @max_request_bytes do
          refused(conn, :too_large)
        else
          conn
          |> put_session(:person_return_to, return_to)
          |> redirect(to: ~p"/people/log-in")
        end

      {:refused, refusal} ->
        refused(conn, refusal)
    end
  end

  defp refused(conn, refusal) do
    conn
    |> put_status(if(refusal == :no_role, do: :forbidden, else: :bad_request))
    |> render(:refused, refusal: refusal, navigation: EhosWeb.Navigation.links(person(conn)))
  end

  @doc false
  # Where a sign-in at EHOS returns: a page that makes the request again, as a navigation of its
  # own. Returned to directly, the redirect to the application would end the redirects that
  # followed the sign-in form, and the console's `form-action 'self'` makes the browser refuse it.
  # It goes to the authorization endpoint only, which decides the request as any other.
  def continue(conn, _params) do
    render(conn, :continue,
      authorize: "/oauth/authorize?" <> URI.encode_query(pairs(conn)),
      navigation: EhosWeb.Navigation.links(person(conn))
    )
  end

  defp person(conn), do: conn.assigns.current_scope && conn.assigns.current_scope.person

  # The request as it was sent, a parameter per pair, in order. Plug's parameters are not used: it
  # keeps the last of a repeated key and merges `key[]` into `key`, where RFC 8707 repeats
  # `resource`, and something in front of EHOS may read a request otherwise.
  defp pairs(conn), do: conn.query_string |> URI.query_decoder() |> Enum.to_list()

  defp names(pairs), do: Enum.map(pairs, &elem(&1, 0))

  # RFC 6749 §3.1, §3.2: a parameter is sent at most once, except the `repeatable` ones (RFC 8707
  # §2: `resource`). No parameter of the protocol has brackets in its name.
  defp malformed?(names, repeatable) do
    keys = Enum.reject(names, &(&1 in repeatable))
    Enum.any?(keys, &String.contains?(&1, "[")) or length(keys) != length(Enum.uniq(keys))
  end

  # What `Ehos.SignIn` decides on: each parameter once, and `resource` as every value sent.
  defp params(pairs) do
    {resources, others} = Enum.split_with(pairs, &(elem(&1, 0) == "resource"))
    params = Map.new(others)

    case Enum.map(resources, &elem(&1, 1)) do
      [] -> params
      [one] -> Map.put(params, "resource", one)
      many -> Map.put(params, "resource", many)
    end
  end

  # The request, made again once the person has signed in. Without `prompt=login` or `max_age`,
  # which that sign-in has satisfied: asked again, they could send the person to sign in for ever,
  # `max_age=0` whenever the return crosses a second.
  defp again(pairs) do
    Enum.flat_map(pairs, fn
      {"max_age", _value} ->
        []

      {"prompt", value} ->
        case value |> String.split(" ", trim: true) |> Enum.reject(&(&1 == "login")) do
          [] -> []
          rest -> [{"prompt", Enum.join(rest, " ")}]
        end

      pair ->
        [pair]
    end)
  end

  @doc false
  # RP-Initiated Logout 1.0 §2, by GET: a navigation of the browser, which carries the console's
  # session cookie (SameSite=Lax), where a form posted from the application's site would not.
  def end_session(conn, _params) do
    pairs = pairs(conn)

    if malformed?(names(pairs), ["resource"]),
      do: refused(conn, :repeated_parameter),
      else: decide_end_session(conn, params(pairs))
  end

  defp decide_end_session(conn, params) do
    session = Ehos.Accounts.session_sign_in(get_session(conn, :person_token))

    case SignIn.end_session(params, conn.assigns.current_scope, session) do
      {:sign_out, target} ->
        sign_out(conn, target)

      {:confirm, request} ->
        render(conn, :confirm_sign_out,
          request: request,
          navigation: EhosWeb.Navigation.links(person(conn))
        )

      {:refused, reason} ->
        refused(conn, reason)
    end
  end

  @doc false
  # The person's own confirmation, posted from EHOS's page with its CSRF token.
  def confirm_end_session(conn, params) do
    case SignIn.confirm_end_session(params) do
      {:sign_out, _target} -> sign_out_from_form(conn, params)
      {:refused, reason} -> refused(conn, reason)
    end
  end

  defp sign_out(conn, :no_redirect),
    do: EhosWeb.PersonAuth.log_out_person(conn, to: ~p"/oauth/end_session/done")

  defp sign_out(conn, url), do: EhosWeb.PersonAuth.log_out_person(conn, external: url)

  # After the confirmation's form, a redirect to the application would end the redirects that
  # followed it, which the console's `form-action 'self'` refuses; and a page answering the POST
  # would post it again on a reload. So: 303 to a page of EHOS's own, which leaves by itself.
  defp sign_out_from_form(conn, params) do
    request = Map.take(params, ~w(client_id post_logout_redirect_uri state))

    conn
    |> EhosWeb.PersonAuth.sign_out_person()
    |> put_status(:see_other)
    |> redirect(to: ~p"/oauth/end_session/done?#{request}")
  end

  @doc false
  # Where a sign-out ends: the client's post-logout address, checked again here, or none.
  def signed_out(conn, params) do
    return_to =
      case SignIn.confirm_end_session(params) do
        {:sign_out, url} when is_binary(url) -> url
        _none_or_refused -> nil
      end

    render(conn, :signed_out, return_to: return_to, navigation: [])
  end

  # The session's sign-in id, kept with its console token (D-64), or nil when nobody is signed in.
  defp sign_in_sid(conn), do: Ehos.Accounts.session_sign_in_sid(get_session(conn, :person_token))

  @doc false
  # Cached as the JWKS is: never answered from before a change.
  def discovery(conn, _params),
    do: conn |> put_resp_header("cache-control", "no-cache") |> json(SignIn.discovery())

  @doc false
  # RFC 6749 §2.3.1, §3.2: the request's parameters in its form body, never in the URL, where
  # logs in front of EHOS would keep a refresh token or an assertion.
  def token(conn, _params) do
    case form_params(conn) do
      {:ok, params} ->
        respond(conn, SignIn.token(params))

      :error ->
        respond(conn, {:error, 400, "invalid_request", "a form body is required"})

      :repeated ->
        respond(
          conn,
          {:error, 400, "invalid_request", "each parameter is sent once, by its plain name"}
        )
    end
  end

  # RFC 6749 §3.2: the request is `application/x-www-form-urlencoded`, not JSON or multipart, and
  # names each parameter once, `resource` too: a token request names one (D-64).
  defp form_params(conn) do
    cond do
      not EhosWeb.FormBodyReader.form?(conn) -> :error
      repeated?(conn) -> :repeated
      true -> {:ok, conn.body_params}
    end
  end

  # The names as the body sent them (EhosWeb.FormBodyReader), as Plug keeps the last of a
  # repeated key. A form body whose names were not kept is a route the reader does not know:
  # raised, not served unchecked.
  defp repeated?(conn), do: malformed?(Map.fetch!(conn.private, :ehos_form_names), [])

  defp respond(conn, response) do
    case response do
      {:ok, body} ->
        conn |> no_store() |> json(body)

      {:error, status, error, description} ->
        conn
        |> no_store()
        |> put_status(status)
        |> json(%{"error" => error, "error_description" => description})
    end
  end

  @doc false
  def userinfo(conn, _params), do: userinfo_for(conn, bearer(conn))

  @doc false
  # RFC 6750 §2.2: from the form body only, sent once.
  def userinfo_form(conn, _params) do
    form? = EhosWeb.FormBodyReader.form?(conn)

    if form? and repeated?(conn),
      do: invalid_userinfo_request(conn, "each parameter is sent once, by its plain name"),
      else: userinfo_from_form(conn, if(form?, do: conn.body_params["access_token"]))
  end

  # A JSON or multipart body's token is not read: RFC 6750 §2.2 sends it in a form.
  defp userinfo_from_form(conn, body) do
    case bearer(conn) do
      # RFC 6750 §2: a request uses one method of sending the token.
      header when is_binary(header) and is_binary(body) ->
        invalid_userinfo_request(conn, "the token is sent one way")

      header ->
        userinfo_for(conn, header || body)
    end
  end

  # RFC 6750 §3.1.
  defp invalid_userinfo_request(conn, description) do
    conn
    |> no_store()
    |> put_resp_header("www-authenticate", ~s(Bearer error="invalid_request"))
    |> put_status(:bad_request)
    |> json(%{"error" => "invalid_request", "error_description" => description})
  end

  defp userinfo_for(conn, access_token) do
    case SignIn.userinfo(access_token) do
      {:ok, claims} ->
        conn |> no_store() |> json(claims)

      # RFC 6750 §3.1: a request with no token is told only the scheme.
      :error when is_nil(access_token) ->
        conn
        |> no_store()
        |> put_resp_header("www-authenticate", "Bearer")
        |> put_status(:unauthorized)
        |> json(%{})

      :error ->
        conn
        |> no_store()
        |> put_resp_header("www-authenticate", ~s(Bearer error="invalid_token"))
        |> put_status(:unauthorized)
        |> json(%{"error" => "invalid_token"})
    end
  end

  # RFC 6749 §5.1: a token response is never cached.
  defp no_store(conn),
    do:
      conn
      |> put_resp_header("cache-control", "no-store")
      |> put_resp_header("pragma", "no-cache")

  # RFC 6750 §2.1: the access token in the header, its scheme in any case (RFC 7235 §2.1).
  defp bearer(conn) do
    with [header] <- get_req_header(conn, "authorization"),
         [scheme, token] <- String.split(header, " ", parts: 2),
         "bearer" <- String.downcase(scheme) do
      String.trim_leading(token, " ")
    else
      _none -> nil
    end
  end
end
