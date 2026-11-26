defmodule Ehos.Dev.EhosctlTest do
  # GitHub's API is Req.Test's: a release of ehos-tools, its SHA256SUMS and a binary that is not
  # the pinned build, since no test can make one whose SHA-256 is pinned. What is refused is.
  use ExUnit.Case, async: true

  alias Ehos.Dev.Ehosctl

  @moduletag :tmp_dir

  @api "https://api.github.com/repos/EmpoweredHouse/ehos-tools"
  @binary "not the pinned build"

  defp github(opts \\ []) do
    test = self()
    sums = Keyword.get(opts, :sums, sha256(@binary) <> "  ehosctl_linux_x64\n")
    binary_url = Keyword.get(opts, :binary_url, @api <> "/releases/assets/2")
    size = Keyword.get(opts, :size, byte_size(@binary))
    binary_status = Keyword.get(opts, :binary_status, 200)

    Req.Test.stub(__MODULE__, fn conn ->
      send(test, {:asked, conn.request_path, Plug.Conn.get_req_header(conn, "authorization")})

      case conn.request_path do
        "/repos/EmpoweredHouse/ehos-tools/releases/tags/v" <> _version ->
          Req.Test.json(conn, %{
            "assets" => [
              %{"name" => "SHA256SUMS", "size" => 300, "url" => @api <> "/releases/assets/1"},
              %{"name" => "ehosctl_linux_x64", "size" => size, "url" => binary_url}
            ]
          })

        "/repos/EmpoweredHouse/ehos-tools/releases/assets/1" ->
          Plug.Conn.send_resp(conn, 200, sums)

        "/repos/EmpoweredHouse/ehos-tools/releases/assets/2" ->
          Plug.Conn.send_resp(conn, binary_status, @binary)

        _other ->
          Plug.Conn.send_resp(conn, 404, "")
      end
    end)
  end

  defp binary(dir, asset \\ "ehosctl_linux_x64", token \\ "a-token"),
    do: Ehosctl.binary(dir, token, asset: asset, req_options: [plug: {Req.Test, __MODULE__}])

  defp sha256(bytes), do: :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)

  test "refuses a build other than the one pinned, though SHA256SUMS names it, and writes nothing",
       %{tmp_dir: dir} do
    github()
    assert {:error, message} = binary(dir)

    assert message =~
             "ehosctl_linux_x64 of v#{Ehosctl.version()} is not the build Ehos.Dev.Ehosctl pins"

    refute File.exists?(Path.join(dir, "ehosctl"))

    assert_received {:asked, "/repos/EmpoweredHouse/ehos-tools/releases/assets/2",
                     ["Bearer a-token"]}
  end

  test "refuses a binary SHA256SUMS does not name", %{tmp_dir: dir} do
    github(sums: String.duplicate("0", 64) <> "  ehosctl_linux_x64\n")
    assert {:error, message} = binary(dir)
    assert message =~ "is not the one SHA256SUMS names"
  end

  test "refuses a platform it pins nothing for, before asking GitHub", %{tmp_dir: dir} do
    assert {:error, message} = binary(dir, "ehosctl_plan9_x64")
    assert message =~ "pins no SHA-256 for ehosctl_plan9_x64"
    refute_received {:asked, _path, _token}
  end

  test "sends the token to GitHub's API alone, and downloads nothing far too large", %{
    tmp_dir: dir
  } do
    github(binary_url: "https://elsewhere.example/ehosctl")
    assert {:error, message} = binary(dir)
    assert message =~ "has no ehosctl_linux_x64 to download"
    refute_received {:asked, "/ehosctl", _token}

    github(size: 500 * 1024 * 1024)
    assert {:error, message} = binary(dir)
    assert message =~ "has no ehosctl_linux_x64 to download"
  end

  test "says when the release is not there", %{tmp_dir: dir} do
    Req.Test.stub(__MODULE__, &Plug.Conn.send_resp(&1, 404, ""))
    assert {:error, message} = binary(dir)
    assert message =~ "release v#{Ehosctl.version()} was not found: GitHub answered 404"
  end

  test "says to set a token when GitHub answers that its limit is reached", %{tmp_dir: dir} do
    Req.Test.stub(__MODULE__, &Plug.Conn.send_resp(&1, 403, ""))
    assert {:error, message} = binary(dir, "ehosctl_linux_x64", nil)
    assert message =~ "GitHub answered 403"
    assert message =~ "Set EHOSCTL_RELEASE_TOKEN to a GitHub token"
  end

  test "says to set a token when the limit is reached at the binary's download", %{tmp_dir: dir} do
    github(binary_status: 403)
    assert {:error, message} = binary(dir, "ehosctl_linux_x64", nil)
    assert message =~ "ehosctl_linux_x64 of v#{Ehosctl.version()}: GitHub, or the storage"
    assert message =~ "answered 403"
    assert message =~ "set EHOSCTL_RELEASE_TOKEN to a GitHub token"
  end

  test "says a download refused with a token is the storage's or GitHub's, not the token's", %{
    tmp_dir: dir
  } do
    github(binary_status: 403)

    assert binary(dir) ==
             {:error,
              "ehosctl_linux_x64 of v#{Ehosctl.version()}: GitHub, or the storage it sends " <>
                "the file from, answered 403"}
  end

  test "refuses a token with a character a GitHub token does not have, without it and unsent", %{
    tmp_dir: dir
  } do
    github()

    for token <- ["gho_a\ngho_b", "gho_a\u00a0b", "gho_é"] do
      assert {:error, message} = binary(dir, "ehosctl_linux_x64", token)
      assert message =~ "EHOSCTL_RELEASE_TOKEN holds a character a GitHub token does not have"
      refute message =~ "gho_"
    end

    refute_received {:asked, _path, _token}
  end

  test "says a token GitHub refuses is worse than none", %{tmp_dir: dir} do
    Req.Test.stub(__MODULE__, &Plug.Conn.send_resp(&1, 401, ""))
    assert {:error, message} = binary(dir, "ehosctl_linux_x64", "an-expired-token")
    assert message =~ "GitHub refused EHOSCTL_RELEASE_TOKEN"
    assert message =~ "unset EHOSCTL_RELEASE_TOKEN"
  end

  test "sends a token of spaces alone as none", %{tmp_dir: dir} do
    github()
    assert pinned_binary(dir, " \n") == {:ok, Path.join(dir, "ehosctl")}
    assert_received {:asked, "/repos/EmpoweredHouse/ehos-tools/releases/assets/2", []}
  end

  test "runs again a binary downloaded before whose SHA-256 is pinned, asking GitHub nothing", %{
    tmp_dir: dir
  } do
    File.write!(Path.join(dir, "ehosctl"), @binary)
    pinned = sha256(@binary) <> "  ehosctl_linux_x64\n"

    assert Ehosctl.binary(dir, "", asset: "ehosctl_linux_x64", pinned: pinned) ==
             {:ok, Path.join(dir, "ehosctl")}

    refute_received {:asked, _path, _token}
  end

  # #867's review: the binary is kept in _build, which CI restores from a cache; a link there is
  # not run, even to the pinned build, since what it points to can change after the check.
  test "keeps no link at the binary's path, even to the pinned build", %{tmp_dir: dir} do
    github()
    elsewhere = Path.join(dir, "elsewhere")
    File.write!(elsewhere, @binary)
    File.ln_s!(elsewhere, Path.join(dir, "ehosctl"))

    assert pinned_binary(dir) == {:ok, Path.join(dir, "ehosctl")}
    assert_received {:asked, "/repos/EmpoweredHouse/ehos-tools/releases/assets/2", []}
    assert {:ok, %File.Stat{type: :regular}} = File.lstat(Path.join(dir, "ehosctl"))
  end

  test "reads no file at the binary's path larger than a binary", %{tmp_dir: dir} do
    path = Path.join(dir, "ehosctl")
    # Sparse: its size is past the bound, and nothing is written.
    {:ok, file} = :file.open(path, [:write, :raw])
    {:ok, _position} = :file.position(file, 100 * 1024 * 1024 + 1)
    :ok = :file.truncate(file)
    :ok = :file.close(file)
    github(sums: sha256(File.read!(path)) <> "  ehosctl_linux_x64\n")

    assert {:error, message} =
             Ehosctl.binary(dir, nil,
               asset: "ehosctl_linux_x64",
               pinned: sha256(File.read!(path)) <> "  ehosctl_linux_x64\n",
               req_options: [plug: {Req.Test, __MODULE__}]
             )

    assert message =~ "is not the one SHA256SUMS names"
    assert_received {:asked, "/repos/EmpoweredHouse/ehos-tools/releases/assets/2", []}
  end

  test "replaces a binary that is not the pinned one with the download, writing through no link",
       %{tmp_dir: dir} do
    github()
    elsewhere = Path.join(dir, "elsewhere")
    File.write!(elsewhere, "someone else's")
    File.ln_s!(elsewhere, Path.join(dir, "ehosctl"))
    pinned = sha256(@binary) <> "  ehosctl_linux_x64\n"

    assert {:ok, path} =
             Ehosctl.binary(dir, "a-token",
               asset: "ehosctl_linux_x64",
               pinned: pinned,
               req_options: [plug: {Req.Test, __MODULE__}]
             )

    assert File.read!(path) == @binary
    assert File.read!(elsewhere) == "someone else's"
    assert {:ok, %File.Stat{type: :regular, mode: mode}} = File.lstat(path)
    assert Bitwise.band(mode, 0o777) == 0o700
  end

  test "without a token downloads with no authorization header", %{tmp_dir: dir} do
    github()

    for token <- [nil, ""] do
      assert pinned_binary(dir, token) == {:ok, Path.join(dir, "ehosctl")}
      File.rm!(Path.join(dir, "ehosctl"))

      assert_received {:asked, "/repos/EmpoweredHouse/ehos-tools/releases/tags/v" <> _version, []}
      assert_received {:asked, "/repos/EmpoweredHouse/ehos-tools/releases/assets/2", []}
    end
  end

  defp pinned_binary(dir, token \\ nil) do
    Ehosctl.binary(dir, token,
      asset: "ehosctl_linux_x64",
      pinned: sha256(@binary) <> "  ehosctl_linux_x64\n",
      req_options: [plug: {Req.Test, __MODULE__}]
    )
  end
end
