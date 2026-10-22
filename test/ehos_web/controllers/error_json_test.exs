defmodule EhosWeb.ErrorJSONTest do
  use EhosWeb.ConnCase, async: true

  test "renders 404" do
    assert EhosWeb.ErrorJSON.render("404.json", %{}) == %{errors: %{detail: "Not Found"}}
  end

  test "renders 500" do
    assert EhosWeb.ErrorJSON.render("500.json", %{}) ==
             %{errors: %{detail: "Internal Server Error"}}
  end

  test "renders 503 for a manifest a newer EHOS stored with why (#895)" do
    reason = %Ehos.Applications.Manifest.NewerVersion{schema: "ehos.manifest/v9999"}

    assert %{errors: %{detail: "the manifest is an ehos.manifest/v9999, newer" <> _}} =
             EhosWeb.ErrorJSON.render("503.json", %{reason: reason})

    assert EhosWeb.ErrorJSON.render("503.json", %{}) == %{
             errors: %{detail: "Service Unavailable"}
           }
  end
end
