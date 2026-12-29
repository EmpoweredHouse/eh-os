defmodule EhosWeb.GrantController do
  @moduledoc """
  Grants and revokes, through an application, a role a rule of the person's own role names
  (D-112), for a person's credential the application's workload presented (`EhosWeb.Plugs.APIAuth`
  with `grants: true`). Each call goes through `Ehos.Grants`, which decides and records;
  `docs/grants-api.md` describes both. A refusal answers `{"error", "message"}` with
  `docs/refusals.md`'s code. The answer never holds a sign-in link: it goes only by mail (D-80).
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Accounts
  alias Ehos.Grants

  @doc "`POST /api/v1/role-bindings/grants`: grants a person a role."
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    case given(params) do
      :ok ->
        conn.assigns.current_scope
        |> Grants.grant(params, &url(~p"/people/log-in/#{&1}"))
        |> granted(conn)

      {:error, :invalid, message} ->
        refuse(conn, :unprocessable_entity, :invalid, message)
    end
  end

  # The person, the binding and how the link went, never the link itself (D-80).
  defp granted({:ok, granted}, conn) do
    conn
    |> put_status(if granted.bound == :now, do: :created, else: :ok)
    |> json(%{
      person: %{
        id: granted.person.id,
        email: granted.person.email,
        state: Accounts.state(granted.person)
      },
      role_binding: %{
        id: granted.binding.id,
        role: granted.binding.role,
        bound: Atom.to_string(granted.bound)
      },
      delivery: Atom.to_string(granted.delivery)
    })
  end

  defp granted({:error, reason}, conn), do: refused(conn, reason)

  @doc """
  `DELETE /api/v1/role-bindings/grants/:person/:role`: takes a granted role from a person.
  """
  @spec delete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete(conn, %{"person" => person, "role" => role}) do
    case Grants.revoke(conn.assigns.current_scope, person, role) do
      {:ok, binding} -> json(conn, %{role_binding: %{id: binding.id, role: binding.role}})
      {:error, reason} -> refused(conn, reason)
    end
  end

  # A request's shape, checked before anything is decided: strings, and a name only if given.
  defp given(params) do
    cond do
      not is_binary(params["email"]) or params["email"] == "" ->
        refuse_given("email is required")

      not is_binary(params["role"]) or params["role"] == "" ->
        refuse_given("role is required")

      not (is_nil(params["name"]) or is_binary(params["name"])) ->
        refuse_given("name must be text")

      true ->
        :ok
    end
  end

  defp refuse_given(message), do: {:error, :invalid, message}

  defp refused(conn, reason) do
    {status, message} = refusal(reason)
    refuse(conn, status, reason, message)
  end

  defp refusal(:forbidden),
    do: {:forbidden, "Only a person, through their application, grants a role under a rule."}

  defp refusal(:not_found), do: {:not_found, "There is no such role binding here."}

  defp refusal(:unknown_role),
    do: {:unprocessable_entity, "That is no role of this application in this environment."}

  defp refusal(:beyond_rule),
    do:
      {:forbidden,
       "None of your roles here may grant that role. Its rule is in the application's contract."}

  defp refusal(:mail_required),
    do:
      {:conflict,
       "This installation sends no mail, so it cannot send the person their sign-in link. Ask " <>
         "someone who manages people to invite them."}

  defp refusal(:person_disabled), do: {:conflict, "They are disabled. Enable them first."}

  defp refusal(:invalid_email), do: {:unprocessable_entity, "That is not an email address."}

  defp refusal(:invalid_name),
    do:
      {:unprocessable_entity,
       "That name cannot be a person's: it is too long or holds a control character."}

  defp refusal(:already_bound),
    do: {:conflict, "That role was bound to them meanwhile. Ask again."}

  defp refusal(:too_many_invitations),
    do:
      {:too_many_requests,
       "Too many invitations from this application, or to this person. Try again later."}

  defp refusal(:too_many_role_changes),
    do:
      {:too_many_requests,
       "You changed #{Grants.changes_a_day()} roles through this application in 24 hours, the most EHOS allows. " <>
         "Try again later, or ask someone who manages role bindings to make the change in the console."}

  defp refusal(:not_mailed),
    do:
      {:bad_gateway,
       "The role is granted, but the mail could not be sent. Grant it again to send a new link."}
end
