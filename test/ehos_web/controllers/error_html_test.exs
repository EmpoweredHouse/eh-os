defmodule EhosWeb.ErrorHTMLTest do
  use EhosWeb.ConnCase, async: true

  # Bring render_to_string/4 for testing custom views
  import Phoenix.Template, only: [render_to_string: 4]

  test "renders 404.html" do
    assert render_to_string(EhosWeb.ErrorHTML, "404", "html", []) == "Not Found"
  end

  test "renders 500.html" do
    assert render_to_string(EhosWeb.ErrorHTML, "500", "html", []) == "Internal Server Error"
  end

  test "renders 503.html for a manifest a newer EHOS stored with why (#895)" do
    reason = %Ehos.Applications.Manifest.NewerVersion{schema: "ehos.manifest/v9999"}

    assert render_to_string(EhosWeb.ErrorHTML, "503", "html", %{reason: reason}) =~
             "newer than this EHOS"

    assert render_to_string(EhosWeb.ErrorHTML, "503", "html", []) == "Service Unavailable"
  end
end
