defmodule Ehos.Licensing.EnterpriseRequest do
  @moduledoc """
  An Enterprise request (D-251, `docs/licensing-protocol.md`, "Ask for Enterprise"): the state of
  the request as the license server says it in the answer to a report, read within the protocol's
  bounds. A person asks on the license server's page, so EHOS never sends the request itself.

  The state only informs the administrator; it turns no feature on or off. So a state outside the
  bounds is not an error of the answer that carries it: `state/1` says so, and the caller keeps
  the rest of the answer.
  """

  @typedoc """
  The state of a request: its identifier, where it is, when it arrived, when a decision is
  promised by, when the EE license is promised by once the terms are agreed, the EE license's
  `jti` once there is one, and the issuer's reason when it is closed. Times are Unix seconds.
  """
  @type state :: %{
          id: String.t(),
          state: :waiting | :accepted | :licensed | :closed,
          asked_at: non_neg_integer(),
          decide_by: non_neg_integer(),
          license_by: non_neg_integer() | nil,
          license: String.t() | nil,
          reason: String.t() | nil
        }

  @states %{
    "waiting" => :waiting,
    "accepted" => :accepted,
    "licensed" => :licensed,
    "closed" => :closed
  }

  # The protocol's bounds.
  @max_reason 1_000
  # The last second of the year 9999.
  @max_time 253_402_300_799
  @identifier ~r/\A[A-Za-z0-9._-]{1,128}\z/
  @control_or_format ~r/[\p{Cc}\p{Cf}]/u

  @doc """
  The state `object` as an answer carries it: `{:ok, nil}` when the installation did not ask, as
  `null` or a missing field says; `{:ok, state}` within the protocol's bounds; `:out_of_bounds`
  otherwise, an unknown `state` included. A field the protocol does not name is left out.
  """
  @spec state(term()) :: {:ok, state() | nil} | :out_of_bounds
  def state(nil), do: {:ok, nil}

  def state(
        %{"state" => name, "id" => id, "asked_at" => asked_at, "decide_by" => decide_by} = object
      )
      when is_map_key(@states, name) do
    state = Map.fetch!(@states, name)

    with true <- identifier?(id) and time?(asked_at) and time?(decide_by),
         {:ok, extra} <- extra(state, object) do
      {:ok, Map.merge(%{id: id, state: state, asked_at: asked_at, decide_by: decide_by}, extra)}
    else
      _out_of_bounds -> :out_of_bounds
    end
  end

  def state(_object), do: :out_of_bounds

  # What each state carries beyond the four fields every state has, as the protocol's table says.
  defp extra(:waiting, object),
    do: only(object, %{license_by: nil, license: nil, reason: nil}, [])

  defp extra(:accepted, object) do
    license_by = object["license_by"]

    if is_nil(license_by) or time?(license_by),
      do: only(object, %{license_by: license_by, license: nil, reason: nil}, ["license_by"]),
      else: :out_of_bounds
  end

  defp extra(:licensed, %{"license_by" => license_by, "license" => license} = object) do
    if time?(license_by) and identifier?(license),
      do:
        only(object, %{license_by: license_by, license: license, reason: nil}, [
          "license_by",
          "license"
        ]),
      else: :out_of_bounds
  end

  defp extra(:closed, %{"reason" => reason} = object) do
    if reason?(reason),
      do: only(object, %{license_by: nil, license: nil, reason: reason}, ["reason"]),
      else: :out_of_bounds
  end

  defp extra(_state, _object), do: :out_of_bounds

  # A field of a state that the protocol names only for other states puts the object out of bounds.
  defp only(object, extra, allowed) do
    others = ~w(license_by license reason) -- allowed

    if Enum.all?(others, &is_nil(object[&1])),
      do: {:ok, extra},
      else: :out_of_bounds
  end

  defp identifier?(value), do: is_binary(value) and Regex.match?(@identifier, value)
  defp time?(value), do: is_integer(value) and value in 0..@max_time

  # The protocol's bounds hold no NUL in a string, and PostgreSQL's `text` refuses one.
  defp reason?(value),
    do:
      is_binary(value) and String.valid?(value) and byte_size(value) in 1..@max_reason//1 and
        not String.contains?(value, <<0>>)

  @doc """
  `text`, an issuer's sentence, as the console and EHOS's API show it: each control or format
  character as its code point, such as `<U+202E>`, so it never reaches a terminal as it is.
  """
  @spec shown(String.t()) :: String.t()
  def shown(text) do
    Regex.replace(@control_or_format, text, fn char ->
      <<code::utf8>> = char
      "<U+" <> (code |> Integer.to_string(16) |> String.pad_leading(4, "0")) <> ">"
    end)
  end
end
