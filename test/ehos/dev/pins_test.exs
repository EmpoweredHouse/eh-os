defmodule Ehos.Dev.PinsTest do
  # D-92: eh-os installs with the ehos_platform it pins. EHOS_PLATFORM_PATH points a checkout at
  # an unreleased one for a while; the lock it writes then must not be the one committed.
  use ExUnit.Case, async: true

  alias Mix.Dep.Lock

  test "mix.lock pins ehos_platform from ehos-tools by the commit mix.exs names" do
    lock = Lock.read()

    assert {:git, "https://github.com/EmpoweredHouse/ehos-tools.git", commit, opts} =
             Map.fetch!(lock, :ehos_platform)

    assert commit =~ ~r/\A[0-9a-f]{40}\z/
    assert opts[:sparse] == "packages/ehos_platform"
    assert File.read!("mix.exs") =~ ~s(ref: "#{commit}")
  end
end
