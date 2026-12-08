defmodule Ehos.SignIn.AssistantSignIns do
  @moduledoc """
  Lists a person's sign-ins from AI assistants and ends one, as their settings, EHOS's API and
  `ehosctl assistants` do (D-214): the client, the scopes the person consented to, the environment
  the sign-in reaches (D-215), when it was made, when it was last used and when it ends at the
  latest. Only the person themselves sees and ends theirs.

  A sign-in is one family of refresh tokens of an assistant's client: `mcp-inspector`, or a listed
  client, whose `client_id` is the HTTPS address of its document. Ending one revokes the family: its
  refresh token is refused, and so is the next exchange of its assistant tokens
  (`Ehos.SignIn.AssistantExchange`), since the family no longer lives. Each ending is recorded as
  `sign_in.revoke`, with the client and `how: "assistant_sign_ins"`.
  """

  import Ecto.Query

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Audit
  alias Ehos.Clock
  alias Ehos.Credentials
  alias Ehos.Environments
  alias Ehos.Repo
  alias Ehos.SignIn.{Client, RefreshStore}
  alias Ehos.SignInSessions
  alias Ehos.SignInSessions.RefreshToken

  @typedoc """
  An assistant's sign-in: its family, its client, its scopes, the name of the environment it
  reaches, or nil once that environment is removed, when it was made, last used, and when it ends.
  """
  @type t :: %{
          id: String.t(),
          client_id: String.t(),
          scopes: [String.t()],
          environment: String.t() | nil,
          signed_in_at: DateTime.t(),
          last_used_at: DateTime.t(),
          ends_at: DateTime.t()
        }

  @doc """
  The live assistant sign-ins of `person_id`, newest first, when `scope` is that person, not
  disabled. Anyone else sees none.
  """
  @spec list(Scope.t() | nil, Ecto.UUID.t()) :: [t()]
  def list(scope, person_id) do
    if own?(scope, person_id), do: live(person_id), else: []
  end

  @doc """
  Ends the assistant sign-in `id` of `person_id`, for `scope`, and records it. `:forbidden` for
  anyone but that person, `:not_found` for a sign-in that is not theirs or has ended. As for a
  terminal (`Ehos.SignIn.Terminals.revoke/3`), a sign-in not in the person's own list decides
  nothing about anyone, so it is answered and not recorded.
  """
  @spec revoke(Scope.t() | nil, Ecto.UUID.t(), String.t()) ::
          :ok | {:error, :forbidden | :not_found}
  def revoke(scope, person_id, id) when is_binary(id) do
    if own?(scope, person_id),
      do: record(scope, person_id, id, client_of(person_id, id)),
      else: {:error, :forbidden}
  end

  @doc """
  Whether the assistant sign-in `family` of `person_id` lives, as the list shows it: a token of
  the family not yet rotated away, within its own lifetime and within the absolute limit the
  installation sets now for its client. The exchange and the view of the `mcp` role ask it
  (`Ehos.SignIn.AssistantExchange`), so a sign-in the list no longer shows serves no exchange.
  """
  @spec live?(Ecto.UUID.t(), String.t()) :: boolean()
  def live?(person_id, family) when is_binary(family),
    do: is_binary(client_of(person_id, family))

  defp record(_scope, _person_id, _id, nil), do: {:error, :not_found}

  # A family's client never changes, so the one read before the decision is the one it records.
  defp record(scope, person_id, id, client_id) do
    entry = [
      subject_id: person_id,
      details: %{"client_id" => client_id, "how" => "assistant_sign_ins"}
    ]

    case Audit.decide(scope, "sign_in.revoke", entry, fn -> revoke_one(person_id, id) end) do
      {:ok, 1} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  # Checked again inside the decision, under the family's lock a refresh and a revocation take: a
  # sign-in that ended meanwhile, by another request to end it among others, is not recorded as
  # ended here.
  defp revoke_one(person_id, id) do
    :ok = SignInSessions.lock_family(id)

    if client_of(person_id, id) do
      :ok = RefreshStore.revoke_family(id)
      {:ok, 1, details: %{"families" => [id], "count" => 1}}
    else
      {:error, :not_found}
    end
  end

  defp own?(%Scope{person: %Person{disabled_at: nil, id: id}}, id), do: true
  defp own?(_scope, _person_id), do: false

  # Live as the list shows it: a family whose rows outlive the limits the installation sets now
  # has ended, so it is not found.
  defp client_of(person_id, family) do
    now = Clock.unix_now()

    Repo.all(from t in assistants(person_id), where: t.family_id == ^family)
    |> Enum.find_value(&(ends_at(&1) > now and &1.data["client_id"]))
  end

  # D-214: `mcp-inspector`, and a listed client, named by its document's HTTPS address.
  defp assistants(person_id) do
    now = Clock.unix_now()

    from t in RefreshToken,
      where:
        (fragment("?->>'client_id'", t.data) == ^Client.inspector_id() or
           fragment("starts_with(?->>'client_id', 'https://')", t.data)) and
          fragment("?->>'subject'", t.data) == ^person_id and not t.consumed and
          t.expires_at > ^now
  end

  defp live(person_id) do
    tokens =
      Repo.all(
        from t in assistants(person_id),
          order_by: [desc: fragment("(?->>'auth_time')::bigint", t.data), desc: t.issued_at]
      )

    environments = Environments.list_environments()
    now = Clock.unix_now()

    # A sign-in past the limits the installation sets now has ended, though its row lives on.
    tokens
    |> Enum.filter(&(ends_at(&1) > now))
    |> Enum.map(&sign_in(&1, environments))
    |> Enum.uniq_by(& &1.id)
  end

  defp sign_in(%RefreshToken{data: data} = token, environments) do
    %{
      id: token.family_id,
      client_id: data["client_id"],
      scopes: List.wrap(data["scope"]),
      environment: environment(data["claims"] || %{}, environments),
      signed_in_at: DateTime.from_unix!(data["auth_time"]),
      last_used_at: token.issued_at,
      ends_at: DateTime.from_unix!(ends_at(token))
    }
  end

  # The latest the sign-in lasts, by its token and by its client's limits now, as its refresh is,
  # which refuses one that names no time of its sign-in at EHOS as expired.
  defp ends_at(%RefreshToken{data: %{"auth_time" => auth_time} = data, expires_at: expires_at})
       when is_integer(auth_time),
       do: min(expires_at, auth_time + limits(data["client_id"]).absolute)

  defp ends_at(%RefreshToken{}), do: 0

  defp limits(client_id) do
    if client_id == Client.inspector_id(),
      do: Client.limits(Client.inspector()),
      else: Client.limits(:assistant)
  end

  # D-215: the environment by its id, kept beside the consented address; a sign-in made before
  # D-215 names none, and reaches the environment its address names, as its refresh does.
  defp environment(%{"environment" => id}, environments) when is_binary(id),
    do: Enum.find_value(environments, &(&1.id == id and &1.name))

  defp environment(claims, environments) do
    with [address | _] <- List.wrap(claims["granted"]),
         {:ok, target} <- Credentials.assistant_target(address) do
      Enum.find_value(environments, &(at?(&1, target) and &1.name))
    else
      _none -> nil
    end
  end

  # The environment whose own address is `target`, by the one rule of the addresses.
  defp at?(environment, target),
    do: Credentials.assistant_target(Credentials.assistant_address(environment)) == {:ok, target}
end
