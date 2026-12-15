defmodule EhosWeb.ApplicationLive.Format do
  @moduledoc """
  Writes a time, an image, a kind of workload or a list of environments for the parts of an
  application's tabs: a version's, a deployment's, a build's, a secret's, an agreement's; and for
  the list of applications (`EhosWeb.ApplicationsLive`).
  """

  @doc "A time as the page writes it, to the minute, in UTC."
  @spec at(DateTime.t()) :: String.t()
  def at(%DateTime{} = at), do: Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")

  @doc """
  An image by its digest, shortened: the digest is the record, and the repository is in the
  title the page gives it. An image with no digest is written whole, and none as `none`.
  """
  @spec short_image(String.t() | nil) :: String.t()
  def short_image(image) when is_binary(image) do
    case String.split(image, "@sha256:", parts: 2) do
      [_repository, hex] -> "sha256:" <> String.slice(hex, 0, 12)
      _other -> image
    end
  end

  def short_image(nil), do: "none"

  @doc """
  What runs in production, for a list of applications (#2366): the image in force in each
  production environment, after the environment's name, or that nothing runs there.
  """
  @spec in_production([%{environment: String.t(), image: String.t()}]) :: String.t()
  def in_production([]), do: "Nothing deployed"

  def in_production(listed),
    do: Enum.map_join(listed, ", ", &"#{&1.environment} #{short_image(&1.image)}")

  @doc "When an application was last deployed, for a list of applications, or that it never was."
  @spec last_deployed(DateTime.t() | nil) :: String.t()
  def last_deployed(nil), do: "Never"
  def last_deployed(%DateTime{} = at), do: at(at)

  @doc """
  The three facts of an application for a list of applications (`Ehos.Deployments.facts/2`), as
  the list writes them: `—` for each when the reader may read none of its deployments, and for
  what runs in production or the previews when the reader may read no environment of that kind.
  """
  @spec facts(Ehos.Deployments.facts() | nil) :: %{
          in_production: String.t(),
          previews: String.t(),
          last_deployed: String.t()
        }
  def facts(nil), do: %{in_production: "—", previews: "—", last_deployed: "—"}

  def facts(facts),
    do: %{
      in_production: unknown_or(facts.in_production, &in_production/1),
      previews: unknown_or(facts.previews, &Integer.to_string/1),
      last_deployed: last_deployed(facts.last_deployed_at)
    }

  defp unknown_or(nil, _write), do: "—"
  defp unknown_or(fact, write), do: write.(fact)

  @doc "What a person reads for a kind of workload (D-175)."
  @spec kind(:application | :service) :: String.t()
  def kind(:application), do: "Application"
  def kind(:service), do: "Utility service"

  @doc """
  Where a version runs, short enough for a badge: the shared environments by name, and the
  previews by their number, which can reach dozens, as in `production · 12 previews`. The page
  names each environment in the badge's title.
  """
  @spec environments_said([%{name: String.t(), type: atom()}]) :: String.t()
  def environments_said(environments) do
    {previews, shared} = Enum.split_with(environments, &(&1.type == :ephemeral))

    [Enum.map_join(shared, ", ", & &1.name), previews_said(length(previews))]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(" · ")
  end

  defp previews_said(0), do: ""
  defp previews_said(1), do: "1 preview"
  defp previews_said(count), do: "#{count} previews"
end
