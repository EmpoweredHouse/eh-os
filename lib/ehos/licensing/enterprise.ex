defmodule Ehos.Licensing.Enterprise do
  @moduledoc """
  The installation asks the license server for Enterprise (D-251): it signs the request with its
  own key, sends it, and keeps what it asked with, how the call ended, and the state of the
  request that the answer gives, unless a report's answer kept a state known from later. While a
  request is open, the server refuses another and says the open one's state, which is kept too.
  Whatever the call ends in, the licenses the installation holds stay in force.
  """

  alias Ehos.Clock
  alias Ehos.Licensing.{Client, EnterpriseRequest, Messages, Report, Store}
  alias Ehos.Repo

  @doc """
  Sends the request for `ask` to `server` at `now`, as the principal `sent_by`, and answers the
  state of the new request. A request the server saw before is sent again once, with a new `jti`.
  `opts` go to `Ehos.Licensing.Client`.
  """
  @spec ask(String.t(), EnterpriseRequest.ask(), Ecto.UUID.t() | nil, integer(), keyword()) ::
          {:ok, EnterpriseRequest.state()} | {:error, :request_open | Client.error()}
  def ask(server, ask, sent_by, now, opts \\ []) do
    case Clock.timed(now, fn -> call(server, ask, now, opts) end) do
      {{:error, {:refused, "replayed_request"}}, received} ->
        {result, answered} = Clock.timed(received, fn -> call(server, ask, received, opts) end)
        recorded(result, ask, sent_by, {received, answered})

      {result, answered} ->
        recorded(result, ask, sent_by, {now, answered})
    end
  end

  defp call(server, ask, now, opts) do
    request =
      Messages.enterprise_request(Store.identity(), server, now, EnterpriseRequest.claims(ask))

    Client.current().enterprise_request(server, request, opts)
  end

  # What was asked, how it ended and the state the answer gives commit together.
  defp recorded({:ok, state}, ask, sent_by, times) do
    :ok = kept(ask, sent_by, times, {"ok", state.id}, {:ok, state})
    {:ok, state}
  end

  defp recorded({:error, {:request_open, state}}, ask, sent_by, times) do
    :ok = kept(ask, sent_by, times, {"request_open", nil}, {:ok, state})
    {:error, :request_open}
  end

  defp recorded({:error, reason}, ask, sent_by, times) do
    :ok = kept(ask, sent_by, times, {Report.result(reason), nil}, :none)
    {:error, reason}
  end

  # Under the lock an answer to a report keeps its state with, so each reads the other's
  # `state_known_at` and leaves a state known from later than its own.
  defp kept(ask, sent_by, {sent_at, answered}, {result, request_id}, state) do
    {:ok, :ok} =
      Repo.transact(fn ->
        :ok = Store.lock()
        :ok = Store.enterprise_request_sent(ask, sent_by, sent_at, result, request_id)
        {:ok, state_kept(Store.enterprise_request(), state, answered)}
      end)

    :ok
  end

  defp state_kept(%{state_known_at: known}, _state, answered)
       when is_integer(known) and known > answered,
       do: :ok

  defp state_kept(_stored, {:ok, %{} = state}, answered),
    do: Store.enterprise_state_changed(state, answered)

  # A failed call, or a refusal whose open state is out of bounds, changes no state, but the
  # server may have read a report before it.
  defp state_kept(_stored, _no_state, answered), do: Store.enterprise_state_known(answered)
end
