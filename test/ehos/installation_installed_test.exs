defmodule Ehos.InstallationInstalledTest do
  # Which EHOS runs, from which commit, and since when it is installed: bin/migrate records a
  # version and commit once, when it first runs them, and the Installation page reads it back.
  # Changes the build's commit, which the whole suite reads.
  use Ehos.DataCase, async: false

  alias Ehos.Installation
  alias Ehos.Installation.Installed
  alias Ehos.Release

  @moduletag :capture_log

  setup do
    previous = Application.get_env(:ehos, :commit)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:ehos, :commit, previous),
        else: Application.delete_env(:ehos, :commit)
    end)
  end

  defp built_from(commit), do: Application.put_env(:ehos, :commit, commit)

  test "records each version and commit once, the first time it runs" do
    built_from("3f9c2a1")
    assert Installation.record_installed() == {:ok, :recorded}
    assert Installation.record_installed() == {:ok, :unchanged}

    built_from("9b1e4d0")
    assert Installation.record_installed() == {:ok, :recorded}

    # An old pod rescheduled while the upgrade rolls out, then a new one: neither records again.
    built_from("3f9c2a1")
    assert Installation.record_installed() == {:ok, :unchanged}
    built_from("9b1e4d0")
    assert Installation.record_installed() == {:ok, :unchanged}

    assert [
             %Installed{commit: "3f9c2a1", version: version},
             %Installed{commit: "9b1e4d0", version: version}
           ] = Repo.all(from i in Installed, order_by: i.installed_at)

    assert version == Ehos.Version.version()
  end

  test "records a build that does not say its commit" do
    Application.delete_env(:ehos, :commit)

    assert Installation.record_installed() == {:ok, :recorded}
    assert Installation.record_installed() == {:ok, :unchanged}
    assert [%Installed{commit: nil}] = Repo.all(Installed)
  end

  test "says when the EHOS that runs was installed, and nothing before it was recorded" do
    built_from("3f9c2a1")
    assert %{commit: "3f9c2a1", installed_at: nil} = Installation.ehos()

    assert Release.record_installed() == :ok
    assert %{version: version, installed_at: %DateTime{} = at} = Installation.ehos()
    assert version == Ehos.Version.version()

    # Another build, then this one again: it keeps when it was first installed.
    built_from("9b1e4d0")
    Installation.record_installed()
    built_from("3f9c2a1")
    Installation.record_installed()

    assert Installation.ehos().installed_at == at
  end

  test "the server's role may read what was installed, and not write it" do
    Repo.query!("SET LOCAL ROLE ehos_app")
    assert Repo.all(Installed) == []

    assert_raise Postgrex.Error, ~r/permission denied/, fn ->
      Repo.query!(
        "INSERT INTO installed_versions (id, version, installed_at) VALUES (gen_random_uuid(), '9.9.9', now())"
      )
    end
  end
end
