defmodule Ehos.Domains.ProgressTest do
  # D-155 (#1371): what moves a mapping on, from what the operator reports and from each DNS check,
  # and where a sign-in returns in each state.
  use ExUnit.Case, async: true

  alias Ehos.Domains.{Mapping, Progress}

  @moduletag evidence: "D-155"

  @now ~U[2026-11-08 10:00:00.000000Z]
  @name "ledger.client.example"

  defp mapping(fields), do: struct!(%Mapping{name: @name, entry: "web"}, fields)

  defp served(reported \\ [], available \\ []),
    do: %{domains: [], reported: reported, available: available}

  defp report(certificate, fields \\ %{}),
    do: Map.merge(%{"entry" => "web", "name" => @name, "certificate" => certificate}, fields)

  defp spec_domain(fields), do: Map.merge(%{"entry" => "web", "name" => @name}, fields)

  describe "next/4, at Issuing" do
    test "goes to Switching for the entry PHX_HOST names once the certificate is ready" do
      ready = served([report(%{"ready" => "True", "notAfter" => "2027-02-01T00:00:00Z"})])

      assert Progress.next(mapping(state: :issuing), ready, :host, @now) ==
               {:update, state: :switching, next_check_at: @now}
    end

    test "goes to Active for another entry once the certificate is ready" do
      ready = served([report(%{"ready" => "True"})])

      assert Progress.next(mapping(state: :issuing), ready, :other, @now) ==
               {:update, state: :active}
    end

    test "waits while the certificate is not ready, or ready but expired" do
      issuing = served([report(%{"ready" => "False", "reason" => "Issuing"})])
      expired = served([report(%{"ready" => "True", "notAfter" => "2026-11-01T00:00:00Z"})])

      assert Progress.next(mapping(state: :issuing), issuing, :host, @now) == :none
      assert Progress.next(mapping(state: :issuing), expired, :host, @now) == :none
      assert Progress.next(mapping(state: :issuing), served(), :host, @now) == :none
    end

    test "goes to Failed, with cert-manager's reason, once an issuance failed" do
      failed =
        served([
          report(%{
            "ready" => "False",
            "reason" => "Failed",
            "message" => "The order failed",
            "failedIssuanceAttempts" => 1
          })
        ])

      assert Progress.next(mapping(state: :issuing), failed, :host, @now) ==
               {:update, state: :failed, failure: "Failed: The order failed"}
    end

    test "goes to Failed with no failure when cert-manager gave no reason" do
      failed = served([report(%{"ready" => "False", "failedIssuanceAttempts" => 1})])

      assert Progress.next(mapping(state: :issuing), failed, :host, @now) ==
               {:update, state: :failed, failure: nil}
    end

    test "never takes another entry's report of the same domain" do
      other = served([report(%{"ready" => "True"}, %{"entry" => "api"})])
      assert Progress.next(mapping(state: :issuing), other, :host, @now) == :none
    end
  end

  describe "next/4, switched" do
    test "goes to Active once the last available spec carries the mark" do
      marked = served([], [spec_domain(%{"switched" => true, "removing" => false})])
      unmarked = served([], [spec_domain(%{"switched" => false})])
      switching = mapping(state: :switching, switched: true)

      assert Progress.next(switching, marked, :host, @now) == {:update, state: :active}
      assert Progress.next(switching, unmarked, :host, @now) == :none
      assert Progress.next(mapping(state: :switching), marked, :host, @now) == :none
    end
  end

  describe "next/4, removed in steps" do
    test "clears the mark once the canonical address serves" do
      canonical = mapping(state: :active, switched: true, removal: :canonical)
      served = served([report(%{"ready" => "True"}, %{"canonical" => "Served"})])
      issuing = served([report(%{"ready" => "True"}, %{"canonical" => "Issuing"})])

      assert Progress.next(canonical, served, :host, @now) ==
               {:update, removal: :rollback, switched: false}

      assert Progress.next(canonical, issuing, :host, @now) == :none
    end

    test "deletes the row of one whose entry is no longer served publicly, at either step" do
      canonical = mapping(state: :active, switched: true, removal: :canonical)
      rollback = mapping(state: :active, switched: false, removal: :rollback)

      assert Progress.next(canonical, served(), :gone, @now) == :delete
      assert Progress.next(rollback, served(), :gone, @now) == :delete
      assert Progress.next(mapping(state: :issuing), served(), :gone, @now) == :none
    end

    test "deletes the row once the last available spec carries the mark cleared" do
      rollback = mapping(state: :active, switched: false, removal: :rollback)
      back = served([], [spec_domain(%{"switched" => false, "removing" => true})])
      still = served([], [spec_domain(%{"switched" => true, "removing" => true})])

      assert Progress.next(rollback, back, :host, @now) == :delete
      assert Progress.next(rollback, still, :host, @now) == :none
    end
  end

  describe "checked/4" do
    test "moves one waiting for DNS to Issuing, or waits twice as long" do
      waiting = mapping(state: :waiting_for_dns, disagreed: 2)

      assert Progress.checked(waiting, :agrees, served(), @now) ==
               [state: :issuing, disagreed: 0, next_check_at: DateTime.add(@now, 3600)]

      assert Progress.checked(waiting, :disagrees, served(), @now) ==
               [disagreed: 3, next_check_at: DateTime.add(@now, 480)]
    end

    test "marks one at Switching, or sends it back to Waiting for DNS" do
      switching = mapping(state: :switching, not_agreed: 1)

      assert Progress.checked(switching, :agrees, served(), @now) == [
               switched: true,
               agreed: 1,
               disagreed: 0,
               not_agreed: 0,
               next_check_at: DateTime.add(@now, 3600)
             ]

      assert Progress.checked(switching, :disagrees, served(), @now) ==
               [state: :waiting_for_dns, disagreed: 1, next_check_at: DateTime.add(@now, 120)]

      assert Progress.checked(switching, :unknown, served(), @now) ==
               [not_agreed: 2, next_check_at: DateTime.add(@now, 240)]
    end

    test "loses an active one after two checks in a row disagree, and not after one" do
      active = mapping(state: :active, switched: true)
      once = Progress.checked(active, :disagrees, served(), @now)

      twice =
        Progress.checked(%{active | disagreed: 1, not_agreed: 1}, :disagrees, served(), @now)

      assert once[:state] == :active
      assert twice[:state] == :lost
      assert twice[:next_check_at] == DateTime.add(@now, 3600)
    end

    test "keeps a row of disagreements through one unknown check" do
      active = mapping(state: :active, switched: true, disagreed: 1, not_agreed: 1)
      unknown = Progress.checked(active, :unknown, served(), @now)

      assert unknown[:state] == :active
      assert unknown[:disagreed] == 1

      again = struct!(active, Keyword.take(unknown, [:agreed, :disagreed, :not_agreed]))
      assert Progress.checked(again, :disagrees, served(), @now)[:state] == :lost
    end

    test "loses one after six checks in a row that do not agree" do
      five = mapping(state: :switching, switched: true, not_agreed: 4)
      six = mapping(state: :switching, switched: true, not_agreed: 5)

      assert Progress.checked(five, :unknown, served(), @now)[:state] == :switching
      assert Progress.checked(six, :unknown, served(), @now)[:state] == :lost
    end

    test "checks an active mapping of another entry, never switched, and loses it" do
      other = mapping(state: :active, switched: false, disagreed: 1, not_agreed: 1)

      assert Progress.checked(other, :disagrees, served(), @now)[:state] == :lost
      assert Progress.checked(other, :agrees, served(), @now)[:state] == :active
    end

    test "keeps checking a removal, and loses one whose DNS stops agreeing" do
      rollback =
        mapping(
          state: :switching,
          switched: false,
          removal: :rollback,
          disagreed: 1,
          not_agreed: 1
        )

      changes = Progress.checked(rollback, :disagrees, served(), @now)

      assert changes[:state] == :lost
      refute Keyword.has_key?(changes, :switched)
      assert Progress.accepted(struct!(rollback, changes)) == :canonical
    end

    test "keeps a lost one being removed Lost, whatever its checks say" do
      lost = mapping(state: :lost, switched: true, agreed: 1, removal: :canonical)
      mark = [spec_domain(%{"switched" => true})]
      ready = served([report(%{"ready" => "True"})], mark)

      changes = Progress.checked(lost, :agrees, ready, @now)

      assert changes[:state] == :lost
      assert Progress.accepted(struct!(lost, changes)) == :canonical
    end

    test "makes a lost one Switching again while the mark it carries has not rolled out" do
      lost = mapping(state: :lost, switched: true, agreed: 1)
      certificate = %{"ready" => "True"}
      unmarked = served([report(certificate)], [spec_domain(%{"switched" => false})])
      marked = served([report(certificate)], [spec_domain(%{"switched" => true})])

      assert Progress.checked(lost, :agrees, unmarked, @now)[:state] == :switching
      assert Progress.checked(lost, :agrees, marked, @now)[:state] == :active
    end

    test "makes a lost one Active after two checks that agree, its certificate ready" do
      lost = mapping(state: :lost, switched: true, agreed: 1)
      mark = [spec_domain(%{"switched" => true})]
      ready = served([report(%{"ready" => "True", "notAfter" => "2027-02-01T00:00:00Z"})], mark)
      expired = served([report(%{"ready" => "True", "notAfter" => "2026-11-01T00:00:00Z"})], mark)

      assert Progress.checked(lost, :agrees, ready, @now)[:state] == :active
      assert Progress.checked(lost, :agrees, expired, @now)[:state] == :lost
      assert Progress.checked(%{lost | agreed: 0}, :agrees, ready, @now)[:state] == :lost
    end
  end

  describe "accepted/1" do
    test "returns to the domain alone once Active, to both while it moves, else to neither" do
      assert Progress.accepted(nil) == :canonical
      assert Progress.accepted(mapping(state: :issuing)) == :canonical
      assert Progress.accepted(mapping(state: :switching)) == :canonical
      assert Progress.accepted(mapping(state: :switching, switched: true)) == :both
      assert Progress.accepted(mapping(state: :active, switched: true)) == :mapped
      assert Progress.accepted(mapping(state: :lost, switched: true)) == :canonical
      assert Progress.accepted(mapping(state: :failed)) == :canonical
    end

    test "keeps both while a removal rolls back one that was in use, and never starts on one" do
      rollback = mapping(state: :active, switched: false, removal: :rollback)
      canonical = mapping(state: :switching, switched: true, removal: :canonical)
      lost = mapping(state: :lost, switched: true, removal: :canonical)

      assert Progress.accepted(rollback) == :both
      assert Progress.accepted(canonical) == :both
      assert Progress.accepted(lost) == :canonical
    end
  end
end
