defmodule EhosWeb.TimeCursor do
  @moduledoc """
  The cursor of a page of EHOS's API that lists rows the newest first: the last row's time and id,
  as JSON in unpadded base64url. It is opaque to the caller, and read back only when both are what
  they must be, so a cursor this API did not give is refused rather than read.
  """

  @doc "The cursor of the row with `time` and `id`."
  @spec write(DateTime.t(), Ecto.UUID.t()) :: String.t()
  def write(%DateTime{} = time, id),
    do: Base.url_encode64(Jason.encode!([DateTime.to_iso8601(time), id]), padding: false)

  @doc "The time and id a cursor names; nil for no cursor; `:error` for one this API did not give."
  @spec read(term()) :: {:ok, {DateTime.t(), Ecto.UUID.t()} | nil} | :error
  def read(nil), do: {:ok, nil}

  def read(cursor) when is_binary(cursor) do
    with {:ok, json} <- Base.url_decode64(cursor, padding: false),
         {:ok, [time, id]} when is_binary(time) <- Jason.decode(json),
         {:ok, time, 0} <- DateTime.from_iso8601(time),
         true <- recorded_time?(time),
         {:ok, id} <- Ecto.UUID.cast(id) do
      {:ok, {time, id}}
    else
      _invalid -> :error
    end
  end

  def read(_other), do: :error

  # A time before any row is no cursor this API gave: ISO 8601 reads years down to -9999, which
  # Postgrex and PostgreSQL's timestamps cannot take, and the read would fail rather than refuse
  # it. No later bound is needed: ISO 8601 reads no year past 9999, which PostgreSQL holds.
  defp recorded_time?(time), do: DateTime.compare(time, ~U[2000-01-01 00:00:00Z]) != :lt
end
