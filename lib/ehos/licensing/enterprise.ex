defmodule Ehos.Licensing.Enterprise do
  @moduledoc """
  The installation asks the license server for Enterprise (D-251): it signs the request with its
  own key, sends it, and keeps what it asked with, how the call ended, and the state of the
  request that the answer gives. While a request is open, the server refuses another and says the
  open one's state, which is kept too. Whatever the call ends in, the licenses the installation
  holds stay in force.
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
        {result, _received} = Clock.timed(received, fn -> call(server, ask, received, opts) end)
        recorded(result, ask, sent_by, received)

      {result, _received} ->
        recorded(result, ask, sent_by, now)
    end
  end

  defp call(server, ask, now, opts) do
    request =
      Messages.enterprise_request(Store.identity(), server, now, EnterpriseRequest.claims(ask))

    Client.current().enterprise_request(server, request, opts)
  end

  # What was asked, how it ended and the state the answer gives commit together.
  defp recorded({:ok, state}, ask, sent_by, sent_at) do
    :ok = kept(ask, sent_by, sent_at, "ok", {:ok, state})
    {:ok, state}
  end

  defp recorded({:error, {:request_open, state}}, ask, sent_by, sent_at) do
    :ok = kept(ask, sent_by, sent_at, "request_open", {:ok, state})
    {:error, :request_open}
  end

  defp recorded({:error, reason}, ask, sent_by, sent_at) do
    :ok = kept(ask, sent_by, sent_at, Report.result(reason), :none)
    {:error, reason}
  end

  # Under the lock an answer to a report keeps its state with, so that answer reads `sent_at`
  # either before this request or after it.
  defp kept(ask, sent_by, sent_at, result, state) do
    {:ok, :ok} =
      Repo.transact(fn ->
        :ok = Store.lock()
        :ok = Store.enterprise_request_sent(ask, sent_by, sent_at, result)
        {:ok, state_kept(state)}
      end)

    :ok
  end

  # A refusal whose open state is out of bounds leaves the state kept as it is.
  defp state_kept({:ok, nil}), do: :ok
  defp state_kept({:ok, state}), do: Store.enterprise_state_changed(state)
  defp state_kept(:none), do: :ok
end
