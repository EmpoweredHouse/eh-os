defmodule Ehos.Licensing.Queue do
  @moduledoc """
  Which of an installation's licenses is in force at a time, and which it keeps (D-212): computed
  from the licenses and the clock alone, so the order in which they arrived never counts, and a
  license bought ahead takes over at its `nbf` with nothing written.

  - In force: of the EE licenses whose `nbf` has passed and whose `exp` has not, the one with the
    latest `iat`, and of two with the same `iat` the one whose `jti` sorts last; with none, the CE
    license with the latest `iat`; with none, nothing, and the installation is unregistered.
  - Kept: the latest CE license, and each EE license until a day after its `exp`, unless an EE
    license with a later `iat` covers its whole period.
  """

  alias Ehos.Licensing.License

  @margin 86_400

  @typedoc """
  What the licenses make of the installation: unregistered with none in force, CE, EE, or CE
  again after the last EE license ended.
  """
  @type state :: :unregistered | :ce | :ee | :ee_lapsed

  @doc "How long, in seconds, an EE license is kept after its `exp`: a day."
  @spec margin() :: pos_integer()
  def margin, do: @margin

  @doc "The license in force at `now`, in seconds since the Unix epoch, or `nil`."
  @spec in_force([License.t()], integer()) :: License.t() | nil
  def in_force(licenses, now) do
    current_ee =
      Enum.filter(licenses, &(&1.edition == :ee and &1.nbf <= now and now < &1.exp))

    case current_ee do
      [] -> latest(Enum.filter(licenses, &(&1.edition == :ce)))
      ee -> latest(ee)
    end
  end

  @doc """
  What `licenses` make of the installation at `now`, where `ee_exp` is the latest `exp` of an EE
  license it ever held, or `nil`: with a CE license in force, EE lapsed once that `exp` passed. An
  EE license bought ahead counts, so between two EE licenses the state is CE.
  """
  @spec state([License.t()], integer(), integer() | nil) :: state()
  def state(licenses, now, ee_exp) do
    case in_force(licenses, now) do
      %License{edition: :ee} -> :ee
      %License{edition: :ce} when is_integer(ee_exp) and ee_exp <= now -> :ee_lapsed
      %License{edition: :ce} -> :ce
      nil -> :unregistered
    end
  end

  @doc "The licenses of `licenses` the installation keeps at `now`, in no particular order."
  @spec held([License.t()], integer()) :: [License.t()]
  def held(licenses, now) do
    {ce, ee} = Enum.split_with(licenses, &(&1.edition == :ce))
    ee = Enum.filter(ee, &(&1.exp + @margin > now))
    covered = Enum.filter(ee, fn license -> Enum.any?(ee, &covers?(&1, license)) end)

    List.wrap(latest(ce)) ++ (ee -- covered)
  end

  @doc "Whether `feature` is on at `now`: the license in force is EE and names it."
  @spec enabled?([License.t()], String.t(), integer()) :: boolean()
  def enabled?(licenses, feature, now) do
    case in_force(licenses, now) do
      %License{edition: :ee, features: features} -> feature in features
      _ce_or_none -> false
    end
  end

  defp covers?(later, license),
    do: later.iat > license.iat and later.nbf <= license.nbf and later.exp >= license.exp

  defp latest([]), do: nil
  defp latest(licenses), do: Enum.max_by(licenses, &{&1.iat, &1.jti})
end
