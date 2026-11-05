defmodule EhosWeb.FormsTest do
  use ExUnit.Case, async: true

  alias EhosWeb.Forms

  @fields %{name: :string, value: :string}

  test "a form holds what the person gave, and shows no error until one is given" do
    form = Forms.form(@fields, %{"name" => "smtp", "value" => "s3cret"}, as: :secret)

    assert form.name == "secret"
    assert form[:name].value == "smtp"
    assert form[:value].value == "s3cret"
    assert form.errors == []
  end

  test "an error is shown under its field, given or not" do
    form = Forms.form(@fields, %{}, as: :secret, errors: [name: "The name is not valid."])

    assert Forms.errors(form, :name) == ["The name is not valid."]
    assert Forms.errors(form, :value) == []
    assert Phoenix.Component.used_input?(form[:name])
  end

  test "a dropped field keeps no value, and its error still shows" do
    form =
      Forms.form(@fields, %{"name" => "smtp", "value" => "s3cret"},
        as: :secret,
        drop: [:value],
        errors: [value: "The value is not valid."]
      )

    assert form[:value].value in [nil, ""]
    assert form[:name].value == "smtp"
    assert Forms.errors(form, :value) == ["The value is not valid."]
    assert Phoenix.Component.used_input?(form[:value])
  end

  test "a crafted event's other fields are left out, and a text field given no text is empty" do
    form = Forms.form(@fields, %{"name" => %{"x" => 1}, "admin" => "true"}, as: :secret)

    assert form[:name].value in [nil, ""]
    assert form.errors == []
    refute Map.has_key?(form.params, "admin")
    assert Forms.form(@fields, "not a map", as: :secret).params == %{}
  end
end
