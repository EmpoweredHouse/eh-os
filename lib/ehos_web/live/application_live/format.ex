defmodule EhosWeb.ApplicationLive.Format do
  @moduledoc """
  Writes a time, an image or a kind of workload for the parts of an application's page
  (`EhosWeb.ApplicationLive`): a version's, a deployment's, a build's, a secret's, an agreement's;
  and for the list of applications (`EhosWeb.ApplicationsLive`).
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

  @doc "What a person reads for a kind of workload (D-175)."
  @spec kind(:application | :service) :: String.t()
  def kind(:application), do: "Application"
  def kind(:service), do: "Utility service"
end
