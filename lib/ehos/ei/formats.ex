defmodule Ehos.Ei.Formats do
  @moduledoc """
  The `format`s of an export field's schema against which the `ei` role checks a value, for JSV
  (`Ehos.Ei.PageCheck`): `date` and `date-time` as JSON Schema defines them, and `int64`, a whole
  number that 64 bits hold. A schema with another `format` cannot be built, so the role reads no
  view whose values it cannot check.
  """

  @behaviour JSV.FormatValidator

  alias JSV.FormatValidator.Default

  @int64 -9_223_372_036_854_775_808..9_223_372_036_854_775_807

  @impl true
  def supported_formats, do: ["date", "date-time", "int64"]

  @impl true
  def applies_to_type?("int64", data), do: is_integer(data)
  def applies_to_type?(_date, data), do: is_binary(data)

  @impl true
  def validate_cast("int64", number) when number in @int64, do: {:ok, number}
  def validate_cast("int64", _number), do: {:error, :out_of_range}
  def validate_cast(format, data), do: Default.validate_cast(format, data)
end
