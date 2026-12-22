defmodule Ehos.Builds.ReadingTest do
  # D-146 (#1045): an application's builds are read by whoever may read its promotions: its refs,
  # as GitHub's token named them, to filter by; and one build, with its manifest, to deploy.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Builds
  alias Ehos.Builds.Build

  @moduletag evidence: "D-146"

  setup do
    person = person_fixture()
    bind_role(person, "ehos.administrator")
    name = "reading#{System.unique_integer([:positive])}"
    version = submit_manifest!(person, rename_manifest(manifest_fixture(), name))
    application = Ehos.Applications.get_application_by_name(name)

    %{
      scope: Scope.for_person(person),
      person: person,
      name: name,
      application: application,
      version: version
    }
  end

  defp build!(c, ref, registered_at, attrs \\ %{}) do
    token =
      if ref,
        do: %{
          ref: ref,
          repository_id: 7,
          repository: "acme/office",
          run_id: System.unique_integer([:positive]),
          run_attempt: 1
        },
        else: %{}

    Repo.insert!(
      struct(
        Build,
        Map.merge(
          %{
            application_id: c.application.id,
            image: "ghcr.io/acme/office@sha256:" <> String.duplicate("a", 64),
            image_digest: "sha256:" <> String.duplicate("a", 64),
            manifest: "{\"kept\": true}",
            manifest_digest: "sha256:" <> String.duplicate("b", 64),
            bundle_digest: String.duplicate("c", 64),
            registered_by_id: c.person.id,
            registered_at: registered_at
          },
          Map.merge(token, attrs)
        )
      )
    )
  end

  defp at(minutes), do: DateTime.add(~U[2026-10-27 09:00:00.000000Z], minutes, :minute)

  test "gives the refs GitHub's token named, the newest built first, and none a person stated",
       c do
    build!(c, "refs/heads/main", at(1))
    build!(c, "refs/pull/7/merge", at(2))
    build!(c, "refs/heads/main", at(3))
    build!(c, nil, at(4), %{stated: %{"ref" => "refs/heads/stated"}})

    assert Builds.refs(c.scope, c.name) == {:ok, ["refs/heads/main", "refs/pull/7/merge"]}
  end

  test "gives at most 50 refs", c do
    for n <- 1..51, do: build!(c, "refs/pull/#{n}/merge", at(n))

    assert {:ok, refs} = Builds.refs(c.scope, c.name)
    assert length(refs) == 50
    assert hd(refs) == "refs/pull/51/merge"
  end

  # #2779: the newest build of a branch is found past the pull requests' builds registered after it.
  test "lists builds that are not of a pull request, where asked, the newest first", c do
    main = build!(c, "refs/heads/main", at(1))
    stated = build!(c, nil, at(2), %{stated: %{"ref" => "refs/heads/stated"}})
    for n <- 3..8, do: build!(c, "refs/pull/#{n}/merge", at(n))

    assert {:ok, builds} = Builds.list(c.scope, c.name, pull_requests: false, limit: 5)
    assert Enum.map(builds, & &1.id) == [stated.id, main.id]
  end

  test "lists builds without the commits their runs stated, where asked", c do
    stated = %{"title" => "Rooms", "commits" => [%{"sha" => String.duplicate("d", 40)}]}
    build!(c, "refs/pull/7/merge", at(1), %{stated: stated})

    assert {:ok, [%Build{stated: ^stated}]} = Builds.list(c.scope, c.name)

    assert {:ok, [%Build{stated: %{"title" => "Rooms"} = shown}]} =
             Builds.list(c.scope, c.name, commits: false)

    assert shown == %{"title" => "Rooms"}
  end

  test "gives a build with its manifest, of its own application alone", c do
    build = build!(c, "refs/heads/main", at(1))

    assert {:ok, %Build{manifest: "{\"kept\": true}"} = got} =
             Builds.get(c.scope, c.name, build.id)

    assert got.id == build.id
    assert got.registered_by_person.id == c.person.id

    _other = submit_manifest!(c.person, rename_manifest(manifest_fixture(), "#{c.name}x"))
    assert Builds.get(c.scope, "#{c.name}x", build.id) == {:error, :not_found}
    assert Builds.get(c.scope, c.name, "not-an-id") == {:error, :not_found}
    assert Builds.get(c.scope, "nobody", build.id) == {:error, :not_found}
  end

  test "is refused to someone who may not read the application's promotions, and recorded", c do
    build = build!(c, "refs/heads/main", at(1))
    stranger = Scope.for_person(person_fixture())

    refute Builds.readable?(stranger, c.application)
    assert Builds.readable?(c.scope, c.application)
    assert Builds.refs(stranger, c.name) == {:error, :forbidden}
    assert Builds.get(stranger, c.name, build.id) == {:error, :forbidden}

    assert [%Event{outcome: :refused}] =
             Repo.all(from e in Event, where: e.action == "build.read")
  end

  # D-145: a reader looping on what they may not read is refused, unrecorded past the bound.
  test "records at most 60 refused reads a minute of one principal", c do
    stranger = person_fixture()

    for _n <- 1..60,
        do: Ehos.RateLimitImpl.hit("build.read_refused:principal:#{stranger.id}", 60_000, 60, 1)

    assert Builds.list(Scope.for_person(stranger), c.name) == {:error, :forbidden}
    refute Repo.exists?(from e in Event, where: e.action == "build.read")
  end
end
