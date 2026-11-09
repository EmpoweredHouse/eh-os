defmodule Ehos.Audit.DetailsBoundTest do
  # The backstop that keeps every string of a row's details to 1,024 code points (D-46), and what
  # `Ehos.Audit.given/1` keeps of text a caller sent, for any string and any term.
  use Ehos.DataCase, async: true
  use ExUnitProperties

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Audit.Event

  @moduletag evidence: "D-46"

  @bound 1_024

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{admin: Scope.for_person(administrator)}
  end

  describe "a row's details" do
    property "keep every string storable and within the bound, and two strings apart", c do
      check all texts <- one_of([uniq_list_of(text(), min_length: 1, max_length: 4), alike()]),
                max_runs: 50 do
        details = %{"texts" => texts, "keyed" => Map.new(texts, &{&1, 1})}

        kept = recorded(c.admin, details)

        for text <- kept["texts"] ++ Map.keys(kept["keyed"]) do
          assert Ehos.Text.storable?(text)
          assert length(String.codepoints(text)) <= @bound
        end

        assert length(Enum.uniq(kept["texts"])) == length(texts)
        assert map_size(kept["keyed"]) == length(texts)
      end
    end

    property "keep a storable string within the bound as it is", c do
      check all length <- one_of([integer(0..@bound), constant(@bound)]),
                text <-
                  one_of([
                    string(:utf8, length: length),
                    string([0x10000..0x10FFFF], length: length)
                  ]),
                not String.contains?(text, <<0>>),
                not digest_ended?(text),
                max_runs: 50 do
        assert recorded(c.admin, %{"text" => text}) == %{"text" => text}
      end
    end

    property "keep a string past the bound as its first 959 code points, # and its SHA-256", c do
      check all head <- string(:utf8, length: 959),
                rest <- string(:utf8, min_length: 66, max_length: 200),
                text = String.replace(head <> rest, <<0>>, "x"),
                max_runs: 25 do
        hash = :sha256 |> :crypto.hash(text) |> Base.encode16(case: :lower)
        kept = text |> String.codepoints() |> Enum.take(959) |> Enum.join()

        assert recorded(c.admin, %{"text" => text}) == %{"text" => kept <> "#" <> hash}
      end
    end
  end

  describe "given/1" do
    property "keeps at most 64 code points of storable text, whatever it is given" do
      check all given <- one_of([binary(), string(:utf8), term()]) do
        kept = Audit.given(given)

        assert Ehos.Text.storable?(kept)
        assert length(String.codepoints(kept)) <= 64
      end
    end

    property "keeps storable text of at most 64 code points as it is" do
      check all text <- string(:utf8, max_length: 64), not String.contains?(text, <<0>>) do
        assert Audit.given(text) == text
      end
    end
  end

  # The details of the row one decision records, found by a mark of its own: every run of a
  # property records one in the same test.
  defp recorded(scope, details) do
    mark = "run-#{System.unique_integer([:positive])}"
    entry = [details: Map.put(details, "mark", mark)]
    {:ok, :done} = Audit.decide(scope, "agent.create", entry, fn -> {:ok, :done, []} end)

    Repo.one!(
      from e in Event,
        where: e.action == "agent.create" and fragment("?->>'mark' = ?", e.details, ^mark),
        select: e.details
    )
    |> Map.delete("mark")
  end

  # Text of every kind the backstop tells apart: short, long, alike, with a NUL, not UTF-8.
  defp text do
    one_of([
      string(:utf8, max_length: 40),
      string(:utf8, min_length: 1_000, max_length: 1_100),
      # Alike for longer than the bound, so only the digest keeps two of them apart.
      map(string(?a..?b, min_length: 5, max_length: 30), &(String.duplicate("a", 1_020) <> &1)),
      map(string(:utf8, max_length: 10), &(&1 <> <<0>>)),
      binary(min_length: 1, max_length: 20)
    ])
  end

  # Two to four strings alike for longer than the bound, so only the digest keeps them apart.
  defp alike do
    map(
      uniq_list_of(string(?a..?z, min_length: 5, max_length: 30), min_length: 2, max_length: 4),
      fn
        suffixes -> Enum.map(suffixes, &(String.duplicate("a", 1_020) <> &1))
      end
    )
  end

  defp digest_ended?(text), do: String.match?(text, ~r/#[0-9a-f]{64}\z/)
end
