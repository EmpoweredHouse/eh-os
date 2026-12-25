defmodule Ehos.People do
  @moduledoc """
  Reads the company's people for applications (D-80, D-81): a page of the people and one
  person, for a holder of `ehos.people.read` at the whole platform, or an application's workload
  while a people manager's agreement for it holds, asked at each call. `Ehos.People.Agreements`
  holds the agreements. An invitation from the console or the API starts here too, which gives the
  inviter's check. The people themselves, and the other decisions about them, are
  `Ehos.Accounts`'.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Environments,
      Ehos.Principals,
      Ehos.Repo,
      Ehos.RoleBindings,
      Ehos.Workloads
    ],
    exports: [Agreement, Agreements, Parts]

  import Ecto.Query

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.People.{Agreements, Parts}
  alias Ehos.Repo
  alias Ehos.RoleBindings
  alias Ehos.Workloads.Workload

  @read "ehos.people.read"
  @manage "ehos.people.manage"

  @typedoc """
  What `page_people/2` is asked: the list it names, nil when it names none, the states to list, a
  prefix of the name or the email, at most how many, and the `(email, id)` after which the page
  starts. `unknown` holds the names in the request that EHOS does not know.
  """
  @type page_query :: %{
          list: Parts.whose() | nil,
          unknown: [String.t()],
          states: [Accounts.state()],
          q: String.t() | nil,
          limit: pos_integer(),
          after: {String.t(), Ecto.UUID.t()} | nil
        }

  @typedoc """
  Why a page is not one EHOS can answer, whoever asks: a workload that asks in parts named no list
  (`:list_required`), a person named the list of an application (`:list_of_an_application`), or the
  request holds names that EHOS does not know, which could be a misspelt filter.
  """
  @type malformed ::
          :list_required | :list_of_an_application | {:unknown_parameters, [String.t(), ...]}

  @doc """
  One page of the people, in the order of their email, for a caller who holds `ehos.people.read`
  at the whole platform (D-80), or an application's workload as far as its agreement holds (D-81,
  D-259). Only a manager may ask for `:disabled`. Returns the page and the
  `(email, id)` the next one starts after, `nil` on the last.

  The page is of the list named, `:company` or `:application`, the people with a role in the
  workload's application and environment, or it is refused, never of the other. A request that names
  none is for the company, and a workload whose active deployment asks in parts must name one. A
  list that the agreement does not cover is `:not_agreed` when it was named.

  A refusal is recorded; an allowed read is not, so a form that lists people does not grow the
  record with each view, and neither is a malformed request, as no decision was made about anyone.
  """
  @spec page_people(Scope.t() | nil, page_query()) ::
          {:ok, [Person.t()], {String.t(), Ecto.UUID.t()} | nil}
          | {:error, :forbidden | :not_agreed | malformed()}
  def page_people(scope, %{states: states} = query) do
    capability = if :disabled in states, do: @manage, else: @read

    case may_list(scope, query, capability) do
      {:ok, list} ->
        page(scope, list, query)

      {:error, reason} when reason in [:forbidden, :not_agreed] ->
        refuse_reading(scope, reason, capability: capability, details: named(query.list))

      {:error, malformed} ->
        {:error, malformed}
    end
  end

  defp page(scope, list, %{states: states, q: q, limit: limit, after: after_key}) do
    people =
      Repo.all(
        from(p in Person, order_by: [p.email, p.id], limit: ^(limit + 1))
        |> on_list(list, scope)
        |> where(^in_states(states))
        |> where(^starting_with(q))
        |> where(^after_key(after_key))
      )

    {page, more} = Enum.split(people, limit)
    next = if more != [] and page != [], do: key(List.last(page))
    {:ok, page, next}
  end

  defp on_list(query, :company, _scope), do: query

  defp on_list(query, :application, %Scope{workload: %Workload{} = workload}) do
    with_role = RoleBindings.people_with_role(workload.application_id, workload.environment_id)
    from p in query, where: p.id in subquery(with_role)
  end

  defp named(nil), do: %{}
  defp named(list), do: %{"list" => Atom.to_string(list)}

  @doc """
  The person `id` names, a disabled one included, for a caller who holds `ehos.people.read` at the
  whole platform (D-80), or an application's workload while an agreement holds, to either list
  (D-81, D-259), with the list that holds: an application agreed only to its own people is not told
  whether the person has a second factor. The capability is asked before the id is looked up, so a
  caller without it learns nothing of who exists. An id that is not a person's is `:not_found`.
  """
  @spec read_person(Scope.t() | nil, term()) ::
          {:ok, Person.t(), Parts.whose()} | {:error, :forbidden | :not_found}
  def read_person(scope, id) do
    case may_read(scope) do
      {:ok, list} ->
        id |> Accounts.get_person() |> on_record(list)

      {:error, :forbidden} ->
        refuse_reading(scope, :forbidden, capability: @read, subject_id: id)
    end
  end

  defp on_record(nil, _list), do: {:error, :not_found}
  defp on_record(%Person{} = person, list), do: {:ok, person, list}

  @doc """
  Invites a person from the console or EHOS's API, for a caller who holds `ehos.people.manage`
  (D-35): `Ehos.Accounts.invite_person/5`, with the check that a link handed to the inviter gives
  them nothing they could not give themselves, `Ehos.RoleBindings.covers?/2` (D-47).
  """
  @spec invite_person(Scope.t() | nil, String.t(), (String.t() -> String.t()), keyword()) ::
          {:ok, Person.t(), :mailed | {:link, String.t()} | :none}
          | {:error,
             :forbidden
             | :joined
             | :confirmation_required
             | :beyond_inviter
             | :disabled
             | :not_mailed
             | Ecto.Changeset.t()}
  def invite_person(scope, email, magic_link_url_fun, opts \\ []),
    do: Accounts.invite_person(scope, email, magic_link_url_fun, &RoleBindings.covers?/2, opts)

  @doc """
  Mails an invited person their application's invitation link again, for a caller who holds
  `ehos.people.manage` (D-207): `Ehos.Accounts.resend_invitation/4`, with the application's name
  for the mail.
  """
  @spec resend_invitation(Scope.t() | nil, Person.t(), (String.t() -> String.t())) ::
          {:ok, Person.t()}
          | {:error,
             :forbidden
             | :mail_required
             | :disabled
             | :not_found
             | :joined
             | :no_application_invitation
             | :too_many_links
             | :not_mailed}
  def resend_invitation(scope, %Person{} = person, url_fun),
    do: Accounts.resend_invitation(scope, person, url_fun, &application_name/1)

  defp application_name(application_id) do
    case Applications.get_applications([application_id]) do
      [application] -> application.name
      [] -> nil
    end
  end

  # Which list the caller is given: the one the request names, or the company's where it may name
  # none. How the request is put is decided first, as a request that is not well formed is
  # answered so whatever its caller may do.
  # D-81: an application's workload is never listed the disabled, which needs ehos.people.manage.
  # D-112: a person's credential a workload presented grants a role through the application, and
  # reads nobody, neither as the person nor as the workload.
  defp may_list(%Scope{person: %{}, workload: %Workload{}}, _query, _capability),
    do: {:error, :forbidden}

  defp may_list(%Scope{workload: %Workload{} = workload}, query, capability) do
    {names_list?, held} = Agreements.reading(workload.application_id, workload.environment_id)

    with :ok <- known(query, names_list?),
         :ok <- list_named(query, names_list?),
         do: covered(query.list, held, capability)
  end

  defp may_list(_scope, %{list: :application}, _capability),
    do: {:error, :list_of_an_application}

  defp may_list(scope, query, capability) do
    with :ok <- known(query, false) do
      if holds?(scope, capability), do: {:ok, :company}, else: {:error, :forbidden}
    end
  end

  # D-259: a misspelt filter must not widen the answer. A caller that names no list and need not is
  # answered as before there were two, with a name EHOS does not know ignored.
  defp known(%{unknown: []}, _names_list?), do: :ok
  defp known(%{list: nil}, false), do: :ok
  defp known(%{unknown: names}, _names_list?), do: {:error, {:unknown_parameters, names}}

  defp list_named(%{list: nil}, true), do: {:error, :list_required}
  defp list_named(_query, _names_list?), do: :ok

  # A list the agreement does not cover is refused, never narrowed.
  defp covered(_list, _held, @manage), do: {:error, :forbidden}
  defp covered(nil, %Parts{list: :company}, @read), do: {:ok, :company}
  defp covered(nil, _held, @read), do: {:error, :forbidden}
  defp covered(list, %Parts{list: :company}, @read), do: {:ok, list}
  defp covered(list, %Parts{list: list}, @read), do: {:ok, list}
  defp covered(_list, _held, @read), do: {:error, :not_agreed}

  # One person by id, under either list: the application has the id already.
  defp may_read(%Scope{person: %{}, workload: %Workload{}}), do: {:error, :forbidden}

  defp may_read(%Scope{workload: %Workload{} = workload}) do
    case Agreements.holding(workload.application_id, workload.environment_id) do
      %Parts{list: list} -> {:ok, list}
      nil -> {:error, :forbidden}
    end
  end

  defp may_read(scope),
    do: if(holds?(scope, @read), do: {:ok, :company}, else: {:error, :forbidden})

  defp holds?(scope, capability),
    do: Authority.allowed?(scope && scope.person, capability, :platform)

  # Audit keeps an id that names nobody, or is not one, aside in the row's details. A read refused
  # to a workload is a row at most 60 a minute, as its refused calls of EHOS's API are, but counted
  # apart from them, so those do not hide its reads (#974): one looping on a read it may not make
  # cannot fill the record. A person's own are each recorded.
  defp refuse_reading(scope, reason, entry) do
    _ = if recordable_reading?(scope), do: Audit.refused(scope, "person.read", reason, entry)
    {:error, reason}
  end

  defp recordable_reading?(%Scope{workload: %Workload{id: id}}),
    do: Audit.recordable?(["person_read_refused:workload:#{id}"])

  defp recordable_reading?(_scope), do: true

  defp key(%Person{email: email, id: id}), do: {email, id}

  defp in_states(states) do
    Enum.reduce(states, dynamic(false), fn
      :disabled, acc -> dynamic([p], ^acc or not is_nil(p.disabled_at))
      :joined, acc -> dynamic([p], ^acc or (is_nil(p.disabled_at) and not is_nil(p.confirmed_at)))
      :invited, acc -> dynamic([p], ^acc or (is_nil(p.disabled_at) and is_nil(p.confirmed_at)))
    end)
  end

  defp starting_with(nil), do: dynamic(true)

  defp starting_with(q) do
    prefix = String.replace(q, ~r/[\\%_]/u, "\\\\\\0") <> "%"
    dynamic([p], ilike(p.email, ^prefix) or ilike(p.name, ^prefix))
  end

  defp after_key(nil), do: dynamic(true)

  defp after_key({email, id}),
    do:
      dynamic(
        [p],
        fragment("(?, ?) > (?::citext, ?)", p.email, p.id, ^email, type(^id, Ecto.UUID))
      )
end
