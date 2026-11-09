defmodule Ehos.Builds.StatedTest do
  # D-146 (#1032): a stated field's form is checked, never its truth; text in another script, or
  # holding a joiner, is taken, and nothing that could read as another value or as a label.
  use ExUnit.Case, async: true

  alias Ehos.Builds.Stated

  @moduletag evidence: "D-146"

  @now ~U[2026-10-27 10:00:00Z]
  @commit String.duplicate("a", 40)

  defp read(fields, by \\ :pipeline), do: Stated.read(fields, by, @now)

  defp refused(fields, by \\ :pipeline) do
    assert {:error, reasons} = read(fields, by)
    reasons
  end

  test "takes nothing, and every field in its form" do
    assert read(nil) == {:ok, %{}}

    fields = %{
      "title" => "Lend a book for longer",
      "author" => "Ada Lovelace",
      "committed_at" => "2026-10-27T09:59:59Z",
      "pull_request" => %{"number" => 42, "head" => @commit, "title" => "Longer loans"},
      "commits" => [%{"commit" => @commit, "title" => "Count the days"}]
    }

    assert read(fields) == {:ok, fields}
  end

  test "takes text in another script, an emoji's joiner, and keeps it normalised to NFC" do
    decomposed = "Mu\u0308ller"
    assert {:ok, %{"author" => "Müller"}} = read(%{"author" => decomposed})
    assert {:ok, _} = read(%{"author" => "مهسا\u200C رضایی"})
    assert {:ok, _} = read(%{"title" => "Ship it 👩\u200D💻"})
    assert {:ok, _} = read(%{"title" => "日本語のタイトル"})
  end

  test "refuses a control character or a bidirectional control in text" do
    assert refused(%{"title" => "a\nb"}) == [{["title"], "must hold no control character"}]

    assert [{["author"], "must hold no bidirectional control" <> _}] =
             refused(%{"author" => "admin\u202Eevil"})

    assert [{["commits", 0, "title"], _}] =
             refused(%{"commits" => [%{"commit" => @commit, "title" => "x\u2066y"}]})
  end

  test "refuses text past 256 code points, or empty" do
    assert {:ok, _} = read(%{"title" => String.duplicate("é", 256)})

    assert refused(%{"title" => String.duplicate("a", 257)}) == [
             {["title"], "must be 1 to 256 characters"}
           ]

    assert [{["title"], _}] = refused(%{"title" => ""})
  end

  test "refuses a commit or a ref outside its form, in ASCII" do
    assert [{["pull_request", "head"], _}] =
             refused(%{"pull_request" => %{"head" => "ａ" <> String.duplicate("a", 39)}})

    assert [{["ref"], _}] = refused(%{"ref" => "refs/heads/mаin"}, :person)
    assert [{["commit"], _}] = refused(%{"commit" => "abc123"}, :person)
  end

  test "takes a commit and a ref from a person alone" do
    assert {:ok, _} = read(%{"commit" => @commit, "ref" => "refs/heads/main"}, :person)

    assert [{["commit"], "is GitHub's token's" <> _}, {["ref"], _}] =
             refused(%{"commit" => @commit, "ref" => "refs/heads/main"})
  end

  test "refuses a commit time after the registration, or not in UTC" do
    assert [{["committed_at"], "must be no later" <> _}] =
             refused(%{"committed_at" => "2026-10-27T10:00:01Z"})

    assert [{["committed_at"], _}] = refused(%{"committed_at" => "2026-10-27T09:00:00+02:00"})
    assert [{["committed_at"], _}] = refused(%{"committed_at" => "yesterday"})
  end

  test "refuses more than 100 commits before it, and a field not named" do
    many = for _n <- 1..101, do: %{"commit" => @commit, "title" => "x"}
    assert refused(%{"commits" => many}) == [{["commits"], "must list at most 100 commits"}]
    assert [{["branch"], _}] = refused(%{"branch" => "main"})
    assert [{["pull_request", "body"], _}] = refused(%{"pull_request" => %{"body" => "x"}})
    assert [{["pull_request", "number"], _}] = refused(%{"pull_request" => %{"number" => 0}})

    assert refused(%{"commits" => [%{"commit" => @commit}]}) == [
             {["commits", 0, "title"], "is required"}
           ]
  end
end
