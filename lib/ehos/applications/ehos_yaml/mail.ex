defmodule Ehos.Applications.EhosYaml.Mail do
  @moduledoc """
  The mail a workload asks to send through EHOS, as EHOS reads it from `ehos.yaml/v6` (D-140):
  whom it writes to, `:internal` for people in EHOS's directory only or `:external` for any
  address as well, and the domains where it receives the answers, none when the file names none.
  Asking is not sending: the sending waits for someone who holds `ehos.mail.manage` to agree.
  """

  @enforce_keys [:level]
  defstruct [:level, reply_domains: []]

  @type level :: :internal | :external
  @type t :: %__MODULE__{level: level(), reply_domains: [String.t()]}

  @doc """
  What the workload asks, as the console says it: whom it writes to and, when it names any, where
  the answers go, its domains sorted, as the manifest digest sorts them. The check page and the
  deploy page say it alike.
  """
  @spec asked(t()) :: String.t()
  def asked(%__MODULE__{level: level, reply_domains: domains}) do
    replies =
      case Enum.sort(domains) do
        [] -> ""
        sorted -> ", with replies to #{Enum.join(sorted, ", ")}"
      end

    "send mail through EHOS #{whom(level)}#{replies}"
  end

  defp whom(:internal), do: "to people in EHOS's directory only"
  defp whom(:external), do: "to any address"
end
