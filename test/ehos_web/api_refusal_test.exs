defmodule EhosWeb.APIRefusalTest do
  use EhosWeb.ConnCase, async: true

  alias EhosWeb.APIRefusal

  describe "refuse_changeset/3" do
    # #1227: a binding that one value puts in is not read again for the next binding.
    test "says a value that looks like a binding as it was sent" do
      changeset =
        {%{}, %{name: :string}}
        |> Ecto.Changeset.change()
        |> Ecto.Changeset.add_error(:name, "%{value} is taken by %{count} others",
          value: "%{count}",
          count: 3
        )

      conn = APIRefusal.refuse_changeset(build_conn(), :unprocessable_entity, changeset)

      assert json_response(conn, 422) == %{
               "error" => "invalid",
               "message" => "Some fields do not fit: name %{count} is taken by 3 others.",
               "fields" => %{"name" => ["%{count} is taken by 3 others"]}
             }
    end
  end

  describe "too_many_calls/2" do
    test "says a wait of one second in the singular" do
      conn = APIRefusal.too_many_calls(build_conn(), 1)

      assert json_response(conn, 429) == %{
               "error" => "too_many_calls",
               "message" => "Too many calls. Try again in 1 second."
             }

      assert get_resp_header(conn, "retry-after") == ["1"]
    end

    test "says a longer wait in seconds" do
      conn = APIRefusal.too_many_calls(build_conn(), 31)

      assert json_response(conn, 429)["message"] == "Too many calls. Try again in 31 seconds."
      assert get_resp_header(conn, "retry-after") == ["31"]
    end
  end
end
