defmodule Ehos.EiRecipients do
  @moduledoc """
  The recipients of the `ei` role and their keys (D-EI): who may read, from outside the
  installation, what production applications export, and with which key.

  - `list/1`, `add/2`, `remove/2`, `add_key/3` and `remove_key/3` are what EHOS's API does, each
    needing `ehos.ei_recipient.manage` at the platform, which only the installation administrator
    holds. Each change is a decision in the audit record, allowed or refused; reading is recorded
    only when refused.
  - Adding a recipient or a key generates an Ed25519 key pair and answers its key file once
    (`Ehos.EiRecipients.KeyFile`): the private half is kept nowhere, written in no log line and in
    no audit row. A key lives at most 365 days, and a recipient holds at most two live keys, so
    that it can switch from one to the next.
  - Adding a recipient, and a key that ends later than every key the recipient ever had, widen what
    leaves the installation, so each asks the Enterprise license for
    `empowered_intelligence_export` (D-247). A key that ends no later replaces one, for example
    after a leak, and asks nothing of it; nor does a removal, the list or a read. After the
    license lapses, a recipient so reads until its last key ends.
  - `client/1` and `live/2` are what the token endpoint and the governance plane ask at each
    request: a recipient not removed, and its keys not removed and before their end.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Clock,
      Ehos.Console,
      Ehos.Licensing,
      Ehos.Repo,
      Ehos.Text
    ],
    exports: [Key, KeyFile, Recipient, Settings]

  import Ecto.Query, only: [from: 2]

  alias Ecto.Changeset
  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Authority.Principal
  alias Ehos.Clock
  alias Ehos.EiRecipients.{Key, KeyFile, Recipient, Settings}
  alias Ehos.Licensing
  alias Ehos.Licensing.Features
  alias Ehos.Repo

  @manage "ehos.ei_recipient.manage"
  @max_days 365
  @max_live_keys 2
  @token_path "/oauth/token"

  @typedoc """
  A recipient as EHOS's API shows it. `last_end` is the latest end of every key it ever had, removed
  ones included: a new key that ends no later needs no license.
  """
  @type reading :: %{
          id: Ecto.UUID.t(),
          name: String.t(),
          client_id: String.t(),
          address: String.t() | nil,
          pseudonym_generation: pos_integer(),
          last_end: DateTime.t() | nil,
          keys: [%{kid: String.t(), not_after: DateTime.t(), added_at: DateTime.t()}]
        }

  @typedoc """
  Why a change was refused; each is recorded:
    * `:forbidden` — the caller does not hold `ehos.ei_recipient.manage` at the platform;
    * `{:enterprise_required, refused}` — the change widens what leaves the installation, and the
      license in force does not turn `empowered_intelligence_export` on;
    * `:not_enabled` — the installation runs no `ei` role, so a key file would name no address;
    * `:invalid` — `params` names something the change does not take, such as a misspelt field;
    * `:invalid_name` — a name that is empty or not a label (D-75);
    * `:taken` — a live recipient has that name already;
    * `:invalid_expiry` — `expiresInDays` that is not a whole number from 1 to 365;
    * `:two_keys` — the recipient holds two live keys already;
    * `:not_found` — no live recipient, or no key of it, of that id.
  """
  @type refusal ::
          :forbidden
          | {:enterprise_required, Licensing.enterprise_required()}
          | :not_enabled
          | :invalid
          | :invalid_name
          | :taken
          | :invalid_expiry
          | :two_keys
          | :not_found

  @typedoc "A live recipient as the token endpoint and the governance plane ask for it."
  @type live :: %{id: Ecto.UUID.t(), name: String.t(), pseudonym_generation: pos_integer()}

  @doc "The live recipients, for `scope`, by name, each with its keys not removed."
  @spec list(Scope.t() | nil) :: {:ok, [reading()]} | {:error, :forbidden}
  def list(scope) do
    if allowed?(scope) do
      recipients =
        Repo.all(
          from r in Recipient,
            where: is_nil(r.removed_at),
            order_by: r.name,
            preload: [keys: ^from(k in Key, where: is_nil(k.removed_at), order_by: k.inserted_at)]
        )

      ends = last_ends(Enum.map(recipients, & &1.id))
      {:ok, Enum.map(recipients, &reading(&1, ends[&1.id]))}
    else
      _ = Audit.refused(scope, "ei_recipient.read", :missing_capability, capability: @manage)
      {:error, :forbidden}
    end
  end

  @doc "Whether `scope` holds `ehos.ei_recipient.manage` at the platform."
  @spec manages?(Scope.t() | nil) :: boolean()
  def manages?(scope), do: allowed?(scope)

  @doc "Whether the installation runs the `ei` role, without which no recipient and no key is added."
  @spec enabled?() :: boolean()
  def enabled?, do: match?({:ok, _address}, enabled())

  @doc """
  Adds, as a decision of `scope`, a recipient named `"name"` from `params`, with its first key,
  which ends after `"expiresInDays"` days, 365 when none is given. Answers the key file, once. It
  needs an Enterprise license that names `empowered_intelligence_export`.
  """
  @spec add(Scope.t() | nil, map()) :: {:ok, KeyFile.t()} | {:error, refusal()}
  def add(scope, params) when is_map(params) do
    name = params["name"]

    Audit.decide(
      scope,
      "ei_recipient.add",
      [capability: @manage, scope: :platform, details: %{"name" => given(name)}],
      fn ->
        # D-47: first, before the capability is checked and any row is locked.
        :ok = Authority.lock_bindings(:shared)

        with :ok <- allowed(scope),
             :ok <- Licensing.require(Features.empowered_intelligence_export()),
             {:ok, address} <- enabled(),
             :ok <- only(params, ["name", "expiresInDays"]),
             {:ok, not_after} <- not_after(params["expiresInDays"]),
             {:ok, recipient} <- inserted(scope, name),
             {:ok, key, file} <- key_added(scope, recipient, not_after, address) do
          {:ok, file,
           subject_id: recipient.id,
           details: %{
             "name" => recipient.name,
             "kid" => key.kid,
             "not_after" => DateTime.to_iso8601(key.not_after)
           }}
        end
      end,
      bounded: true
    )
    |> told_forbidden()
  end

  @doc """
  Removes, as a decision of `scope`, the recipient `id`: every key of it is refused from now on,
  and every credential it took at the next read. The principal stays, marked removed (D-37).
  """
  @spec remove(Scope.t() | nil, term()) :: {:ok, reading()} | {:error, refusal()}
  def remove(scope, id) do
    Audit.decide(
      scope,
      "ei_recipient.remove",
      [capability: @manage, scope: :platform, details: %{"id" => given(id)}],
      fn ->
        :ok = Authority.lock_bindings(:shared)

        with :ok <- allowed(scope),
             {:ok, recipient} <- locked(id) do
          removed =
            recipient
            |> Changeset.change(removed_at: now(), removed_by_id: scope.person.id)
            |> Repo.update!()
            |> Repo.preload(keys: from(k in Key, where: is_nil(k.removed_at)))

          {:ok, reading(removed, last_ends([removed.id])[removed.id]),
           subject_id: removed.id, details: %{"name" => removed.name}}
        end
      end
    )
    |> told_forbidden()
  end

  @doc """
  Adds, as a decision of `scope`, a second key to the recipient `id`, which ends after
  `"expiresInDays"` days from `params`, 365 when none is given; refused while it holds two live
  keys. Answers the key file, once. A key that ends later than every key the recipient ever had,
  removed ones included, needs an Enterprise license that names `empowered_intelligence_export`.
  """
  @spec add_key(Scope.t() | nil, term(), map()) :: {:ok, KeyFile.t()} | {:error, refusal()}
  def add_key(scope, id, params) when is_map(params) do
    Audit.decide(
      scope,
      "ei_recipient_key.add",
      [capability: @manage, scope: :platform, details: %{"id" => given(id)}],
      fn ->
        :ok = Authority.lock_bindings(:shared)

        with :ok <- allowed(scope),
             {:ok, address} <- enabled(),
             :ok <- only(params, ["expiresInDays"]),
             {:ok, not_after} <- not_after(params["expiresInDays"]),
             {:ok, recipient} <- locked(id),
             # Before the room: nobody removes a key to make room for one the license refuses.
             :ok <- licensed_until(recipient, not_after),
             :ok <- room_for_a_key(recipient),
             {:ok, key, file} <- key_added(scope, recipient, not_after, address) do
          {:ok, file,
           subject_id: recipient.id,
           details: %{"kid" => key.kid, "not_after" => DateTime.to_iso8601(key.not_after)}}
        end
      end,
      bounded: true
    )
    |> told_forbidden()
  end

  @doc """
  Removes, as a decision of `scope`, the key `kid` of the recipient `id`: its assertions are
  refused from now on, and every credential it got at the next read.
  """
  @spec remove_key(Scope.t() | nil, term(), term()) ::
          {:ok, %{kid: String.t(), not_after: DateTime.t(), added_at: DateTime.t()}}
          | {:error, refusal()}
  def remove_key(scope, id, kid) do
    Audit.decide(
      scope,
      "ei_recipient_key.remove",
      [capability: @manage, scope: :platform, details: %{"id" => given(id), "kid" => given(kid)}],
      fn ->
        :ok = Authority.lock_bindings(:shared)

        with :ok <- allowed(scope),
             {:ok, recipient} <- locked(id),
             %Key{} = key <- live_key_row(recipient.id, kid) || {:error, :not_found} do
          removed =
            key
            |> Changeset.change(removed_at: now(), removed_by_id: scope.person.id)
            |> Repo.update!()

          {:ok, key_reading(removed), subject_id: recipient.id}
        end
      end
    )
    |> told_forbidden()
  end

  @doc """
  The live recipient whose `client_id` is `recipient:<id>`, with the public JWKs of its keys not
  removed and before their end, for the token endpoint; `:error` when it is removed, unknown, or has
  no such key.
  """
  @spec client(term()) :: {:ok, %{recipient: live(), jwks: [map()]}} | :error
  def client(id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %Recipient{removed_at: nil} = recipient <- Repo.get(Recipient, id),
         [_ | _] = keys <- live_keys(id) do
      {:ok, %{recipient: as_live(recipient), jwks: Enum.map(keys, & &1.public_jwk)}}
    else
      _none -> :error
    end
  end

  @doc """
  The recipient `id` when it and its key `kid` are live now: neither removed, and the key before
  its end. What every read through the `ei` role asks, so a removal stops the next read.
  """
  @spec live(term(), term()) :: {:ok, live()} | :error
  def live(id, kid) when is_binary(kid) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %Recipient{removed_at: nil} = recipient <- Repo.get(Recipient, id),
         %Key{} = key <- live_key_row(id, kid),
         true <- Key.live?(key, now()) do
      {:ok, as_live(recipient)}
    else
      _none -> :error
    end
  end

  def live(_id, _kid), do: :error

  @doc """
  Gives every live recipient its next pseudonym generation, and answers how many there are. Only
  the renewal of the pseudonym key calls it, in its transaction
  (`Ehos.EiReads.PseudonymKey.renew/2`).
  """
  @spec raise_generations() :: non_neg_integer()
  def raise_generations do
    {recipients, nil} =
      Repo.update_all(from(r in Recipient, where: is_nil(r.removed_at)),
        inc: [pseudonym_generation: 1]
      )

    recipients
  end

  @doc """
  Records a refused token request of a recipient (D-EI, D-145): counted against the recipient its
  `client_id` names when EHOS has it, and in one bucket for every other, so that made-up ids do not
  make a bucket each. `reason` is the OAuth error answered.

  A refusal is `via` `ei` when the id names a recipient EHOS has, whoever sent it. One that names
  none is `via` `api`, with no actor, as an unknown deployment identity's is: a row `via` `ei` stops
  the rollback of the recipients' migration, and a stranger's made-up id must not.
  """
  @spec token_refused(String.t(), atom()) :: :ok
  def token_refused(client_id, reason) when is_binary(client_id) and is_atom(reason) do
    {scope, against} =
      case client_id_recipient(client_id) do
        {:ok, recipient} -> {Scope.recipient(recipient), "recipient:#{recipient.id}"}
        :error -> {%Scope{via: :api}, "recipient:"}
      end

    _ =
      if Audit.recordable_refusal_against?([against], "credential.issue", :capability) do
        Audit.refused(scope, "credential.issue", reason,
          details: %{"client_id" => given(client_id), "audience" => Settings.current().address()}
        )
      end

    :ok
  end

  @doc "How each recipient is shown, by id: by its name. An id that names none is left out."
  @spec labels([Ecto.UUID.t()]) :: %{Ecto.UUID.t() => String.t()}
  def labels(ids) do
    Repo.all(from r in Recipient, where: r.id in ^ids, select: {r.id, r.name})
    |> Map.new(fn {id, name} -> {id, "Recipient #{name}"} end)
  end

  defp client_id_recipient("recipient:" <> id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %Recipient{} = recipient <- Repo.get(Recipient, id) do
      {:ok, as_live(recipient)}
    else
      _none -> :error
    end
  end

  defp client_id_recipient(_client_id), do: :error

  defp as_live(%Recipient{} = recipient),
    do: %{
      id: recipient.id,
      name: recipient.name,
      pseudonym_generation: recipient.pseudonym_generation
    }

  defp enabled do
    case Settings.current().address() do
      nil -> {:error, :not_enabled}
      address -> {:ok, address}
    end
  end

  # A key with no life named lives the longest, so a misspelt `expiresInDays` is refused here and
  # not passed over.
  defp only(params, taken) do
    if Map.drop(params, taken) == %{}, do: :ok, else: {:error, :invalid}
  end

  # The end of a key that lives `days`.
  defp not_after(nil), do: not_after(@max_days)

  defp not_after(days) when is_integer(days) and days in 1..@max_days,
    do: {:ok, DateTime.add(now(), days * 86_400, :second)}

  defp not_after(_days), do: {:error, :invalid_expiry}

  # D-EI: a key that ends later than every key the recipient ever had lets it read for longer, so
  # it asks the license. One that ends no later replaces a key, and a removed key still counts: a
  # leaked key is removed first and replaced after.
  defp licensed_until(recipient, not_after) do
    last = last_ends([recipient.id])[recipient.id]

    if last && DateTime.compare(not_after, last) != :gt,
      do: :ok,
      else: Licensing.require(Features.empowered_intelligence_export())
  end

  # The latest end of every key each recipient ever had, by its id.
  defp last_ends(ids) do
    Repo.all(
      from k in Key,
        where: k.recipient_id in ^ids,
        group_by: k.recipient_id,
        select: {k.recipient_id, max(k.not_after)}
    )
    |> Map.new()
  end

  defp inserted(scope, name) do
    principal = Repo.insert!(%Principal{kind: :recipient})

    %Recipient{id: principal.id, created_by_id: scope.person.id}
    |> Changeset.cast(%{"name" => name}, [:name])
    |> Changeset.validate_required([:name])
    |> Ehos.Text.validate_label(:name)
    |> Changeset.unique_constraint(:name, name: :ei_recipients_live_name_index)
    |> Repo.insert()
    |> case do
      {:ok, recipient} ->
        {:ok, recipient}

      {:error, %Changeset{errors: errors}} ->
        if Keyword.has_key?(errors, :name) and
             match?({_, [{:constraint, :unique} | _]}, errors[:name]),
           do: {:error, :taken},
           else: {:error, :invalid_name}
    end
  end

  # D-EI: the pair is made here and its private half leaves only in the key file.
  defp key_added(scope, recipient, not_after, address) do
    jwk = JOSE.JWK.generate_key({:okp, :Ed25519})
    public = JOSE.JWK.to_public(jwk)
    kid = JOSE.JWK.thumbprint(public)
    {_modules, public_map} = JOSE.JWK.to_map(public)
    {_modules, private_map} = JOSE.JWK.to_map(jwk)

    key =
      Repo.insert!(%Key{
        kid: kid,
        recipient_id: recipient.id,
        public_jwk: Map.put(public_map, "kid", kid),
        not_after: not_after,
        added_by_id: scope.person.id
      })

    file = %KeyFile{
      recipient_id: recipient.id,
      recipient_name: recipient.name,
      token_endpoint: Ehos.Console.url() <> @token_path,
      role_address: address,
      not_after: not_after,
      private_jwk: Map.put(private_map, "kid", kid)
    }

    {:ok, key, file}
  end

  defp room_for_a_key(recipient) do
    if length(live_keys(recipient.id)) < @max_live_keys,
      do: :ok,
      else: {:error, :two_keys}
  end

  defp live_keys(recipient_id) do
    now = now()

    Repo.all(
      from k in Key,
        where: k.recipient_id == ^recipient_id and is_nil(k.removed_at) and k.not_after > ^now,
        order_by: k.inserted_at
    )
  end

  defp live_key_row(recipient_id, kid) when is_binary(kid),
    do:
      Repo.one(
        from k in Key,
          where: k.recipient_id == ^recipient_id and k.kid == ^kid and is_nil(k.removed_at)
      )

  defp live_key_row(_recipient_id, _kid), do: nil

  defp locked(id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %Recipient{} = recipient <-
           Repo.one(
             from r in Recipient,
               where: r.id == ^id and is_nil(r.removed_at),
               lock: "FOR UPDATE"
           ) do
      {:ok, recipient}
    else
      _none -> {:error, :not_found}
    end
  end

  defp reading(%Recipient{} = recipient, last_end) do
    %{
      id: recipient.id,
      name: recipient.name,
      client_id: Recipient.client_id(recipient.id),
      address: Settings.current().address(),
      pseudonym_generation: recipient.pseudonym_generation,
      last_end: last_end,
      keys: Enum.map(recipient.keys, &key_reading/1)
    }
  end

  defp key_reading(%Key{} = key),
    do: %{kid: key.kid, not_after: key.not_after, added_at: key.inserted_at}

  defp now, do: Clock.current().utc_now() |> DateTime.truncate(:second)

  # A lost capability is `missing_capability` inside the decision, so a bounded one counts it apart
  # from the other refusals (D-47), and is answered as forbidden.
  defp allowed(scope), do: if(allowed?(scope), do: :ok, else: {:error, :missing_capability})

  defp told_forbidden({:error, :missing_capability}), do: {:error, :forbidden}
  defp told_forbidden(result), do: result

  defp allowed?(scope), do: Authority.allowed?(scope && scope.person, @manage, :platform)

  defp given(value) when is_binary(value), do: Audit.given(value)
  defp given(_value), do: nil
end
