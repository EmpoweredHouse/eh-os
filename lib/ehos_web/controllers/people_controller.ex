defmodule EhosWeb.PeopleController do
  @moduledoc """
  Reads and changes the people through EHOS's API (D-80, D-81), and answers an application which of
  them hold its capabilities, for a caller
  `EhosWeb.Plugs.APIAuth` has authenticated and `EhosWeb.Plugs.RateLimit` has let through.
  `Ehos.People` authorizes and records the reads, which an application's workload may make too,
  and `Ehos.Accounts` the changes, as it does for
  the console; `docs/people-api.md` describes each call.

  A person is `{id, email, name, state, second_factor}`, the last left out for an application that
  is given only its own people. A page says whose people it lists and for which capabilities, since
  an EHOS from before the two lists ignores `in` and `capability`: beside a newer one in an upgrade,
  only the answer tells its reader the longer list from the one it asked for. Every write and every refusal is recorded with
  `via: api`; an allowed read is not. A request that is not well formed is answered 422 and
  recorded nowhere, as no decision was made about anyone. A refusal answers `{"error",
  "message"}` with `docs/refusals.md`'s code and the console's sentence.
  """

  use EhosWeb, :controller

  alias Ehos.Accounts
  alias Ehos.Accounts.Person
  alias Ehos.Audit
  alias Ehos.People
  alias Ehos.SignIn.Terminals
  alias EhosWeb.PeopleLive
  alias EhosWeb.PersonAuth

  import EhosWeb.APIRefusal, only: [refuse: 4, refuse_changeset: 3, sentence: 1]

  @states %{"invited" => :invited, "joined" => :joined, "disabled" => :disabled}
  # What a request for a page may name; the next page's address carries each it was given.
  @parameters ["in", "capability", "state", "q", "limit", "after"]
  @default_limit 100
  @max_limit 500
  # A prefix longer than any name or email matches nothing, so it is refused; counted in bytes, as
  # one character a person sees can hold any number of code points (D-75).
  @max_q_bytes 2048
  # D-259: assumed, not measured.
  @max_checked_people 100
  @max_capabilities 20

  @doc "`GET /api/v1/people`: a page of the people."
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, params) do
    case page_query(conn, params) do
      {:ok, query} ->
        conn.assigns.current_scope |> People.page_people(query) |> listed(conn, params, query)

      {:error, detail} ->
        unprocessable(conn, detail)
    end
  end

  defp listed({:ok, people, next}, conn, params, query),
    do:
      conn
      |> next_link(params, next)
      |> json(%{
        list: query.list || :company,
        capabilities: Enum.uniq(query.capabilities),
        people: people_listed(people, query.list)
      })

  defp listed({:error, :forbidden}, conn, _params, _query),
    do:
      forbidden(
        conn,
        "Reading the people needs ehos.people.read, and ehos.people.manage for disabled people."
      )

  defp listed({:error, :not_agreed}, conn, _params, query),
    do: refuse(conn, :forbidden, :not_agreed, not_agreed(query))

  defp listed({:error, {:unknown_capabilities, names}}, conn, _params, _query),
    do: unknown_capability(conn, names)

  defp listed({:error, malformed}, conn, _params, _query),
    do: unprocessable(conn, malformed(malformed))

  defp not_agreed(%{capabilities: [_ | _]}),
    do:
      "The application may not list the people who hold its capabilities in this environment. Its " <>
        "active deployment must ask for the check of capabilities, and a person who manages " <>
        "people must agree to it on the People page."

  defp not_agreed(%{list: list}) do
    asked =
      case list do
        :company -> "everyone in the company"
        :application -> "the people with a role in it"
      end

    "The application may not list #{asked} in this environment. Its active deployment must ask " <>
      "for this list, and a person who manages people must agree to it on the People page."
  end

  defp malformed(:list_required),
    do: "in is required: company, or application for the people with a role in this application"

  defp malformed(:list_of_an_application),
    do: "in=application is only for the credential of an application, and this one is a person's"

  defp malformed(:capabilities_of_a_list),
    do: "capability is only for in=application, the people with a role in this application"

  defp malformed({:unknown_parameters, names}),
    do: "EHOS does not know these parameters: #{Enum.join(names, ", ")}"

  defp unknown_capability(conn, names),
    do:
      refuse(
        conn,
        :unprocessable_entity,
        :unknown_capability,
        "The version of the application in force in this environment does not declare these " <>
          "capabilities: #{quoted(names)}. EHOS answered nothing. Name capabilities that this " <>
          "version declares."
      )

  # What the caller wrote, cut as the audit record cuts it, so an answer stays short.
  defp quoted(given), do: Enum.map_join(given, ", ", &Audit.given/1)

  @doc """
  `POST /api/v1/people/capability-checks`: whether each person named holds every capability named,
  in the application and environment of the workload that asks (D-259). It changes nothing, and is a
  `POST` so that the ids stay out of addresses and their logs: only the body is read.
  """
  @spec check_capabilities(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def check_capabilities(conn, _params) do
    with {:ok, people, capabilities} <- check_query(conn.body_params),
         {:ok, checks} <-
           People.check_capabilities(conn.assigns.current_scope, people, capabilities) do
      json(conn, %{
        checks: Enum.map(checks, fn {id, holds?} -> %{person: id, holds_all: holds?} end)
      })
    else
      {:error, reason} -> check_refused(conn, reason)
    end
  end

  defp check_refused(conn, :forbidden),
    do: forbidden(conn, "Only an application's credential checks what people may do in it.")

  defp check_refused(conn, :not_agreed),
    do:
      refuse(
        conn,
        :forbidden,
        :not_agreed,
        "The application may not check which capabilities people hold in this environment. Its " <>
          "active deployment must ask for the check, and a person who manages people must agree " <>
          "to it on the People page."
      )

  defp check_refused(conn, {:unknown_capabilities, names}), do: unknown_capability(conn, names)

  defp check_refused(conn, {:unknown_people, ids}),
    do:
      refuse(
        conn,
        :unprocessable_entity,
        :unknown_person,
        "These ids name no person: #{quoted(ids)}. EHOS answered nothing. Name people by the " <>
          "ids that EHOS gave."
      )

  defp check_refused(conn, detail) when is_binary(detail), do: unprocessable(conn, detail)

  # A field EHOS does not read, such as a scope, could be taken for a part of the answer.
  defp check_query(body) do
    with [] <- Map.keys(body) -- ["people", "capabilities"],
         {:ok, people} <- checked_people(body["people"]),
         {:ok, capabilities} <- checked_capabilities(body["capabilities"]) do
      {:ok, people, capabilities}
    else
      [_ | _] -> {:error, "only people and capabilities can be given, as a JSON object"}
      error -> error
    end
  end

  defp checked_people([_ | _] = given) when length(given) <= @max_checked_people do
    case Enum.reject(given, &person_id?/1) do
      [] -> {:ok, Enum.map(given, &String.downcase/1)}
      malformed -> {:error, "people holds what is not the id of a person: #{quoted(malformed)}"}
    end
  end

  defp checked_people(_given),
    do: {:error, "people is a list of 1 to #{@max_checked_people} ids of people"}

  # In its text form: `Ecto.UUID.cast/1` alone would take sixteen raw bytes too.
  defp person_id?(id),
    do: is_binary(id) and byte_size(id) == 36 and match?({:ok, _id}, Ecto.UUID.cast(id))

  defp checked_capabilities([_ | _] = given) when length(given) <= @max_capabilities do
    if Enum.all?(given, &(is_binary(&1) and &1 != "")),
      do: {:ok, given},
      else: capabilities_refused()
  end

  defp checked_capabilities(_given), do: capabilities_refused()

  defp capabilities_refused,
    do: {:error, "capabilities is a list of 1 to #{@max_capabilities} names of capabilities"}

  @doc "`GET /api/v1/people/:id`: one person."
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"id" => id}) do
    case People.read_person(conn.assigns.current_scope, id) do
      {:ok, person, :company} -> json(conn, %{person: person(person)})
      {:ok, person, :application} -> json(conn, %{person: known_person(person)})
      {:error, :forbidden} -> forbidden(conn, "Reading the people needs ehos.people.read.")
      {:error, :not_found} -> not_found(conn)
    end
  end

  @doc "`POST /api/v1/people`: invites a person."
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    # Refused before the body is read and before the invitation takes D-47's lock, so a caller who
    # may not invite is answered 403 and recorded whatever they send, and cannot hold every change
    # to the bindings up; the invitation asks again under the lock.
    with :ok <- Accounts.may_manage_people(conn.assigns.current_scope, "person.invite"),
         {:ok, email} <- given_text(params, "email", required: true),
         {:ok, name} <- given_text(params, "name"),
         {:ok, confirm} <- given_confirm(params) do
      conn.assigns.current_scope
      |> People.invite_person(email, &url(~p"/people/log-in/#{&1}"),
        name: name,
        hand_link: false,
        confirm: confirm
      )
      |> invited(conn)
    else
      error -> refused(conn, error)
    end
  end

  @doc "`PATCH /api/v1/people/:id`: renames a person."
  @spec update(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def update(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope

    # The capability first, then the body, and the name only from the body: null or blank removes
    # it.
    with {:ok, person} <- Accounts.person_to_manage(scope, "person.rename", id),
         :ok <- only_name(conn.body_params),
         {:ok, name} <- new_name(conn.body_params),
         {:ok, renamed} <- Accounts.rename_person(scope, person, name) do
      json(conn, %{person: person(renamed)})
    else
      # Only their own name is refused so: the caller was disabled after EhosWeb.Plugs.APIAuth let
      # them through, which it answers as it would have then (docs/refusals.md).
      {:error, :disabled} ->
        refuse(
          conn,
          :unauthorized,
          :disabled,
          "Your account is disabled. Ask someone who manages people to enable it."
        )

      error ->
        refused(conn, error)
    end
  end

  @doc "`POST /api/v1/people/:id/disable`: disables a person and ends their sessions."
  @spec disable(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def disable(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope

    with {:ok, person} <- Accounts.person_to_manage(scope, "person.disable", id),
         {:ok, {disabled, tokens}} <- Accounts.disable_person(scope, person) do
      # Their sessions end now, open console pages included, as when disabled in the console.
      :ok = PersonAuth.disconnect_sessions(tokens)
      json(conn, %{person: person(disabled)})
    else
      error -> refused(conn, error)
    end
  end

  @doc "`POST /api/v1/people/:id/enable`: enables a disabled person again."
  @spec enable(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def enable(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope

    with {:ok, person} <- Accounts.person_to_manage(scope, "person.enable", id),
         {:ok, enabled} <- Accounts.enable_person(scope, person) do
      json(conn, %{person: person(enabled)})
    else
      error -> refused(conn, error)
    end
  end

  @doc """
  Has EHOS mail the person a link that sets a new password, as the people page does (D-163), and
  answers `202` with the person and `"delivery": "mailed"`. The link goes to the person only:
  without mail the reset is refused as `mail_required`.
  """
  @spec reset_password(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def reset_password(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope

    with {:ok, person} <- Accounts.person_to_manage(scope, "person.password_reset", id),
         {:ok, person} <-
           Accounts.reset_person_password(scope, person, &url(~p"/people/log-in/#{&1}")) do
      conn |> put_status(:accepted) |> json(%{person: person(person), delivery: "mailed"})
    else
      {:error, reason} when reason in [:mail_required, :too_many_links, :not_mailed] ->
        reset_refused(conn, reason)

      {:error, :disabled} ->
        refuse(conn, :conflict, :person_disabled, PeopleLive.reset_refusal(:disabled))

      error ->
        refused(conn, error)
    end
  end

  @doc """
  `POST /api/v1/people/:id/invitation-resend`: has EHOS mail an invited person the invitation link
  of their application again, as the people page does (D-207), and answers `202` with the person
  and `"delivery": "mailed"`. It binds nothing and ends no link. Without mail it is refused as
  `mail_required`.
  """
  @spec resend_invitation(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def resend_invitation(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope

    with {:ok, person} <- Accounts.person_to_manage(scope, "person.invitation_resend", id),
         {:ok, person} <- People.resend_invitation(scope, person, &url(~p"/people/log-in/#{&1}")) do
      conn |> put_status(:accepted) |> json(%{person: person(person), delivery: "mailed"})
    else
      {:error, reason}
      when reason in [:mail_required, :joined, :no_application_invitation, :disabled] ->
        refuse(conn, :conflict, code(reason), PeopleLive.resend_refusal(reason))

      {:error, :too_many_links} ->
        refuse(
          conn,
          :too_many_requests,
          :too_many_links,
          PeopleLive.resend_refusal(:too_many_links)
        )

      {:error, :not_mailed} ->
        refuse(conn, :bad_gateway, :not_mailed, PeopleLive.resend_refusal(:not_mailed))

      error ->
        refused(conn, error)
    end
  end

  defp reset_refused(conn, :mail_required),
    do: refuse(conn, :conflict, :mail_required, PeopleLive.reset_refusal(:mail_required))

  defp reset_refused(conn, :too_many_links),
    do:
      refuse(conn, :too_many_requests, :too_many_links, PeopleLive.reset_refusal(:too_many_links))

  defp reset_refused(conn, :not_mailed),
    do: refuse(conn, :bad_gateway, :not_mailed, PeopleLive.reset_refusal(:not_mailed))

  @doc """
  Signs every terminal of the person out, as the people page does, recorded as `sign_in.revoke`
  (#375), and answers how many sign-ins it ended. It needs `ehos.people.manage` whoever is named,
  the caller included, and is refused without it before the id is read.
  """
  @spec sign_out_terminals(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def sign_out_terminals(conn, %{"id" => id}) do
    case Terminals.revoke_all(conn.assigns.current_scope, id) do
      {:ok, count} -> json(conn, %{signed_out: count})
      error -> refused(conn, error)
    end
  end

  @doc """
  `POST /api/v1/people/:id/mailbox-codes`: gives the person a code that stands in for their mailbox
  once, for the `purpose` the body names, as the people page does (D-257), and answers `201` with
  the person, the code and when it expires. The code is in this answer only: EHOS keeps its hash.
  """
  @spec give_mailbox_code(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def give_mailbox_code(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope

    with {:ok, person} <- Accounts.person_to_manage(scope, "person.mailbox_code", id),
         {:ok, purpose} <- mailbox_code_purpose(conn.body_params),
         {:ok, {code, expires_at}} <- Accounts.give_mailbox_code(scope, person, purpose) do
      conn
      # The answer carries a code that stands in for a mailbox: nothing on the way keeps it.
      |> put_resp_header("cache-control", "no-store")
      |> put_status(:created)
      |> json(%{
        person: person(person),
        purpose: Atom.to_string(purpose),
        code: code,
        expires_at: DateTime.to_iso8601(expires_at)
      })
    else
      {:error, :platform_administrator} ->
        refuse(
          conn,
          :forbidden,
          :platform_administrator,
          PeopleLive.mailbox_code_refusal(:platform_administrator)
        )

      {:error, reason}
      when reason in [
             :self,
             :mail_required,
             :mail_enabled,
             :has_second_factor,
             :disabled,
             :no_change
           ] ->
        refuse(conn, :conflict, code(reason), PeopleLive.mailbox_code_refusal(reason))

      error ->
        refused(conn, error)
    end
  end

  @doc """
  `DELETE /api/v1/people/:id/second-factors`: removes every second factor of the person, as the
  people page does after a lost phone (D-257), and answers with the person. EHOS signs them out
  everywhere, and they set a new password before they sign in again.
  """
  @spec remove_second_factors(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def remove_second_factors(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope

    with {:ok, person} <- Accounts.person_to_manage(scope, "person.second_factors_remove", id),
         {:ok, tokens} <- Accounts.remove_second_factors(scope, person) do
      :ok = EhosWeb.PersonAuth.disconnect_sessions(tokens)
      json(conn, %{person: person(person)})
    else
      error -> second_factor_refused(conn, error)
    end
  end

  @doc """
  `POST /api/v1/people/:id/second-factor-count`: lets the person enter the codes of their second
  factor again, after too many wrong codes, as the people page does (D-257), and answers with the
  person.
  """
  @spec count_again(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def count_again(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope

    with {:ok, person} <- Accounts.person_to_manage(scope, "person.second_factor_count", id),
         {:ok, person} <- Accounts.start_second_factor_count_again(scope, person) do
      json(conn, %{person: person(person)})
    else
      error -> second_factor_refused(conn, error)
    end
  end

  defp second_factor_refused(conn, {:error, :platform_administrator}),
    do:
      refuse(
        conn,
        :forbidden,
        :platform_administrator,
        PeopleLive.second_factor_refusal(:platform_administrator)
      )

  defp second_factor_refused(conn, {:error, reason}) when reason in [:self, :no_second_factor],
    do: refuse(conn, :conflict, reason, PeopleLive.second_factor_refusal(reason))

  defp second_factor_refused(conn, error), do: refused(conn, error)

  # D-257: a purpose is named, never assumed, so a code for one cannot be read as one for another.
  defp mailbox_code_purpose(%{"purpose" => purpose}) when is_binary(purpose) do
    case Enum.find(Accounts.mailbox_code_purposes(), &(Atom.to_string(&1) == purpose)) do
      nil -> purpose_refused()
      purpose -> {:ok, purpose}
    end
  end

  defp mailbox_code_purpose(_body), do: purpose_refused()

  defp purpose_refused,
    do:
      {:error,
       "purpose must be " <>
         Enum.map_join(Accounts.mailbox_code_purposes(), " or ", &Atom.to_string/1)}

  # The answer to an invitation: the person, and how the link went, never the link itself (D-80).
  defp invited({:ok, person, delivery}, conn) do
    delivery = if delivery == :mailed, do: "mailed", else: "none"
    conn |> put_status(:created) |> json(%{person: person(person), delivery: delivery})
  end

  defp invited(error, conn), do: refused(conn, error)

  defp refused(conn, {:error, :forbidden}), do: forbidden(conn, PeopleLive.manage_refusal())

  defp refused(conn, {:error, :not_found}), do: not_found(conn)

  defp refused(conn, {:error, %Ecto.Changeset{} = changeset}),
    do: refuse_changeset(conn, :unprocessable_entity, changeset)

  defp refused(conn, {:error, detail}) when is_binary(detail), do: unprocessable(conn, detail)

  defp refused(conn, {:error, reason}) when is_atom(reason) do
    {status, message} = refusal(reason)
    refuse(conn, status, code(reason), message)
  end

  # The record keeps `disabled`; the answer says whose, since `disabled` alone is the caller's own
  # account, as a rename of themselves and EHOS's API say it (docs/refusals.md, #335).
  defp code(:disabled), do: :person_disabled
  defp code(reason), do: reason

  # The console's sentences (EhosWeb.PeopleLive), without the address the API was not given.
  defp refusal(:joined),
    do:
      {:conflict,
       "They have joined already. They can ask for a sign-in link on the sign-in page."}

  defp refusal(:disabled),
    do: {:conflict, "They are disabled. Enable them, then invite them again."}

  defp refusal(:self), do: {:conflict, "You cannot disable yourself."}

  defp refusal(:last_administrator),
    do:
      {:conflict,
       "That is the last administrator of the platform. " <>
         "Bind ehos.administrator to another person first."}

  # D-207: what the console's warning says, and how to confirm it here.
  defp refusal(:confirmation_required),
    do:
      {:unprocessable_entity,
       PeopleLive.invite_confirmation(nil) <>
         " To invite them into the installation, send the request again with \"confirm\": true."}

  defp refusal(:not_mailed),
    do: {:bad_gateway, "EHOS invited them, but could not send the email. Invite them again."}

  defp refusal(:beyond_inviter),
    do:
      {:forbidden,
       "You cannot invite them without email. They hold roles that you do not hold, and their " <>
         "sign-in link would let you act as them. Ask a people manager who holds those roles, " <>
         "or the installation administrator, to invite them."}

  # D-207: true confirms an invitation of a person an application brought in; absent, null or false
  # asks, as an optional field left out or null is in this body.
  defp given_confirm(params) do
    case Map.get(params, "confirm") do
      nil -> {:ok, false}
      confirm when is_boolean(confirm) -> {:ok, confirm}
      _other -> {:error, "confirm must be true or false"}
    end
  end

  defp new_name(%{"name" => nil}), do: {:ok, ""}
  defp new_name(body), do: given_text(body, "name", required: true)

  # D-80: a manager changes a name, and nothing else of someone.
  defp only_name(body) do
    case Map.keys(body) -- ["name"] do
      [] -> :ok
      other -> {:error, "only name can be changed; refused: #{Enum.join(Enum.sort(other), ", ")}"}
    end
  end

  defp given_text(params, key, opts \\ []) do
    case Map.fetch(params, key) do
      {:ok, value} when is_binary(value) -> {:ok, value}
      {:ok, nil} -> if opts[:required], do: missing(key), else: {:ok, nil}
      {:ok, _other} -> {:error, "#{key} must be text"}
      :error -> if opts[:required], do: missing(key), else: {:ok, nil}
    end
  end

  defp missing(key), do: {:error, "#{key} is required"}

  defp page_query(conn, params) do
    with {:ok, list} <- list(params["in"]),
         :ok <- given_once(conn, list),
         {:ok, capabilities} <- capabilities(params),
         {:ok, states} <- states(params["state"]),
         {:ok, q} <- q(params["q"]),
         {:ok, limit} <- limit(params["limit"]),
         {:ok, after_key} <- after_key(params["after"]) do
      {:ok,
       %{
         list: list,
         capabilities: capabilities,
         unknown: Enum.sort(Map.keys(params) -- @parameters),
         states: states,
         q: q,
         limit: limit,
         after: after_key
       }}
    end
  end

  defp list(nil), do: {:ok, nil}
  defp list("company"), do: {:ok, :company}
  defp list("application"), do: {:ok, :application}
  defp list(_given), do: {:error, "in is company or application"}

  # D-259: the parser keeps the last value of a name given twice, which could name another list or
  # widen a filter. It files `state[]` under `state` and skips an empty pair, and so does this. A
  # request that names no list is answered as before there were two.
  defp given_once(_conn, nil), do: :ok

  defp given_once(conn, _list) do
    names =
      for {name, _value} <- URI.query_decoder(conn.query_string),
          name != "",
          do: name |> String.split("[", parts: 2) |> hd()

    case Enum.uniq(names -- Enum.uniq(names)) do
      [] -> :ok
      repeated -> {:error, "EHOS takes each parameter once: #{Enum.join(repeated, ", ")}"}
    end
  end

  # D-259: the filter lists the joined, so a state beside it would ask for something else.
  defp capabilities(%{"capability" => _given, "state" => _state}),
    do: {:error, "state does not go with capability, which lists only people who have joined"}

  defp capabilities(%{"capability" => given}) when is_binary(given) do
    names = String.split(given, ",", trim: true)

    if length(names) in 1..@max_capabilities, do: {:ok, names}, else: capability_refused()
  end

  defp capabilities(%{"capability" => _given}), do: capability_refused()
  defp capabilities(_params), do: {:ok, []}

  defp capability_refused,
    do: {:error, "capability is a comma-separated list of 1 to #{@max_capabilities} capabilities"}

  defp states(nil), do: {:ok, [:invited, :joined]}

  defp states(given) when is_binary(given) do
    names = given |> String.split(",", trim: true) |> Enum.uniq()

    if names != [] and Enum.all?(names, &Map.has_key?(@states, &1)),
      do: {:ok, Enum.map(names, &Map.fetch!(@states, &1))},
      else: {:error, "state is a comma-separated list of invited, joined and disabled"}
  end

  defp states(_other),
    do: {:error, "state is a comma-separated list of invited, joined and disabled"}

  defp q(nil), do: {:ok, nil}

  defp q(q) when is_binary(q) and q != "" and byte_size(q) <= @max_q_bytes, do: {:ok, q}

  defp q(q) when is_binary(q) and q != "",
    do: {:error, "q is at most #{@max_q_bytes} bytes"}

  defp q(_other), do: {:error, "q is a non-empty prefix of a name or an email"}

  defp limit(nil), do: {:ok, @default_limit}

  defp limit(given) when is_binary(given) do
    case Integer.parse(given) do
      {limit, ""} when limit in 1..@max_limit -> {:ok, limit}
      _other -> {:error, "limit is a whole number from 1 to #{@max_limit}"}
    end
  end

  defp limit(_other), do: {:error, "limit is a whole number from 1 to #{@max_limit}"}

  # The cursor is the last person's email and id, as JSON in unpadded base64url: opaque to the
  # caller, and read back only when both are what they must be.
  defp after_key(nil), do: {:ok, nil}

  defp after_key(cursor) when is_binary(cursor) do
    with {:ok, json} <- Base.url_decode64(cursor, padding: false),
         {:ok, [email, id]} when is_binary(email) and byte_size(email) <= 640 <-
           Jason.decode(json),
         true <- Ehos.Text.storable?(email),
         {:ok, id} <- Ecto.UUID.cast(id) do
      {:ok, {email, id}}
    else
      _invalid -> {:error, "after is not a cursor this API gave"}
    end
  end

  defp after_key(_other), do: {:error, "after is not a cursor this API gave"}

  defp next_link(conn, _params, nil), do: conn

  defp next_link(conn, params, {email, id}) do
    cursor = Base.url_encode64(Jason.encode!([email, id]), padding: false)
    query = params |> Map.take(@parameters) |> Map.put("after", cursor)
    put_resp_header(conn, "link", ~s(<#{url(~p"/api/v1/people?#{query}")}>; rel="next"))
  end

  # D-259: the list of an application's own people does not say who has a second factor.
  defp people_listed(people, :application), do: Enum.map(people, &known_person/1)
  defp people_listed(people, _company), do: people_with_factor(people)

  # D-257: whether a person has a second factor, never which; one query for a page of people.
  defp people_with_factor(people) do
    with_factor = people |> Enum.map(& &1.id) |> Accounts.with_second_factor()
    Enum.map(people, &person(&1, MapSet.member?(with_factor, &1.id)))
  end

  defp person(%Person{} = person), do: person(person, Accounts.second_factor?(person))

  defp person(%Person{} = person, second_factor?),
    do: person |> known_person() |> Map.put(:second_factor, second_factor?)

  defp known_person(%Person{} = person),
    do: %{
      id: person.id,
      email: person.email,
      name: person.name,
      state: Accounts.state(person)
    }

  defp forbidden(conn, message), do: refuse(conn, :forbidden, :forbidden, message)

  defp not_found(conn), do: refuse(conn, :not_found, :not_found, "That person no longer exists.")

  defp unprocessable(conn, detail),
    do: refuse(conn, :unprocessable_entity, :invalid, sentence(detail))
end
