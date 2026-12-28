defmodule EhosWeb.Plugs.APIAuth do
  @moduledoc """
  Authenticates a call to EHOS's own API by its credential (D-31, D-33).

  The caller sends `Authorization: Bearer <credential>`, issued by EHOS for the audience `ehos`.
  It proves who is calling and carries no capability: the function the call reaches authorizes
  it against the database, as it does for the console. A valid credential of a person who is not
  disabled gives the connection `@current_scope`, with `via: :api` for the audit record.

  Anything else is answered 401 with a `WWW-Authenticate` challenge (RFC 6750) and reaches
  nothing. Past 600 of these a minute from one address, 429 `too_many_calls` takes the place of the
  401 (`EhosWeb.AnonymousCalls`, D-262). A credential refused on its own claims, or none, is not recorded, as a console request
  without a session is not: nothing was decided about a principal. A verified credential is
  refused on what EHOS holds: its subject is looked up, and one who does not exist is refused as
  `unknown_principal`, with no row, and one disabled as `disabled`, which is a decision on their
  state and is recorded as a refused `api.call`.

  An answer to a person's credential carries the warning before the Enterprise license ends, as a
  header (`EhosWeb.EnterpriseWarning.headers/3`); the option `licensing_node:` names the licensing
  node whose memory it reads, the node's own by default.

  A credential an application's workload exchanged for a person, which names the workload
  in `act`, is admitted only by a pipeline that says `grants: true`, with a scope that holds the
  person and the workload (`Ehos.Accounts.Scope.presented/2`), while the person is not disabled and
  the workload exists. On any other route it is refused (403) and recorded; a path the API does not
  have refuses it as it refuses every credential, `no_route` (`EhosWeb.UnknownPathController`).
  """

  @behaviour Plug

  import Plug.Conn

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Credentials
  alias Ehos.DeploymentIdentities
  alias Ehos.Workloads
  alias Ehos.Workloads.Workload
  alias EhosWeb.{AnonymousCalls, EnterpriseWarning}

  @impl true
  def init(opts) do
    %{
      workloads: Keyword.get(opts, :workloads, false),
      deployment_identities: Keyword.get(opts, :deployment_identities, false),
      grants: Keyword.get(opts, :grants, false),
      licensing_node: Keyword.get(opts, :licensing_node)
    }
  end

  @impl true
  def call(conn, admits) do
    with {:ok, token} <- bearer(conn),
         {:ok, claims} <- Credentials.verify(token, "ehos"),
         {:ok, scope} <- principal(conn, claims, admits) do
      # D-97: what is held open past the request, a tail of the logs, ends with the credential.
      conn
      |> assign(:current_scope, scope)
      |> assign(:credential_expires_at, claims["exp"])
      |> assign(:credential_jti, claims["jti"])
      # D-247: the warning before the Enterprise license ends, to a person's credential.
      |> EnterpriseWarning.headers(scope, admits.licensing_node)
    else
      {:error, reason}
      when reason in [:workload, :deployment_identity, :presented, :no_console] ->
        forbidden(conn, reason)

      {:error, reason} ->
        refuse(conn, reason)
    end
  end

  # D-112: a person's credential a workload exchanged names the workload in `act`, which EHOS
  # signed, so it is never taken for the person's own.
  defp principal(conn, %{"act" => act} = claims, admits), do: presented(conn, claims, act, admits)

  # A person, or, by the same claims, a workload (D-81) or a deployment identity (D-110): the
  # subject is one of them.
  defp principal(conn, %{"sub" => id} = claims, admits) do
    case Workloads.fetch(id) do
      %Workload{} = workload when admits.workloads ->
        {:ok, Scope.workload(workload)}

      # Bounded as a presented credential's refusals are, by the credential and the workload, but
      # counted apart from them, so the workload's own cannot hide a person's.
      %Workload{} = workload ->
        _ =
          if Audit.recordable?(workload_refusals(claims, :workload, workload)) do
            Audit.refused(Scope.workload(workload), "api.call", :forbidden,
              subject_id: workload.id,
              details: request(conn, claims)
            )
          end

        {:error, :workload}

      nil ->
        person_or_identity(conn, claims, admits)
    end
  end

  # A pipeline's credential names the client EHOS reserves for it, which EHOS signs, so a person's
  # call is never looked up as an identity's.
  defp person_or_identity(conn, claims, admits) do
    if DeploymentIdentities.credential?(claims) do
      case DeploymentIdentities.admitted(claims) do
        :not_an_identity -> {:error, :unknown_principal}
        admitted -> identity(conn, claims, admitted, admits.deployment_identities)
      end
    else
      with {:ok, person} <- person(conn, claims), do: {:ok, Scope.api(person)}
    end
  end

  # D-110: admitted only by a pipeline that says so, and only while its trust, its person, their
  # GitHub account and their capability hold, checked on each call; a refusal is recorded with the
  # identity and the person it acted for.
  defp identity(_conn, _claims, {:ok, identity}, true),
    do: {:ok, Scope.deployment_identity(%{identity | on_behalf_of: nil}, identity.on_behalf_of)}

  defp identity(conn, claims, {:ok, identity}, false),
    do: refused_identity(conn, claims, identity, :forbidden, :deployment_identity)

  defp identity(conn, claims, {:error, :revoked, identity}, _admits),
    do: refused_identity(conn, claims, identity, :revoked, :revoked)

  # A refusal names the person the credential acts for, from its claims when the person is no
  # longer theirs to load. At most 60 a minute of one credential, and 60 of all its identity's,
  # are rows; past them the call is refused all the same, unrecorded, so credentials looping on a
  # route they may not call cannot fill the record.
  defp refused_identity(conn, claims, identity, reason, refusal) do
    _ = record_refusal(conn, claims, identity, reason)
    {:error, refusal}
  end

  defp record_refusal(conn, claims, identity, reason) do
    if recordable?(claims, identity) do
      person = identity.on_behalf_of || claimed_person(claims)

      _ =
        Audit.refused(
          Scope.deployment_identity(%{identity | on_behalf_of: nil}, person),
          "api.call",
          reason,
          scope: {:application, identity.application_id},
          subject_id: identity.id,
          details: request(conn, claims)
        )
    end
  end

  defp recordable?(claims, identity),
    do:
      Audit.recordable?([
        "api_refused:credential:#{claims["jti"]}",
        "api_refused:identity:#{identity.id}"
      ])

  defp claimed_person(claims) do
    case Ecto.UUID.cast(claims["ehos_on_behalf_of"]) do
      {:ok, id} -> %Person{id: id}
      :error -> nil
    end
  end

  defp presented(conn, claims, %{"sub" => workload_id}, admits) when is_binary(workload_id) do
    with %Workload{} = workload <- Workloads.fetch(workload_id),
         %Person{} = person <- Accounts.get_person(claims["sub"]) do
      scope = Scope.presented(person, workload)

      cond do
        not is_nil(person.disabled_at) ->
          refused_presented(conn, claims, scope, :disabled)

        admits.grants ->
          {:ok, scope}

        true ->
          refused_presented(conn, claims, scope, :forbidden)
      end
    else
      nil -> {:error, :unknown_principal}
    end
  end

  defp presented(_conn, _claims, _act, _admits), do: {:error, :malformed}

  # A refusal names the person and the workload. At most 60 a minute of one credential, and 60 of
  # all its workload's, are rows, as for a pipeline's; past them the call is refused all the same,
  # unrecorded, so a workload looping on a route it may not call cannot fill the record.
  defp refused_presented(conn, claims, scope, reason) do
    _ =
      if Audit.recordable?(workload_refusals(claims, :presented, scope.workload)) do
        _ =
          Audit.refused(scope, "api.call", reason,
            scope: {:application, scope.workload.application_id, scope.workload.environment_id},
            subject_id: scope.person.id,
            details: request(conn, claims)
          )
      end

    {:error, if(reason == :disabled, do: :disabled, else: :presented)}
  end

  # What a refused call made with a workload's credential, or a person's it presented, is counted
  # against: the credential, and all of the workload's of that kind.
  defp workload_refusals(claims, kind, %Workload{id: id}),
    do: ["api_refused:credential:#{claims["jti"]}", "api_refused:#{kind}:#{id}"]

  @doc false
  # #980: the 401, or the 429 in its place, this plug answers a credential it does not take, for `EhosWeb.Plugs.Parsers` to
  # answer before it reads a body, as this plug would after, and for `EhosWeb.MeController` to
  # answer a scope its context refuses as this plug answers someone disabled.
  @spec unauthorized(Plug.Conn.t(), atom()) :: Plug.Conn.t()
  def unauthorized(conn, reason), do: refuse(conn, reason)

  @doc false
  # The bearer token of the request, as this plug reads it. RFC 6750: the scheme is
  # case-insensitive, and there is exactly one credential.
  @spec bearer(Plug.Conn.t()) :: {:ok, String.t()} | {:error, :missing}
  def bearer(conn) do
    with [header] <- get_req_header(conn, "authorization"),
         [scheme, token] when token != "" <- String.split(header, " ", parts: 2),
         "bearer" <- String.downcase(scheme) do
      {:ok, token}
    else
      _missing -> {:error, :missing}
    end
  end

  defp person(conn, %{"sub" => id} = claims) do
    case Accounts.get_person(id) do
      %Person{disabled_at: nil} = person ->
        console(conn, claims, person)

      %Person{} = person ->
        _ =
          Audit.refused(Scope.api(person), "api.call", :disabled,
            subject_id: person.id,
            details: request(conn, claims)
          )

        {:error, :disabled}

      nil ->
        {:error, :unknown_principal}
    end
  end

  # D-131: EHOS's API as oneself is the console's, which a person a process brought in may not
  # open; a credential issued before their `ehos.member` went is refused at the call.
  defp console(conn, claims, person) do
    cond do
      Authority.console?(person) ->
        {:ok, person}

      # At most 60 rows a minute of one credential, as a pipeline's refusals; past them the call is
      # refused all the same, unrecorded, so a credential looping cannot fill the record.
      Audit.recordable?(["api_refused:credential:#{claims["jti"]}"]) ->
        _ =
          Audit.refused(Scope.api(person), "api.call", :missing_capability,
            capability: "ehos.console.use",
            subject_id: person.id,
            details: request(conn, claims)
          )

        {:error, :no_console}

      true ->
        {:error, :no_console}
    end
  end

  defp request(conn, claims) do
    %{
      "jti" => claims["jti"],
      # The path is as sent, slashes and all, so it is cut (D-46).
      "request" => Audit.given("#{conn.method} #{conn.request_path}")
    }
  end

  # Each refusal as `{"error", "message"}`, in docs/refusals.md's words (#314, #328).
  defp forbidden(conn, reason) do
    conn
    |> put_status(:forbidden)
    |> refusal(reason)
  end

  # D-262: counted against the caller's address, and past the limit answered 429 in its place.
  defp refuse(conn, reason) do
    AnonymousCalls.refused(conn, :api, fn conn ->
      conn
      |> put_resp_header("www-authenticate", challenge(reason))
      |> put_status(:unauthorized)
      |> refusal(reason)
    end)
  end

  defp challenge(:missing), do: ~s(Bearer realm="ehos")

  defp challenge(reason),
    do: ~s(Bearer realm="ehos", error="invalid_token", error_description="#{reason}")

  defp refusal(conn, reason) do
    conn
    |> Phoenix.Controller.json(%{error: reason, message: message(reason)})
    |> halt()
  end

  defp message(:missing), do: "You are not signed in. Run `ehosctl login`."
  defp message(:expired), do: "Your sign-in has expired. Run `ehosctl login`."

  defp message(:unknown_key),
    do:
      "This installation does not recognise the key that signed your credential. Sign in " <>
        "again. If the refusal comes again, the application does not have the keys of EHOS " <>
        "yet: try again later."

  defp message(reason) when reason in [:bad_signature, :malformed],
    do: "Your credential is damaged or was not issued by EHOS. Sign in again."

  defp message(:wrong_issuer),
    do: "Your credential was issued by another installation. Choose this one and sign in to it."

  defp message(:wrong_audience), do: "Your credential is for another application or environment."

  defp message(:disabled),
    do: "Your account is disabled. Ask someone who manages people to enable it."

  defp message(:unknown_principal),
    do: "This installation does not know who your credential names. Sign in again."

  defp message(:workload),
    do:
      "An application's credential may only read the people, check what they may do in the " <>
        "application, and send mail."

  defp message(:no_console),
    do:
      "Your account opens its applications, not EHOS itself. Ask a person who manages role " <>
        "bindings to bind ehos.member to you."

  defp message(:presented),
    do:
      "A credential an application exchanged for you may only grant a role its rule lets yours " <>
        "give, through that application."

  defp message(:deployment_identity),
    do:
      "A pipeline's credential may only make, deploy to and remove its application's ephemeral " <>
        "environments."

  defp message(:revoked),
    do:
      "This pipeline's credential no longer holds: its trust was removed, or the person it acts " <>
        "for was disabled, unlinked from the GitHub account, or lost ehos.application.deploy."
end
