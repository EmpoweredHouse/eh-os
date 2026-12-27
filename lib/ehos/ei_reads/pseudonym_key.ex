defmodule Ehos.EiReads.PseudonymKey do
  @moduledoc """
  The installation's pseudonym key as the governance plane knows it (D-EI): by its fingerprint, the
  newest row of `Ehos.EiReads.PseudonymFingerprint`. The first read pins the role's key. After it,
  a read with another key is refused, and only an administrator's act takes another (`renew/2`): a
  row more, and a new pseudonym generation for every recipient, in one transaction.

  A fingerprint stays pinned from the first read on, so a pod that still runs with the replaced
  key is refused, and cannot pin it again. `checked/2` reads the pinned fingerprint and the
  recipient's generation in one statement, which sees both sides of a renewal or neither, so no
  read makes a pseudonym of one generation under the key of another.
  """

  import Ecto.Query

  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Audit.Event
  alias Ehos.Authority
  alias Ehos.EiReads.PseudonymFingerprint
  alias Ehos.EiRecipients
  alias Ehos.EiRecipients.Recipient
  alias Ehos.Repo

  @manage "ehos.ei_recipient.manage"

  @typedoc """
  The key: the fingerprint `pinned`, nil before the first read, since when, and `offered`, the one
  of another key while the newest read was refused for it, with when it was.
  """
  @type t :: %{
          pinned: String.t() | nil,
          pinned_at: DateTime.t() | nil,
          offered: String.t() | nil,
          offered_at: DateTime.t() | nil
        }

  @doc "The fingerprint pinned of the role's pseudonym key, or nil before the role's first read."
  @spec pinned_fingerprint() :: String.t() | nil
  def pinned_fingerprint, do: Repo.one(from f in newest(), select: f.fingerprint)

  @doc """
  The recipient `recipient` in its generation of now, when `fingerprint` is the one pinned, with what
  the read's row says of it; the first read pins it. Runs in the decision's transaction.
  """
  @spec checked(EiRecipients.live(), String.t()) ::
          {:ok, EiRecipients.live(), map()} | {:error, :pseudonym_key_changed, keyword()}
  def checked(recipient, fingerprint) do
    {generation, pinned} =
      Repo.one!(
        from r in Recipient,
          where: r.id == ^recipient.id,
          select: {r.pseudonym_generation, subquery(from f in newest(), select: f.fingerprint)}
      )

    with {:ok, details} <- compared(pinned || first_pin(fingerprint), fingerprint),
         do: {:ok, %{recipient | pseudonym_generation: generation}, details}
  end

  # Under a lock, so that two first reads pin one.
  defp first_pin(fingerprint) do
    :ok = lock()

    case pinned_fingerprint() do
      nil -> {:first, Repo.insert!(%PseudonymFingerprint{fingerprint: fingerprint}).fingerprint}
      pinned -> pinned
    end
  end

  defp compared({:first, fingerprint}, fingerprint), do: {:ok, %{"pinned" => fingerprint}}
  defp compared(fingerprint, fingerprint), do: {:ok, %{}}

  defp compared(_pinned, offered),
    do: {:error, :pseudonym_key_changed, details: %{"offered" => offered}}

  @doc """
  The key, for `scope`, who needs `ehos.ei_recipient.manage` at the platform. Only a refusal is
  recorded.
  """
  @spec shown(Scope.t() | nil) :: {:ok, t()} | {:error, :forbidden}
  def shown(scope) do
    if EiRecipients.manages?(scope) do
      {:ok, current()}
    else
      _ = Audit.refused(scope, "ei_pseudonym_key.read", :missing_capability, capability: @manage)
      {:error, :forbidden}
    end
  end

  @doc """
  Takes, as a decision of `scope`, the key of `fingerprint` in place of the one pinned, and gives
  every recipient a new pseudonym generation. It needs no Enterprise license, since it lets out
  nothing more. `fingerprint` is the one the role offers now, so that a person accepts the key
  they were shown and not one that a mistyped fingerprint names.
  """
  @spec renew(Scope.t() | nil, term()) ::
          {:ok, t()} | {:error, :forbidden | :key_not_offered}
  def renew(scope, fingerprint) do
    Audit.decide(
      scope,
      "ei_pseudonym_key.renew",
      [capability: @manage, scope: :platform, details: %{"fingerprint" => given(fingerprint)}],
      fn ->
        # D-47: first, before the capability is checked and any row is locked.
        :ok = Authority.lock_bindings(:shared)

        with :ok <- allowed(scope),
             :ok <- lock(),
             %{offered: offered, pinned: replaced} when is_binary(offered) <- current(),
             true <- offered == fingerprint do
          _row = Repo.insert!(%PseudonymFingerprint{fingerprint: offered})
          recipients = EiRecipients.raise_generations()

          {:ok, current(),
           details: %{
             "fingerprint" => offered,
             "replaced" => replaced,
             "recipients" => recipients
           }}
        else
          {:error, :missing_capability} -> {:error, :missing_capability}
          _not_offered -> {:error, :key_not_offered}
        end
      end,
      bounded: true
    )
    |> told_forbidden()
  end

  # A lost capability is counted apart from the decision's other refusals (D-47).
  defp allowed(scope),
    do: if(EiRecipients.manages?(scope), do: :ok, else: {:error, :missing_capability})

  defp told_forbidden({:error, :missing_capability}), do: {:error, :forbidden}
  defp told_forbidden(result), do: result

  defp current do
    pinned = Repo.one(newest())
    offered = offered(pinned)

    %{
      pinned: pinned && pinned.fingerprint,
      pinned_at: pinned && pinned.inserted_at,
      offered: offered && offered.fingerprint,
      offered_at: offered && offered.at
    }
  end

  # The key the newest read offered, when that read was refused for it: a read allowed since means
  # that the role runs with the pinned one again. By recipient, as the audit record's index is by
  # its actor.
  defp offered(nil), do: nil

  defp offered(%PseudonymFingerprint{fingerprint: pinned}) do
    newest_read =
      from e in Event,
        where: e.actor_id == parent_as(:recipient).id and e.action == "ei.read",
        where: e.outcome == :allowed or e.reason == "pseudonym_key_changed",
        order_by: [desc: e.occurred_at, desc: e.id],
        limit: 1,
        select: %{fingerprint: e.details["offered"], at: e.occurred_at}

    read =
      Repo.one(
        from r in Recipient,
          as: :recipient,
          inner_lateral_join: e in subquery(newest_read),
          on: true,
          where: is_nil(r.removed_at),
          order_by: [desc: e.at],
          limit: 1,
          select: e
      )

    if read && read.fingerprint not in [nil, pinned], do: read
  end

  defp newest,
    do: from(f in PseudonymFingerprint, order_by: [desc: f.inserted_at, desc: f.id], limit: 1)

  defp lock do
    _ =
      Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
        "ei_pseudonym_fingerprints"
      ])

    :ok
  end

  defp given(value) when is_binary(value), do: Audit.given(value)
  defp given(_value), do: nil
end
