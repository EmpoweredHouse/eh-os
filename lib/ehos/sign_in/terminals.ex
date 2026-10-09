defmodule Ehos.SignIn.Terminals do
  @moduledoc """
  A person's sign-ins from the terminal (D-89), as the console lists them: when each was made, when
  it was last used and when it ends at the latest. The person revokes any of theirs, a lost
  laptop's for one, and a people manager revokes a person's, as they can disable the person. Each
  revocation is recorded as `sign_in.revoke`, like `ehosctl logout`'s.

  A sign-in is one family of refresh tokens of the client `ehosctl`; its one live token says when
  it was last renewed.
  """

  import Ecto.Query

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Repo
  alias Ehos.SignIn.{Client, RefreshStore, RefreshToken}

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
  or has ended.
  """
  @spec revoke(Scope.t() | nil, Ecto.UUID.t(), String.t()) ::
          :ok | {:error, :forbidden | :not_found}
  def revoke(scope, person_id, id) when is_binary(id) do
    ids = Enum.map(live(person_id), & &1.id)

    cond do
      # A person naming a sign-in not in their own list decides nothing about anyone: answered,
      # not recorded, so a page cannot fill the record by sending it again and again.
      own?(scope, person_id) and id not in ids -> {:error, :not_found}
      id in ids -> decide(scope, person_id, fn -> {:ok, [id]} end)
      true -> decide(scope, person_id, fn -> {:error, :not_found} end)
    end
  end

  @doc """
  Revokes every terminal sign-in of `person_id`, for `scope`, and records it once: a people
  manager's way to sign a person's terminals out without disabling them.
  """
  @spec revoke_all(Scope.t() | nil, Ecto.UUID.t()) :: :ok | {:error, :forbidden}
  def revoke_all(scope, person_id) do
    case live(person_id) do
      # Nothing to sign out, for someone who may: nothing decided, nothing recorded.
      [] ->
        if may?(scope, person_id), do: :ok, else: decide(scope, person_id, fn -> {:ok, []} end)

      terminals ->
        decide(scope, person_id, fn -> {:ok, Enum.map(terminals, & &1.id)} end)
    end
  end

  defp decide(scope, person_id, families) do
    entry = [
      subject_id: person_id,
      details: %{"client_id" => Client.terminal_id(), "how" => "console"}
    ]

    result =
      Audit.decide(scope, "sign_in.revoke", entry, fn ->
        with true <- may?(scope, person_id) || {:error, :forbidden},
             {:ok, ids} <- families.() do
          Enum.each(ids, &(:ok = RefreshStore.revoke_family(&1)))
          {:ok, :ok, details: %{"count" => length(ids)}}
        end
      end)

    case result do
      {:ok, :ok} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp own?(%Scope{person: %Person{disabled_at: nil, id: id}}, id), do: true
  defp own?(_scope, _person_id), do: false

  # The person themselves, or a people manager; never someone disabled.
  defp may?(%Scope{person: %Person{disabled_at: nil, id: id}}, id), do: true

  defp may?(%Scope{person: %Person{disabled_at: nil} = person}, _person_id),
    do: Authority.allowed?(person, @manage, :platform)

  defp may?(_scope, _person_id), do: false

  defp live(person_id) do
    now = System.os_time(:second)
    absolute = Client.limits(:terminal).absolute

    Repo.all(
      from t in RefreshToken,
        where:
          fragment("?->>'client_id'", t.data) == ^Client.terminal_id() and
            fragment("?->>'subject'", t.data) == ^person_id and not t.consumed and
            t.expires_at > ^now,
        order_by: [desc: t.issued_at]
    )
    |> Enum.map(fn token ->
      auth_time = token.data["auth_time"]

      %{
        id: token.family_id,
        signed_in_at: DateTime.from_unix!(auth_time),
        last_used_at: token.issued_at,
        ends_at: DateTime.from_unix!(min(token.expires_at, auth_time + absolute))
      }
    end)
    |> Enum.uniq_by(& &1.id)
  end
end
