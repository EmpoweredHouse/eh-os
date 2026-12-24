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
  alias Ehos.People.Agreements
  alias Ehos.Repo
  alias Ehos.RoleBindings
  alias Ehos.Workloads.Workload

  @read "ehos.people.read"
  @manage "ehos.people.manage"

  @typedoc """
  What `page_people/2` is asked: the states to list, a prefix of the name or the email, at most
  how many, and the `(email, id)` after which the page starts.
  """
  @type page_query :: %{
          states: [Accounts.state()],
          q: String.t() | nil,
          limit: pos_integer(),
          after: {String.t(), Ecto.UUID.t()} | nil
        }

  @doc """
  One page of the people, in the order of their email, for a caller who holds `ehos.people.read`
  at the whole platform (D-80), or an application's workload while its agreement holds (D-81). Only
  a manager may ask for `:disabled`. Returns the page and the
  `(email, id)` the next one starts after, `nil` on the last.

  A refusal is recorded; an allowed read is not, so a form that lists people does not grow the
  record with each view.
  """
  @spec page_people(Scope.t() | nil, page_query()) ::
          {:ok, [Person.t()], {String.t(), Ecto.UUID.t()} | nil} | {:error, :forbidden}
  def page_people(scope, %{states: states, q: q, limit: limit, after: after_key}) do
    capability = if :disabled in states, do: @manage, else: @read

    if may_read?(scope, capability) do
      people =
        Repo.all(
          from(p in Person, order_by: [p.email, p.id], limit: ^(limit + 1))
          |> where(^in_states(states))
          |> where(^starting_with(q))
          |> where(^after_key(after_key))
        )

      {page, more} = Enum.split(people, limit)
      next = if more != [] and page != [], do: key(List.last(page))
      {:ok, page, next}
    else
      refuse_reading(scope, capability, nil)
    end
  end

  @doc """
  The person `id` names, a disabled one included, for a caller who holds `ehos.people.read` at the
  whole platform (D-80), or an application's workload while its agreement holds (D-81). The
  capability is asked before the id is looked up, so a caller without it
  learns nothing of who exists. An id that is not a person's is `:not_found`.
  """
  @spec read_person(Scope.t() | nil, term()) ::
          {:ok, Person.t()} | {:error, :forbidden | :not_found}
  def read_person(scope, id) do
    if may_read?(scope, @read) do
      case Accounts.get_person(id) do
        %Person{} = person -> {:ok, person}
        nil -> {:error, :not_found}
      end
    else
      refuse_reading(scope, @read, id)
    end
  end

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

  # D-81: an application's workload reads what a holder of ehos.people.read does (D-80): it is
  # never listed the disabled, which needs ehos.people.manage, and reads one by id as a reader does;
  # and only while a people manager's agreement for it holds, asked at each call, so a withdrawal
  # refuses the next one.
  # D-112: a person's credential a workload presented grants a role through the application, and
  # reads nobody, neither as the person nor as the workload.
  defp may_read?(%Scope{person: %{}, workload: %Workload{}}, _capability), do: false

  defp may_read?(%Scope{workload: %Workload{} = workload}, capability),
    do:
      capability == @read and
        Agreements.reading?(workload.application_id, workload.environment_id)

  defp may_read?(scope, capability),
    do: Authority.allowed?(scope && scope.person, capability, :platform)

  # Audit keeps an id that names nobody, or is not one, aside in the row's details. A read refused
  # to a workload is a row at most 60 a minute, as its refused calls of EHOS's API are, but counted
  # apart from them, so those do not hide its reads (#974): one looping on a read it may not make
  # cannot fill the record. A person's own are each recorded.
  defp refuse_reading(scope, capability, id) do
    _ =
      if recordable_reading?(scope),
        do:
          Audit.refused(scope, "person.read", :forbidden, capability: capability, subject_id: id)

    {:error, :forbidden}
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
