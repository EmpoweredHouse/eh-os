defmodule EhosWeb.SignInController do
  @moduledoc """
  Serves the OpenID Connect endpoints a workload's pages sign people in through (D-64), over
  `Ehos.SignIn`. Each is mounted by name in the router, so nothing else of the protocol is
  reachable: no registration, PAR, introspection, device flow or CIBA, and revocation only of the
  terminal's own sign-in (D-89).

  The authorization endpoint runs in the browser's session, so the person signed in to the
  console is the person signed in to the application. Where the request may not be redirected, or
  the person may not sign in, EHOS shows its own page instead.
  """

  use EhosWeb, :controller

  alias Ehos.SignIn
  alias Ehos.SignIn.Client
  alias EhosWeb.AnonymousCalls
  alias Plug.Conn.Utils

  # A request a browser carries, and EHOS keeps in the session cookie while the person signs in,
  # as it would be sent again: well below the cookie's 4 KB once signed and encoded, and far above
  # what a client sends.
  @max_request_bytes 1_536

  @doc """
  The most bytes of a request EHOS keeps in the session cookie while the person signs in: a
  client's authorization request, or the console's path to return to.
  """
  @spec max_request_bytes() :: pos_integer()
  def max_request_bytes, do: @max_request_bytes

  @doc """
  `GET /oauth/authorize`: the authorization endpoint, which signs the console's person in to an
  application.
  """
  @spec authorize(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def authorize(conn, _params) do
    pairs = pairs(conn)

    cond do
      byte_size(conn.query_string) > @max_request_bytes -> refused(conn, :too_large)
      malformed?(pairs) -> refused(conn, :repeated_parameter)
      true -> decide(conn, pairs)
    end
  end

  # D-89: a log-in made for this sign-in (EhosWeb.PersonAuth) counts once, whatever is decided.
  defp decide(conn, pairs) do
    {signed_in_for, conn} = take_signed_in_for(conn, pairs)

    case SignIn.authorize(
           params(pairs),
           conn.assigns.current_scope,
           sign_in_sid(conn),
           signed_in_for
         ) do
      {:redirect, url} ->
        redirect(conn, external: url)

      {:sign_in, why} ->
        return_to = continue_path(pairs)

        if byte_size(return_to) > @max_request_bytes do
          refused(conn, :too_large)
        else
          # D-214: a sign-in begun here supersedes an assistant's consent still asked, and the two
          # requests together could pass the session cookie's 4 KB.
          conn
          |> delete_session(:consent_for)
          |> put_session(:person_return_to, return_to)
          |> put_session(:sign_in, %{
            "client_id" => returning_client(return_to),
            "why" => Atom.to_string(why),
            "at" => Ehos.Clock.unix_now()
          })
          |> redirect(to: ~p"/people/log-in")
        end

      # D-214: the person's password, typed for this request, waits beside it for their answer.
      {:consent, consent} ->
        conn
        |> put_session(:consent_for, %{
          "query" => conn.query_string,
          # D-215: the answer counts for the environment the page names, by its id.
          "mark" => Map.put(signed_in_for, "environment", consent.environment_id)
        })
        |> render(:consent,
          client: consent.client_id,
          on_computer?: consent.on_computer?,
          write?: consent.write?,
          environment: consent.environment,
          request: signed_in_for["request"],
          person: person(conn)
        )

      {:refused, refusal} ->
        refused(conn, refusal)
    end
  end

  @doc """
  `OPTIONS` at the token, revocation and discovery endpoints that is no CORS preflight request,
  which `EhosWeb.Plugs.LoopbackCORS` answers before any action (D-214): answered with nothing.
  """
  @spec preflight(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def preflight(conn, _params), do: send_resp(conn, :no_content, "")

  @doc """
  `POST /oauth/authorize/consent`: the person's answer on an assistant's consent page (D-214),
  `read`, `write` or `deny`, for the request that showed it, which is made again with the answer.
  """
  # The answer joins the mark of the password typed for that very request, so the authorization
  # endpoint takes it only for that request, within the mark's minutes. The page names its request
  # by the mark's digest: an answer on an older page, once another request asked in the same
  # browser, is refused rather than taken for the newer one. Through the continue page, as a
  # sign-in returns: the console's `form-action 'self'` refuses a redirect to the client.
  @spec consent(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def consent(conn, %{"answer" => answer, "request" => request})
      when answer in ~w(read write deny) and is_binary(request) do
    case get_session(conn, :consent_for) do
      %{"query" => query, "mark" => %{"request" => ^request} = mark} ->
        conn
        |> delete_session(:consent_for)
        |> put_session(:signed_in_for, Map.put(mark, "consent", answer))
        |> put_status(:see_other)
        |> redirect(to: "/oauth/authorize/continue?" <> query)

      _none ->
        refused(conn, :no_consent)
    end
  end

  def consent(conn, _params), do: refused(conn, :no_consent)

  # The mark, for this very request only: one made for another request's query counts for none.
  # Only a request of the client it names spends it, so a workload's pages signing in meanwhile in
  # another tab leave the terminal's be.
  defp take_signed_in_for(conn, pairs) do
    mark = get_session(conn, :signed_in_for)
    client_id = pairs |> List.keyfind("client_id", 0, {nil, nil}) |> elem(1)

    case mark do
      %{"client_id" => ^client_id} when is_binary(client_id) ->
        digest = EhosWeb.PersonAuth.request_digest(conn.query_string)
        mark = if mark["request"] == digest, do: mark
        {mark, delete_session(conn, :signed_in_for)}

      _none_for_this_client ->
        {nil, conn}
    end
  end

  # #830: the pages of sign-in are drawn bare, whoever is signed in: whoever meets them came to use
  # an application, and may be no one the console is for.
  defp refused(conn, refusal) do
    client_id = pairs(conn) |> List.keyfind("client_id", 0, {nil, nil}) |> elem(1)
    application = refusal == :no_role && SignIn.application_of(client_id, person(conn))

    conn
    |> put_status(if(refusal == :no_role, do: :forbidden, else: :bad_request))
    |> render(:refused,
      refusal: refusal,
      application: application && Client.named(client_id),
      address: application && application.address,
      granted_by: application && application.granted_by,
      again: refusal == :no_role && URI.encode_query(again(pairs(conn))),
      person: person(conn)
    )
  end

  @doc """
  `GET /oauth/authorize/continue`: makes the authorization request again after a sign-in at EHOS.
  """
  # Where a sign-in at EHOS returns: a page that makes the request again, as a navigation of its
  # own. Returned to directly, the redirect to the application would end the redirects that
  # followed the sign-in form, and the console's `form-action 'self'` makes the browser refuse it.
  # It goes to the authorization endpoint only, which decides the request as any other.
  @spec continue(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def continue(conn, _params) do
    render(conn, :continue, authorize: "/oauth/authorize?" <> URI.encode_query(pairs(conn)))
  end

  @doc """
  Where a sign-in at EHOS returns for the authorization request `query`, and its client, as
  `authorize/2` keeps them in the session: the request rebuilt as `authorize/2` makes it again,
  without what a sign-in satisfies. `:error` for a request too long to keep there, naming a
  parameter twice, or naming no client EHOS serves: whoever signs in next is told the client's name
  (#830). The request is decided again, as any other, once someone has signed in.
  """
  @spec sign_in_return(term()) :: {:ok, String.t(), String.t()} | :error
  def sign_in_return(query) when is_binary(query) and byte_size(query) <= @max_request_bytes do
    pairs = decode_pairs(query)
    return_to = continue_path(pairs)
    client_id = returning_client(return_to)

    if not malformed?(pairs) and byte_size(return_to) <= @max_request_bytes and
         is_binary(client_id) and SignIn.application_of(client_id, nil) != nil,
       do: {:ok, return_to, client_id},
       else: :error
  end

  def sign_in_return(_query), do: :error

  # Where a sign-in at EHOS returns for a request: the request made again, without what the sign-in
  # satisfies. D-89's mark for the terminal is a digest of this very path.
  defp continue_path(pairs), do: "/oauth/authorize/continue?" <> URI.encode_query(again(pairs))

  @doc """
  The client a sign-in at EHOS returns to, read from where it returns (`:person_return_to`), or
  `nil` when it returns to the console. The login page names it, since the person came to sign in
  to that application rather than to use the console. Only `authorize/2`, and
  `sign_in_return/1` for a log-out that begins a refused request again (#830), make such a path,
  with each parameter once.

      iex> EhosWeb.SignInController.returning_client("/oauth/authorize/continue?client_id=a%2Fb&state=s")
      "a/b"
      iex> EhosWeb.SignInController.returning_client("/account/profile")
      nil
      iex> EhosWeb.SignInController.returning_client("/oauth/authorize/continue?state=s")
      nil
  """
  @spec returning_client(String.t() | nil) :: String.t() | nil
  def returning_client("/oauth/authorize/continue?" <> query) do
    case URI.decode_query(query) do
      %{"client_id" => client_id} when client_id != "" -> client_id
      _other -> nil
    end
  end

  def returning_client(_return_to), do: nil

  # How long a sign-in at EHOS is in progress for an application once it sent the person to sign
  # in: a mailed link (good for 15 minutes) asked for up to 15 minutes late still goes on to it,
  # and one left behind does not take over a later log-in for the console for long.
  @pending_seconds 30 * 60

  @doc """
  The sign-in to an application in progress, from the session `authorize/2` left: the path it
  returns to (`:person_return_to`) and beside it `:sign_in`, the client, why the person was sent
  to sign in (`t:Ehos.SignIn.outcome/0`: `"again"` is a sign-in too old, D-66) and when. Nil when
  none is, or when it is older than 30 minutes (#178): someone who left it and signs in later for
  the console is not sent on to the application, nor told they sign in to it.

  Only `authorize/2` writes `:sign_in`, together with the path, and a log-out that keeps it, or
  begins a refused request again from `sign_in_return/1` (#830), for whoever signs in next, from
  then (`EhosWeb.PersonAuth.log_out_person_for_sign_in/2`). A path written by anything else names
  no sign-in in progress.
  """
  @spec pending_sign_in(term(), term()) :: %{client_id: String.t(), why: String.t()} | nil
  def pending_sign_in(return_to, %{"client_id" => client_id, "why" => why, "at" => at})
      when is_binary(client_id) and is_binary(why) and is_integer(at) do
    if Ehos.Clock.unix_now() - at <= @pending_seconds and returning_client(return_to) == client_id,
      do: %{client_id: client_id, why: why}
  end

  def pending_sign_in(_return_to, _sign_in), do: nil

  defp person(conn), do: conn.assigns.current_scope && conn.assigns.current_scope.person

  # The request as it was sent, a parameter per pair, in order. Plug's parameters are not used: it
  # keeps the last of a repeated key and merges `key[]` into `key`, where RFC 8707 repeats
  # `resource`, and something in front of EHOS may read a request otherwise.
  defp pairs(conn), do: decode_pairs(conn.query_string)

  # A query or a form body's pairs, in order. An empty segment, `a=1&&b=2`, names nothing, and
  # Plug skips it too (#168). Decoded, it would be `{"", ""}`, as `=` is, which Plug reads as the
  # name "".
  defp decode_pairs(query) do
    query
    |> String.split("&")
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("&")
    |> URI.query_decoder()
    |> Enum.to_list()
  end

  # RFC 6749 §3.1: a parameter is sent at most once, except `resource` (RFC 8707 §2). No parameter
  # of the protocol has brackets in its name.
  defp malformed?(pairs) do
    keys = pairs |> Enum.map(&elem(&1, 0)) |> Enum.reject(&(&1 == "resource"))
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

  @doc "`GET /oauth/end_session`: asks the person to confirm an application's sign-out."
  # RP-Initiated Logout 1.0 §2, by GET: a navigation of the browser, which carries the console's
  # session cookie (SameSite=Lax), where a form posted from the application's site would not.
  @spec end_session(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def end_session(conn, _params) do
    pairs = pairs(conn)

    if malformed?(pairs),
      do: refused(conn, :repeated_parameter),
      else: decide_end_session(conn, params(pairs))
  end

  defp decide_end_session(conn, params) do
    session = Ehos.Accounts.session_sign_in(get_session(conn, :person_token))

    case SignIn.end_session(params, conn.assigns.current_scope, session) do
      {:sign_out, target} ->
        sign_out(conn, target)

      {:confirm, request} ->
        client_id = request["client_id"]
        application = SignIn.application_of(client_id, nil)

        render(conn, :confirm_sign_out,
          request: request,
          application: application && Client.named(client_id),
          address: application && application.address,
          person: person(conn)
        )

      {:refused, reason} ->
        refused(conn, reason)
    end
  end

  @doc "`POST /oauth/end_session`: signs the person out on their confirmation."
  # The person's own confirmation, posted from EHOS's page with its CSRF token.
  @spec confirm_end_session(Plug.Conn.t(), map()) :: Plug.Conn.t()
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

  @doc "`GET /oauth/end_session/done`: where a sign-out ends."
  # Where a sign-out ends: the client's post-logout address, checked again here, or none.
  @spec signed_out(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def signed_out(conn, params) do
    return_to =
      case SignIn.confirm_end_session(params) do
        {:sign_out, url} when is_binary(url) -> url
        _none_or_refused -> nil
      end

    render(conn, :signed_out, return_to: return_to)
  end

  # The session's sign-in id, kept with its console token (D-64), or nil when nobody is signed in.
  defp sign_in_sid(conn), do: Ehos.Accounts.session_sign_in_sid(get_session(conn, :person_token))

  @doc "`GET /.well-known/openid-configuration`: the OpenID Connect discovery document."
  # Cached as the JWKS is: never answered from before a change.
  @spec discovery(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def discovery(conn, _params),
    do: conn |> put_resp_header("cache-control", "no-cache") |> json(SignIn.discovery())

  @doc "`POST /oauth/token`: the token endpoint."
  # RFC 6749 §2.3.1, §3.2: the request's parameters in its form body, never in the URL, where
  # logs in front of EHOS would keep a refresh token or an assertion.
  @spec token(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def token(conn, _params) do
    case form_params(conn) do
      {:ok, params} -> respond(conn, SignIn.token(params))
      {:error, error, description} -> refuse(conn, 400, error, description)
    end
  end

  @doc "`POST /oauth/revoke`: revokes a refresh token."
  # RFC 7009 §2.1: a form body, as the token endpoint's, read the same way (D-89).
  @spec revoke(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def revoke(conn, _params) do
    case form_params(conn) do
      {:ok, params} -> respond_revoked(conn, SignIn.revoke(params))
      {:error, error, description} -> refuse(conn, 400, error, description)
    end
  end

  # RFC 6749 §3.2: the request is `application/x-www-form-urlencoded`, not JSON or multipart, and
  # each of its parameters is sent at most once. It is read from the body as it was sent
  # (EhosWeb.Plugs.TokenBody), since the parser keeps only a repeated key's last value. The media
  # type is matched whole, as the parsers match it: `application/x-www-form-urlencoded+json` is
  # JSON to them, which EhosWeb.StorableText has read as JSON. A form body the reader did not keep
  # raises, rather than be read as a form with nothing in it.
  defp form_params(conn) do
    case form_pairs(conn) do
      {:ok, pairs} -> once(pairs)
      :error -> {:error, "invalid_request", "a form body is required"}
    end
  end

  # The pairs of a form body, as EhosWeb.Plugs.TokenBody kept it, or `:error` for any other body.
  # A form body the reader did not keep raises, rather than be read as a form with nothing in it.
  defp form_pairs(conn) do
    with [content_type] <- get_req_header(conn, "content-type"),
         {:ok, "application", "x-www-form-urlencoded", _params} <-
           Utils.content_type(content_type) do
      {:ok, conn.private |> Map.fetch!(:ehos_token_body) |> decode_pairs()}
    else
      _other -> :error
    end
  end

  # RFC 8707 §2.2 lets a token request name more than one resource, but a credential EHOS issues
  # has one audience (D-64), so it is invalid_target; any other parameter sent twice is malformed.
  # No parameter of the protocol has brackets in its name: the parser reads `resource[]=B` as
  # `resource`, and `code=A&code[]=B` as `code` B alone, so a request that names one is refused
  # rather than read otherwise than the parser and EhosWeb.StorableText read it.
  defp once(pairs) do
    keys = Enum.map(pairs, &elem(&1, 0))
    repeated = for {key, n} <- Enum.frequencies(keys), n > 1, do: key

    cond do
      Enum.any?(keys, &String.contains?(&1, "[")) ->
        {:error, "invalid_request", "no parameter has brackets in its name"}

      repeated == ["resource"] ->
        {:error, "invalid_target", "one resource per request: a credential has one audience"}

      repeated != [] ->
        {:error, "invalid_request", "a parameter is sent more than once"}

      true ->
        {:ok, Map.new(pairs)}
    end
  end

  defp respond(conn, {:ok, body}), do: conn |> no_store() |> json(body)

  # A limit of a client, a person or a repository EHOS knows, so not a refused credential.
  defp respond(conn, {:slow_down, description, retry_after_ms}),
    do: AnonymousCalls.slow_down(conn, description, AnonymousCalls.seconds(retry_after_ms))

  defp respond(conn, {:error, status, error, description}),
    do: refuse(conn, status, error, description)

  # RFC 7009 §2.2: a token that ends nothing is answered as one that ended a sign-in, until its
  # caller's address sent too many (D-262).
  defp respond_revoked(conn, {:ok, :ended}), do: conn |> no_store() |> json(%{})

  defp respond_revoked(conn, {:ok, :nothing}),
    do: AnonymousCalls.refused(conn, :oauth, &(&1 |> no_store() |> json(%{})))

  defp respond_revoked(conn, {:error, status, error, description}),
    do: refuse(conn, status, error, description)

  defp refuse(conn, status, error, description) do
    AnonymousCalls.refused(conn, :oauth, fn conn ->
      conn
      |> no_store()
      |> put_status(status)
      |> json(%{"error" => error, "error_description" => description})
    end)
  end

  @doc "`GET /oauth/userinfo`: the signed-in person's claims, for a bearer token."
  @spec userinfo(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def userinfo(conn, _params), do: userinfo_for(conn, bearer(conn))

  @doc "`POST /oauth/userinfo`: the signed-in person's claims, for a token in the form body."
  # RFC 6750 §2.2: from the form body only.
  # The token is read from the body as it was sent (EhosWeb.Plugs.TokenBody), since the parser
  # keeps only a repeated key's last value; a JSON or multipart body's is not read at all (#124).
  @spec userinfo_form(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def userinfo_form(conn, _params) do
    case body_tokens(conn) do
      {:ok, sent} -> userinfo_sent(conn, bearer(conn), sent)
      {:error, description} -> invalid_userinfo_request(conn, description)
    end
  end

  # The tokens a form body sends, as the token endpoint reads its parameters: a request the parser
  # would read otherwise, by another of several content types or a bracketed name, is refused.
  defp body_tokens(conn) do
    case {get_req_header(conn, "content-type"), form_pairs(conn)} do
      {[_first, _second | _more], _pairs} ->
        {:error, "one content type is sent"}

      {_type, {:ok, pairs}} ->
        access_tokens(pairs)

      {_type, :error} ->
        {:ok, []}
    end
  end

  defp access_tokens(pairs) do
    if Enum.any?(pairs, fn {name, _value} -> String.contains?(name, "[") end),
      do: {:error, "no parameter has brackets in its name"},
      else: {:ok, for({"access_token", token} <- pairs, do: token)}
  end

  defp userinfo_sent(conn, header, sent) do
    case {header, sent} do
      {_header, [_first, _second | _more]} ->
        invalid_userinfo_request(conn, "the token is sent once")

      # RFC 6750 §2: a request uses one method of sending the token.
      {header, [_body]} when is_binary(header) ->
        invalid_userinfo_request(conn, "the token is sent one way")

      {nil, [body]} ->
        userinfo_for(conn, body)

      {header, []} ->
        userinfo_for(conn, header)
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
        unauthorized(conn, "Bearer", %{})

      :error ->
        unauthorized(conn, ~s(Bearer error="invalid_token"), %{"error" => "invalid_token"})
    end
  end

  defp unauthorized(conn, challenge, body) do
    AnonymousCalls.refused(conn, :oauth, fn conn ->
      conn
      |> no_store()
      |> put_resp_header("www-authenticate", challenge)
      |> put_status(:unauthorized)
      |> json(body)
    end)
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
