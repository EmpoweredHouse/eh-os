defmodule Ehos.SignIn.Terminals do
  @moduledoc """
  Lists and revokes a person's sign-ins from the terminal (D-89), as the console shows them: when
  each was made, when it was last used and when it ends at the latest. The person revokes any of
  theirs, a lost laptop's for one, and a people manager revokes a person's, as they can disable the
  person. Each revocation is recorded as `sign_in.revoke`, like `ehosctl logout`'s, with
  `how: "terminals"` where `ehosctl logout`'s says `"logout"`: the console and EHOS's API (P-4)
  revoke the same way, and the record's `via` says which of them asked.

  A sign-in is one family of refresh tokens of the client `ehosctl`; its one live token says when
  it was last renewed. A people manager's signing-out ends the MCP Inspector's sign-ins too, which
  a password change ends with the terminal's (D-214), and records them apart.
  """

  import Ecto.Query

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Clock
  alias Ehos.Repo
  alias Ehos.SignIn
  alias Ehos.SignIn.{Client, RefreshStore}
  alias Ehos.SignInSessions.RefreshToken

  @manage "ehos.people.manage"

  @typedoc "A terminal's sign-in: its family, when it was made, last used, and when it ends."
  @type t :: %{
          id: String.t(),
          signed_in_at: DateTime.t(),
          last_used_at: DateTime.t(),
          ends_at: DateTime.t()
        }

  @doc """
  The live terminal sign-ins of `person_id`, newest first, as `scope` may see them: their own, or
  anyone's for a people manager. Anyone else sees none.
  """
  @spec list(Scope.t() | nil, Ecto.UUID.t()) :: [t()]
  def list(scope, person_id) do
    if may?(scope, person_id), do: live(person_id), else: []
  end

  @doc """
  Revokes the terminal sign-in `id` of `person_id`, for `scope`, and records it. `:forbidden` for
  someone neither that person nor a people manager, `:not_found` for a sign-in that is not theirs
  or has ended. A person naming a sign-in not in their own list decides nothing about anyone, so
  it is answered and not recorded: a page cannot fill the record by sending it again and again. A
  people manager's request is a decision about the person either way, and is recorded.
  """
  @spec revoke(Scope.t() | nil, Ecto.UUID.t(), String.t()) ::
          :ok | {:error, :forbidden | :not_found}
  def revoke(scope, person_id, id) when is_binary(id) do
    if own?(scope, person_id) and not live?(person_id, id) do
      {:error, :not_found}
    else
      scope |> decide(person_id, :person, fn -> revoke_one(person_id, id) end) |> one()
    end
  end

  defp one({:ok, 1}), do: :ok
  defp one({:error, reason}), do: {:error, reason}

  defp revoke_one(person_id, id) do
    if live?(person_id, id) do
      :ok = RefreshStore.revoke_family(id)
      {:ok, %{"families" => [id]}, person_id}
    else
      {:error, :not_found}
    end
  end

  @doc """
  Signs every terminal of `person_id` out, for `scope`, and records it once: a people manager's
  way to sign a person's terminals out without disabling them. As a password change does
  (`Ehos.SignIn.sign_out_terminals/1`), it cuts off their codes not yet exchanged too, so one
  issued a moment before cannot start a sign-in after, and ends their sign-ins to the MCP
  Inspector, recorded as `mcp_inspector_families` (D-214). Recorded even when there was nothing to
  sign out, since cutting off a code is a decision about the person. Answers how many sign-ins it
  ended, of both clients.

  It is a people manager's decision whoever is named, the manager themselves included, and is
  recorded with `ehos.people.manage`: anyone else is refused, and recorded, before `person_id` is
  read, an id that is no UUID included. A person signs their own terminals out one by one with
  `revoke/3`. `:not_found`, recorded, for a people manager naming no one.
  """
  @spec revoke_all(Scope.t() | nil, String.t()) ::
          {:ok, non_neg_integer()} | {:error, :forbidden | :not_found}
  def revoke_all(scope, person_id) do
    decide(scope, person_id, :manager, fn -> revoke_every(person_id) end)
  end

  # Under the lock a code exchange holds shared, so the families listed are the families revoked.
  defp revoke_every(given) do
    with {:ok, person_id} <- Ecto.UUID.cast(given),
         true <- Repo.exists?(from p in Person, where: p.id == ^person_id) do
      :ok = SignIn.lock_terminals(person_id, :exclusive)
      families = Enum.map(live(person_id), & &1.id)
      inspector = person_id |> live_families(Client.inspector_id()) |> Repo.all()
      :ok = SignIn.sign_out_terminals(person_id)
      {:ok, %{"families" => families, "mcp_inspector_families" => inspector}, person_id}
    else
      _none -> {:error, :not_found}
    end
  end

  # D-47: who may is read under the lock every change to role bindings takes, so a manager whose
  # binding is removed meanwhile is refused; someone who may not is refused before it, so they
  # cannot hold every change to the bindings up (`Ehos.Accounts.may_manage_people/3`). `:person`
  # lets the person themselves through. A subject as given that names nobody is kept aside by
  # `Audit`; the row of a decision names the person as the act found them.
  defp decide(scope, person_id, who, act) do
    own? = who == :person and own?(scope, person_id)

    entry =
      [
        subject_id: person_id,
        details: %{"client_id" => Client.terminal_id(), "how" => "terminals"}
      ] ++
        if own?, do: [], else: [capability: @manage]

    if own? or manager?(scope) do
      Audit.decide(scope, "sign_in.revoke", entry, fn -> under_lock(scope, own?, act) end)
    else
      _ = Audit.refused(scope, "sign_in.revoke", :forbidden, entry)
      {:error, :forbidden}
    end
  end

  defp under_lock(scope, own?, act) do
    :ok = Authority.lock_bindings(:shared)
    if own? or manager?(scope), do: counted(act.()), else: {:error, :forbidden}
  end

  defp counted({:ok, details, subject_id}) do
    count = length(details["families"]) + length(Map.get(details, "mcp_inspector_families", []))
    {:ok, count, subject_id: subject_id, details: Map.put(details, "count", count)}
  end

  defp counted({:error, reason}), do: {:error, reason}

  defp own?(%Scope{person: %Person{disabled_at: nil, id: id}}, id), do: true
  defp own?(_scope, _person_id), do: false

  # The person themselves, or a people manager; never someone disabled.
  defp may?(scope, person_id), do: own?(scope, person_id) or manager?(scope)

  defp manager?(%Scope{person: %Person{disabled_at: nil} = person}),
    do: Authority.allowed?(person, @manage, :platform)

  defp manager?(_scope), do: false

  # Live as the list shows it: a sign-in past the limit its client has now has ended, though its
  # token lives on, as its refresh refuses it.
  defp live?(person_id, family) do
    now = Clock.unix_now()

    Repo.all(from t in terminals(person_id), where: t.family_id == ^family)
    |> Enum.any?(&(ends_at(&1) > now))
  end

  defp terminals(person_id), do: tokens(person_id, Client.terminal_id())

  defp tokens(person_id, client_id) do
    now = Clock.unix_now()

    from t in RefreshToken,
      where:
        fragment("?->>'client_id'", t.data) == ^client_id and
          fragment("?->>'subject'", t.data) == ^person_id and not t.consumed and
          t.expires_at > ^now
  end

  defp live_families(person_id, client_id),
    do: from(t in tokens(person_id, client_id), distinct: true, select: t.family_id)

  defp live(person_id) do
    now = Clock.unix_now()

    Repo.all(
      from t in terminals(person_id),
        order_by: [desc: fragment("(?->>'auth_time')::bigint", t.data), desc: t.issued_at]
    )
    |> Enum.filter(&(ends_at(&1) > now))
    |> Enum.map(fn token ->
      %{
        id: token.family_id,
        signed_in_at: DateTime.from_unix!(token.data["auth_time"]),
        last_used_at: token.issued_at,
        ends_at: DateTime.from_unix!(ends_at(token))
      }
    end)
    |> Enum.uniq_by(& &1.id)
  end

  # The latest the sign-in lasts, by its token and by its client's limit now, as its refresh is,
  # which refuses one that names no time of its sign-in at EHOS as expired.
  defp ends_at(%RefreshToken{data: %{"auth_time" => auth_time}, expires_at: expires_at})
       when is_integer(auth_time),
       do: min(expires_at, auth_time + Client.limits(:terminal).absolute)

  defp ends_at(%RefreshToken{}), do: 0
end
