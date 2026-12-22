defmodule Ehos.Licensing.Registration do
  @moduledoc """
  The installation's side of the OAuth 2.0 device authorization grant (RFC 8628), by which it
  registers with the license server and receives a CE license (D-212). `start/3` asks for a code
  and keeps it, so every node shows it; `poll/2` asks for the license once the interval has
  passed, as one node at a time, until the license comes, the administrator refuses, or the code
  ends. Every request carries a new assertion the installation signs (`Ehos.Licensing.Messages`).
  """

  alias Ehos.Clock
  alias Ehos.Licensing.{Answer, Client, Messages, Node, PendingRegistration, Store}
  alias Ehos.Repo

  @assertion_type "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"
  @device_grant "urn:ietf:params:oauth:grant-type:device_code"
  # RFC 8628: a `slow_down` adds 5 seconds to the interval, for this poll and every poll after it.
  # A call to the license server ends within 10 seconds (`Ehos.EgressProxy.request/3`); the rest
  # covers the wait for the lock, the signing, and the clocks of two nodes apart.
  @claimed_s 20
  @slow_down 5

  @typedoc """
  What a poll did: `:idle`, no registration waits; `{:wait, seconds}`, ask again after them;
  `{:done, state}`, the registration ended as `state` says.
  """
  @type poll ::
          :idle | {:wait, pos_integer()} | {:done, :registered | :denied | :expired | :failed}

  @doc """
  Asks `server` for a code at `now`, as the principal `started_by`, and keeps it in place of the
  registration before. `opts` go to `Ehos.Licensing.Client`.
  """
  @spec start(String.t(), Ecto.UUID.t() | nil, integer(), keyword()) ::
          {:ok, PendingRegistration.t()} | {:error, Client.error()}
  def start(server, started_by, now, opts \\ []) do
    identity = Store.identity()

    form = %{
      "client_id" => identity.kid,
      "scope" => "license",
      "client_assertion_type" => @assertion_type,
      "client_assertion" => Messages.assertion(identity, server, now)
    }

    with {:ok, code} <- Client.current().device_authorization(server, form, opts) do
      {:ok,
       Store.start_registration(%{
         device_code: code.device_code,
         user_code: code.user_code,
         verification_uri: code.verification_uri,
         verification_uri_complete: code.verification_uri_complete,
         interval: code.interval,
         next_poll_at: now + code.interval,
         expires_at: now + code.expires_in,
         started_by_id: started_by,
         started_at: now
       })}
    end
  end

  @doc """
  Polls `server` for the license at `now`, when a registration waits and its interval has passed.
  The poll is claimed under the calls' lock and committed before the call, so two nodes never
  poll at once. `opts` go to `Ehos.Licensing.Client`.
  """
  @spec poll(String.t(), integer(), keyword()) :: poll()
  def poll(server, now, opts \\ []) do
    {:ok, {claimed, locked}} = Repo.transact(fn -> {:ok, claimed(now)} end)
    polled(claimed, server, locked, opts)
  end

  # The claim counts from when the lock was taken, so a wait for it does not eat into the claim.
  defp claimed(now) do
    {:ok, locked} = Clock.timed(now, &Store.lock_calls/0)
    {due(Store.registration(), locked), locked}
  end

  defp due(%PendingRegistration{state: :pending} = registration, now) do
    cond do
      now >= registration.expires_at ->
        :ok = Store.registration_changed(registration.device_code, state: :expired)
        {:done, :expired}

      now < registration.next_poll_at ->
        {:wait, registration.next_poll_at - now}

      true ->
        # Claimed past the call's own bound, so another node finds the next poll ahead while this
        # call can still answer, and after it even if this one never does. The answer sets the
        # next poll back to the interval.
        :ok =
          Store.registration_changed(registration.device_code,
            next_poll_at: now + max(registration.interval, @claimed_s)
          )

        {:poll, registration}
    end
  end

  defp due(_none_or_ended, _now), do: :idle

  defp polled({:poll, registration}, server, now, opts) do
    identity = Store.identity()

    form = %{
      "grant_type" => @device_grant,
      "device_code" => registration.device_code,
      "client_id" => identity.kid,
      "client_assertion_type" => @assertion_type,
      "client_assertion" => Messages.assertion(identity, server, now)
    }

    {result, received} = Clock.timed(now, fn -> Client.current().token(server, form, opts) end)
    answered(result, registration, received)
  end

  defp polled(result, _server, _now, _opts), do: result

  defp answered({:ok, token}, registration, now) do
    {:ok, state} =
      Repo.transact(fn ->
        :ok = Store.lock()

        # D-254: a registration's answer is no report's, so it brings no EE license of an online key.
        summary = Answer.licenses([token], registration.started_by_id, now, false)
        state = if summary.refused == 0, do: :registered, else: :failed
        :ok = Store.registration_changed(registration.device_code, state: state)
        {:ok, state}
      end)

    # Once committed, so that the license it brings is in force on this node at once.
    :ok = Node.changed()
    {:done, state}
  end

  defp answered({:error, {:refused, "slow_down"}}, registration, now) do
    interval = registration.interval + @slow_down

    :ok =
      Store.registration_changed(registration.device_code,
        interval: interval,
        next_poll_at: now + interval
      )

    {:wait, interval}
  end

  defp answered({:error, {:refused, "authorization_pending"}}, registration, now),
    do: again(registration, now)

  defp answered({:error, {:refused, code}}, registration, _now)
       when code in ["access_denied", "expired_token"] do
    state = if code == "access_denied", do: :denied, else: :expired
    :ok = Store.registration_changed(registration.device_code, state: state)
    {:done, state}
  end

  defp answered({:error, {:refused, _code}}, registration, _now) do
    :ok = Store.registration_changed(registration.device_code, state: :failed)
    {:done, :failed}
  end

  # The server did not answer: polled again after the interval, until the code ends.
  defp answered({:error, _reason}, registration, now), do: again(registration, now)

  defp again(registration, now) do
    :ok =
      Store.registration_changed(registration.device_code,
        next_poll_at: now + registration.interval
      )

    {:wait, registration.interval}
  end
end
