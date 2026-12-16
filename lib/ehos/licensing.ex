defmodule Ehos.Licensing do
  @moduledoc """
  An installation's licenses (D-212): its identity, the licenses it holds, which one is in force,
  and whether an Enterprise feature is on. Every Enterprise feature asks `enabled?/1` before it
  widens access or adds something, and nothing else decides it.

  - `show/1` and `install/2` are what the console's License page and EHOS's API do, each needing
    `ehos.license.manage`, which only `ehos.administrator` holds, at the platform. Installing is a
    decision in the audit record, allowed or refused; reading is recorded only when refused.
  - A license is checked with no network call, by every rule of D-212, against the keys and the
    revocations the release carries (`Ehos.Licensing.Release`) and those the installation keeps.
  - `enabled?/1` asks the node's process (`Ehos.Licensing.Node`), which holds the licenses in
    memory: no database read and no signature check while memory says on.
  """

  use Boundary,
    deps: [Ehos.Accounts, Ehos.Audit, Ehos.Authority, Ehos.Clock, Ehos.Repo],
    exports: [Keys, License, Node, Queue, Release, Store]

  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Clock
  alias Ehos.Licensing.{License, Node, Queue, Release, Store}

  @manage "ehos.license.manage"

  @typedoc "A license as the console and EHOS's API show it; the times are UTC."
  @type license_reading :: %{
          jti: String.t(),
          edition: :ce | :ee,
          org: String.t(),
          features: [String.t()],
          report: 1..30 | :none,
          issued_at: DateTime.t(),
          not_before: DateTime.t(),
          expires_at: DateTime.t() | nil,
          in_force: boolean()
        }

  @typedoc """
  The installation's licenses as the License page shows them: its identifier, its state
  (`t:Ehos.Licensing.Queue.state/0`), the license in force, every license it holds, the latest
  `iat` first, and the features this release knows.
  """
  @type reading :: %{
          identifier: String.t(),
          state: Queue.state(),
          in_force: license_reading() | nil,
          licenses: [license_reading()],
          known_features: [String.t()]
        }

  @typedoc """
  Why installing a license was refused; each is recorded: `:forbidden`, the caller does not hold
  `ehos.license.manage` at the platform; `:superseded`, a license the installation holds replaces
  it already, as a later CE license or a later EE license over its whole period; or a rule of the
  check (`t:Ehos.Licensing.License.refusal/0`).
  """
  @type refusal :: :forbidden | :superseded | License.refusal()

  @doc "Whether the Enterprise feature `feature` is on, from this node's memory and the clock."
  @spec enabled?(String.t()) :: boolean()
  def enabled?(feature), do: Node.enabled?(feature)

  @doc "The longest license the installation keeps, in bytes."
  @spec max_license_bytes() :: pos_integer()
  def max_license_bytes, do: License.max_length()

  @doc "The installation's identifier: its public key's RFC 7638 thumbprint."
  @spec identifier() :: String.t()
  def identifier, do: Store.identity().kid

  @doc "The installation's licenses, for `scope`."
  @spec show(Scope.t() | nil) :: {:ok, reading()} | {:error, :forbidden}
  def show(scope) do
    if allowed?(scope) do
      {:ok, reading(Clock.unix_now())}
    else
      _ = Audit.refused(scope, "license.read", :missing_capability, capability: @manage)
      {:error, :forbidden}
    end
  end

  @doc """
  Installs, as a decision of `scope`, the license `token`, after checking it by every rule of
  D-212. The licenses it makes unneeded are dropped. A license held already is installed again,
  its token replacing the one stored.
  """
  @spec install(Scope.t() | nil, term()) :: {:ok, license_reading()} | {:error, refusal()}
  def install(scope, token) do
    Audit.decide(
      scope,
      "license.install",
      [capability: @manage, scope: :platform],
      fn ->
        # D-47: first, before the capability is checked.
        :ok = Authority.lock_bindings(:shared)

        with :ok <- may_install(scope),
             :ok = Store.lock(),
             now = Clock.unix_now(),
             sub = identifier(),
             {:ok, license} <- License.verify(token, context(sub, now, 0)),
             {stored, refused} = Node.checked(Node.context(keys(), sub, Store.revocations(), now)),
             held = Queue.held([license | stored], now),
             :ok <- kept(license, held) do
          # The license installed keeps its jti, even where its row held a token now refused.
          dropped = (jtis(stored) -- jtis(held)) ++ (refused -- [license.jti])
          :ok = Store.put(license, dropped, scope.person.id)

          {:ok, license_reading(license, Queue.in_force(held, now)),
           details: %{"jti" => license.jti, "edition" => Atom.to_string(license.edition)}}
        end
      end,
      # A file refused for its content can be sent again at will (D-169).
      bounded: true
    )
    |> told_forbidden()
  end

  # Recorded as a missing capability, counted apart from the file's refusals, and told as forbidden.
  defp told_forbidden({:error, :missing_capability}), do: {:error, :forbidden}
  defp told_forbidden(result), do: result

  defp kept(license, held),
    do: if(license.jti in jtis(held), do: :ok, else: {:error, :superseded})

  defp jtis(licenses), do: Enum.map(licenses, & &1.jti)

  defp reading(now) do
    sub = identifier()
    licenses = verified(sub, now)
    in_force = Queue.in_force(licenses, now)

    %{
      identifier: sub,
      state: Queue.state(licenses, now, Store.ee_exp()),
      in_force: in_force && license_reading(in_force, in_force),
      licenses:
        licenses
        |> Enum.sort_by(&{&1.iat, &1.jti}, :desc)
        |> Enum.map(&license_reading(&1, in_force)),
      known_features: Release.current().features()
    }
  end

  # The licenses stored that hold, as a node loads them.
  defp verified(sub, now),
    do: keys() |> Node.context(sub, Store.revocations(), now) |> Node.held()

  defp context(sub, now, margin),
    do: keys() |> Node.context(sub, Store.revocations(), now) |> Map.put(:margin, margin)

  defp keys, do: Release.current().keys()

  defp license_reading(license, in_force) do
    %{
      jti: license.jti,
      edition: license.edition,
      org: license.org,
      features: license.features,
      report: license.report,
      issued_at: DateTime.from_unix!(license.iat),
      not_before: DateTime.from_unix!(license.nbf),
      expires_at: license.exp && DateTime.from_unix!(license.exp),
      in_force: in_force != nil and in_force.jti == license.jti
    }
  end

  @doc "Whether `scope` holds `ehos.license.manage` at the platform, for a page's link."
  @spec manages?(Scope.t() | nil) :: boolean()
  def manages?(scope), do: allowed?(scope)

  defp may_install(scope),
    do: if(allowed?(scope), do: :ok, else: {:error, :missing_capability})

  defp allowed?(scope), do: Authority.allowed?(scope && scope.person, @manage, :platform)
end
