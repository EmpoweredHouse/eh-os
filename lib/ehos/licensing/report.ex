defmodule Ehos.Licensing.Report do
  @moduledoc """
  The installation's report to the license server, and what its answer brings (D-212,
  `docs/licensing-protocol.md`).

  - It is sent every `report` days of the license in force, the first at a time chosen at random
    within that period, by one node: `run/3` takes the calls' own lock, claims the report by
    moving its next time ahead and commits, then calls, then records the body sent and how it
    ended. Another node that runs meanwhile finds it not due.
  - While an Enterprise request waits for a decision or for its license, a report is due every
    15 minutes for 2 days after the request, then every hour; and every 15 minutes for an hour
    after a person opens the license server's page to ask for one. The request's state and its
    license show in the console with no click.
  - A failed report is tried again after a delay that grows with each failure, up to a day, with
    jitter. Whatever it ends in, the licenses the installation holds stay in force.
  - An installation sends none while it holds no license, or while the license in force says
    `none`; nor while an upgrade rolls out past this release, whose newer pods report.
  - The full report says how many applications, utility services and environments there are, and
    which of the license's features are in use. With the report off, it says only the license,
    EHOS's version, and which build runs: the digest of its image and its commit (D-249), each
    `null` when the process does not know it.
  """

  alias Ehos.Applications
  alias Ehos.Audit
  alias Ehos.Clock
  alias Ehos.Environments
  alias Ehos.Licensing.{Answer, Client, License, Messages, Node, Queue, Release, Store}
  alias Ehos.Repo

  @day 86_400
  @first_retry 300
  # While a request is open, or a person may be sending one. D-212 sets the interval; the fast
  # one lasts 2 days after the request, then an hour while it stays open, so a request nobody
  # decides costs the license server 24 reports a day at most.
  @asking 15 * 60
  @asking_for 3_600
  @open_for 2 * 86_400
  @open_later 3_600

  @typedoc """
  What a run did: sent the report, and how it ended (`:ok`, or a `t:Ehos.Licensing.Client.error/0`);
  or sent none, and why.
  """
  @type run ::
          {:sent, :ok | Client.error()}
          | :not_due
          | :unregistered
          | :no_report
          | :upgrade

  @doc """
  Sends the report to `server` at `now` when it is due, or at once with `force: true`, as
  "Check now" asks. Other `opts` go to `Ehos.Licensing.Client`.
  """
  @spec run(String.t(), integer(), keyword()) :: run()
  def run(server, now, opts \\ []) do
    {force, opts} = Keyword.pop(opts, :force, false)
    {:ok, claimed} = Repo.transact(fn -> {:ok, claimed(force, now)} end)
    sent(claimed, server, now, opts)
  end

  @doc """
  Whether the installation reports, and the license in force that says how often: `{:ok, license}`,
  or why it sends none.
  """
  @spec reporting(integer()) :: {:ok, License.t()} | {:error, :unregistered | :no_report}
  def reporting(now) do
    keys = Release.current().keys()
    context = Node.context(keys, Store.identity().kid, Store.revocations(), now)

    case Queue.in_force(Node.held(context), now) do
      nil -> {:error, :unregistered}
      %License{report: :none} -> {:error, :no_report}
      license -> {:ok, license}
    end
  end

  defp claimed(force, now) do
    :ok = Store.lock_calls()
    state = Store.report()

    cond do
      Audit.upgrade_in_progress?() -> :upgrade
      not force and is_integer(state.next_at) and state.next_at > now -> :not_due
      true -> due(force, state, now)
    end
  end

  defp due(force, state, now) do
    case reporting(now) do
      {:ok, license} -> scheduled(force, state, license, now)
      {:error, reason} -> reason
    end
  end

  # D-212: the first report at a time chosen at random within the license's period.
  defp scheduled(false = _force, %{next_at: nil}, license, now) do
    :ok = Store.report_changed(next_at: now + :rand.uniform(period(license, now)))
    :not_due
  end

  defp scheduled(_force, state, license, now) do
    # Claimed: another node finds the next report ahead, even if this one never records. The claim
    # counts as a failure until a success sets the count back, so a report that raises or dies
    # before it records still waits longer each time.
    :ok =
      Store.report_changed(
        next_at: now + retry_delay(state.failures),
        failures: state.failures + 1
      )

    {:claimed, license, state}
  end

  @doc """
  Records that a person opened the license server's page to ask for Enterprise at `now`, and
  brings the next report forward to 15 minutes from then at the latest.
  """
  @spec enterprise_page_opened(integer()) :: :ok
  def enterprise_page_opened(now) do
    {:ok, :ok} =
      Repo.transact(fn ->
        :ok = Store.lock_calls()
        :ok = Store.enterprise_page_opened(now)
        next_at = Store.report().next_at
        {:ok, Store.report_changed(next_at: min(next_at || now + @asking, now + @asking))}
      end)

    :ok
  end

  # How long until the next report, in seconds, never past the license's interval: 15 minutes for
  # 2 days after an open request was asked, and for the hour after a person opens the page; an
  # hour while the request stays open after that.
  defp period(license, now) do
    request = Store.enterprise_request()
    min(license.report * @day, open_period(request, now))
  end

  defp open_period(request, now) do
    cond do
      asking?(request.page_opened_at, now) -> @asking
      not open?(request) -> :infinity
      now < asked(request, now) + @open_for -> @asking
      true -> @open_later
    end
  end

  defp open?(request), do: request.state in [:waiting, :accepted]

  # The license server says when the request was asked; the 2 days never count from later than
  # the report whose answer first said it, so a time in the future buys no more reports.
  defp asked(%{asked_at: asked_at, state_known_at: known_at}, now),
    do: Enum.min([asked_at || now, known_at || now, now])

  defp asking?(nil = _opened_at, _now), do: false
  defp asking?(opened_at, now), do: now < opened_at + @asking_for

  # 5 minutes, doubled for each failure in a row, at most a day, and up to a quarter more.
  defp retry_delay(failures) do
    delay = min(@first_retry * Integer.pow(2, min(failures, 10)), @day)
    delay + :rand.uniform(div(delay, 4))
  end

  defp sent({:claimed, license, state}, server, now, opts) do
    body = body(license, state.full, server, now)

    case Clock.timed(now, fn -> Client.current().report(server, body, opts) end) do
      # The server saw this `jti` before: a new report, with a new one, once.
      {{:error, {:refused, "replayed_report"}}, received} ->
        body = body(license, state.full, server, received)

        {result, answered} =
          Clock.timed(received, fn -> Client.current().report(server, body, opts) end)

        recorded(result, body, server, {received, answered})

      {result, received} ->
        recorded(result, body, server, {now, received})
    end
  end

  defp sent(skipped, _server, _now, _opts), do: skipped

  defp body(license, full, server, now) do
    Messages.report(Store.identity(), server, now, claims(license, full))
  end

  defp claims(license, false = _full) do
    %{
      license: license.jti,
      version: Ehos.Version.version(),
      image: Ehos.Version.image_digest(),
      commit: Ehos.Version.commit()
    }
  end

  defp claims(license, true = _full) do
    kinds = Applications.count_by_kind()

    license
    |> claims(false)
    |> Map.merge(%{
      applications: kinds.application,
      utility_services: kinds.service,
      environments: Environments.count(),
      # No Enterprise feature exists yet; each feature's record says how its use is counted.
      features_in_use: []
    })
  end

  # The licenses the answer brings and the report's record commit together.
  # `sent` is when the report was sent, `now` when its answer came, which the licenses it brings
  # are checked against.
  defp recorded({:ok, answer}, body, server, {sent, now}) do
    {:ok, :ok} =
      Repo.transact(fn ->
        _summary = Answer.keep(answer, server, sent, now)

        next_at =
          case reporting(now) do
            {:ok, license} -> now + period(license, now)
            {:error, _none} -> nil
          end

        {:ok,
         Store.report_changed(
           body: body,
           sent_at: sent,
           result: "ok",
           failures: 0,
           next_at: next_at
         )}
      end)

    # Once committed: an answer that revokes or drops the license in force takes it from this
    # node's memory before the caller reads it.
    :ok = Node.changed()
    {:sent, :ok}
  end

  # The claim counted the failure already.
  defp recorded({:error, reason}, body, _server, {sent, _now}) do
    :ok = Store.report_changed(body: body, sent_at: sent, result: result(reason))
    {:sent, reason}
  end

  @doc "How a report ended, as the report's row keeps it and EHOS's API says it."
  @spec result(:ok | Client.error()) :: String.t()
  def result(:ok), do: "ok"
  def result({:refused, code}), do: code
  def result({:status, status}), do: "status_#{status}"
  def result(reason) when is_atom(reason), do: Atom.to_string(reason)
end
