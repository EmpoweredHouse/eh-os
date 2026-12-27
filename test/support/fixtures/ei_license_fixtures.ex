defmodule Ehos.EiLicenseFixtures do
  @moduledoc """
  The Enterprise license that names `empowered_intelligence_export` (D-260), for the tests of what
  asks for it: the licensing node under its own name, as a release starts it, and the license in
  force, not started yet, lapsed or missing.

  The node reads the clock and the database that the test owns, as global mocks and a shared
  sandbox give them, so a test that uses this module is not async, and runs in `group: :licensing`.
  """

  use Boundary, top_level?: true, check: [out: false]

  import Ehos.LicensingFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Licensing
  alias Ehos.Licensing.{Features, Node, ReleaseMock}

  @day 86_400
  # 2030-01-15 00:00:00 UTC.
  @start 1_894_665_600

  @typedoc "The node's license key, the installation's identifier and the clock that the test moves."
  @type licensing :: %{key: map(), sub: String.t(), clock: pid()}

  @doc """
  Starts the licensing node at 00:00 UTC on 15 January 2030, on a clock that only `after_days/2`
  moves, with no license.
  """
  @spec start_licensing() :: licensing()
  def start_licensing do
    Hammox.set_mox_global()
    key = signing_key()
    feature = Features.empowered_intelligence_export()
    Hammox.stub(ReleaseMock, :keys, fn -> trusted([key]) end)
    Hammox.stub(ReleaseMock, :features, fn -> [feature] end)

    clock = ExUnit.Callbacks.start_supervised!({Agent, fn -> %{unix: @start, monotonic: 0} end})

    Hammox.stub(Ehos.ClockMock, :utc_now, fn ->
      DateTime.from_unix!(Agent.get(clock, & &1.unix))
    end)

    Hammox.stub(Ehos.ClockMock, :monotonic_ms, fn -> Agent.get(clock, & &1.monotonic) end)

    _pid = ExUnit.Callbacks.start_supervised!({Node, keys: trusted([key]), features: [feature]})
    _state = :sys.get_state(Node)

    %{key: key, sub: Licensing.identifier(), clock: clock}
  end

  @doc "Installs, as `admin`, a Community license, which turns nothing on."
  @spec community_license(licensing(), Scope.t()) :: :ok
  def community_license(licensing, admin),
    do: install(licensing, admin, claims(licensing.sub, @start))

  @doc """
  Installs, as `admin`, the Enterprise license that names the feature, over a Community one: it
  starts after `:from` days, 0 unless given, and ends after `:until` days, 365 unless given.
  """
  @spec license(licensing(), Scope.t(), keyword()) :: :ok
  def license(licensing, admin, opts \\ []) do
    :ok = community_license(licensing, admin)

    claims =
      ee_claims(licensing.sub, @start,
        features: ["empowered_intelligence_export"],
        nbf: @start + Keyword.get(opts, :from, 0) * @day,
        exp: @start + Keyword.get(opts, :until, 365) * @day
      )

    install(licensing, admin, claims)
  end

  @doc "Moves the clock `days` days on."
  @spec after_days(licensing(), pos_integer()) :: :ok
  def after_days(licensing, days) do
    :ok = Agent.update(licensing.clock, &%{&1 | unix: &1.unix + days * @day})
    read_licenses(licensing)
  end

  defp install(licensing, admin, claims) do
    {:ok, _reading} = Licensing.install(admin, sign(licensing.key, claims))
    read_licenses(licensing)
  end

  # The node reads now, not inside the action's transaction: in the test's sandbox it would wait
  # for the one connection that transaction holds.
  defp read_licenses(licensing) do
    :ok = Agent.update(licensing.clock, &%{&1 | monotonic: &1.monotonic + 5_000})
    _on = Node.enabled?("empowered_intelligence_export", Node)
    _state = :sys.get_state(Node)
    :ok
  end
end
