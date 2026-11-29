defmodule Ehos.Dev.EhosctlTest do
  # The release's downloads are Req.Test's: its SHA256SUMS and a binary that is not the pinned
  # build, since no test can make one whose SHA-256 is pinned. What is refused is.
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Ehos.Dev.Ehosctl

  @moduletag :tmp_dir

  @binary "not the pinned build"

  defp downloads do
    "/EmpoweredHouse/ehos-tools/releases/download/v#{Ehosctl.version()}"
  end

  defp github(opts \\ []) do
    test = self()
    sums = Keyword.get(opts, :sums, sha256(@binary) <> "  ehosctl_linux_x64\n")
    binary = Keyword.get(opts, :binary, @binary)
    binary_status = Keyword.get(opts, :binary_status, 200)
    sums_path = downloads() <> "/SHA256SUMS"
    binary_path = downloads() <> "/ehosctl_linux_x64"

    Req.Test.stub(__MODULE__, fn conn ->
      send(test, {:asked, conn.host, conn.request_path})
      send(test, {:authorization, Plug.Conn.get_req_header(conn, "authorization")})

      case conn.request_path do
        ^sums_path -> Plug.Conn.send_resp(conn, 200, sums)
        ^binary_path -> Plug.Conn.send_resp(conn, binary_status, binary)
        _other -> Plug.Conn.send_resp(conn, 404, "")
      end
    end)
  end

  # As GitHub answers: a redirect to the storage that keeps the file, at a signed address, which
  # sends the body in `chunks`.
  defp github_by_storage(chunks) do
    test = self()
    sums = sha256(Enum.join(chunks)) <> "  ehosctl_linux_x64\n"

    Req.Test.stub(__MODULE__, fn
      %{host: "github.com"} = conn ->
        name = conn.request_path |> Path.basename()

        conn
        |> Plug.Conn.put_resp_header("location", "https://storage.test/#{name}?sig=secret")
        |> Plug.Conn.send_resp(302, "")

      %{host: "storage.test", request_path: "/SHA256SUMS"} = conn ->
        Plug.Conn.send_resp(conn, 200, sums)

      %{host: "storage.test"} = conn ->
        send(test, {:storage, conn.query_string})

        Enum.reduce(chunks, Plug.Conn.send_chunked(conn, 200), fn chunk, conn ->
          {:ok, conn} = Plug.Conn.chunk(conn, chunk)
          conn
        end)
    end)
  end

  defp binary(dir, asset \\ "ehosctl_linux_x64"),
    do: Ehosctl.binary(dir, asset: asset, plug: {Req.Test, __MODULE__})

  defp pinned_binary(dir) do
    Ehosctl.binary(dir,
      asset: "ehosctl_linux_x64",
      pinned: sha256(@binary) <> "  ehosctl_linux_x64\n",
      plug: {Req.Test, __MODULE__}
    )
  end

  defp sha256(bytes), do: :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)

  test "downloads the binary and SHA256SUMS from the release's page on GitHub", %{tmp_dir: dir} do
    github()

    assert pinned_binary(dir) == {:ok, Path.join(dir, "ehosctl")}
    assert File.read!(Path.join(dir, "ehosctl")) == @binary

    sums_path = downloads() <> "/SHA256SUMS"
    binary_path = downloads() <> "/ehosctl_linux_x64"
    assert_received {:asked, "github.com", ^sums_path}
    assert_received {:asked, "github.com", ^binary_path}
    assert_received {:authorization, []}
    assert_received {:authorization, []}
  end

  test "follows GitHub's redirect to the storage, keeping its signed address out of the log, " <>
         "and joins the chunks it sends",
       %{tmp_dir: dir} do
    chunks = ["not the ", "pinned ", "build"]
    github_by_storage(chunks)
    # Req logs a redirect at :debug; this process logs at that level, whatever the configuration.
    Logger.put_process_level(self(), :debug)

    log =
      capture_log([level: :debug], fn ->
        assert Ehosctl.binary(dir,
                 asset: "ehosctl_linux_x64",
                 pinned: sha256(Enum.join(chunks)) <> "  ehosctl_linux_x64\n",
                 plug: {Req.Test, __MODULE__}
               ) == {:ok, Path.join(dir, "ehosctl")}
      end)

    assert File.read!(Path.join(dir, "ehosctl")) == Enum.join(chunks)
    assert_received {:storage, "sig=secret"}
    refute log =~ "sig="
  end

  test "stops reading chunks once they pass the size of a binary", %{tmp_dir: dir} do
    chunk = :binary.copy("x", 40 * 1024 * 1024)
    github_by_storage([chunk, chunk, chunk])

    assert binary(dir) ==
             {:error,
              "ehosctl_linux_x64 of v#{Ehosctl.version()} is larger than a binary of ehosctl"}
  end

  test "refuses a build other than the one pinned, though SHA256SUMS names it, and writes nothing",
       %{tmp_dir: dir} do
    github()
    assert {:error, message} = binary(dir)

    assert message =~
             "ehosctl_linux_x64 of v#{Ehosctl.version()} is not the build Ehos.Dev.Ehosctl pins"

    refute File.exists?(Path.join(dir, "ehosctl"))
  end

  test "refuses a binary SHA256SUMS does not name", %{tmp_dir: dir} do
    github(sums: String.duplicate("0", 64) <> "  ehosctl_linux_x64\n")
    assert {:error, message} = binary(dir)
    assert message =~ "is not the one SHA256SUMS names"
  end

  test "refuses a platform it pins nothing for, before asking GitHub", %{tmp_dir: dir} do
    assert {:error, message} = binary(dir, "ehosctl_plan9_x64")
    assert message =~ "pins no SHA-256 for ehosctl_plan9_x64"
    refute_received {:asked, _host, _path}
  end

  test "stops reading a download larger than a binary", %{tmp_dir: dir} do
    github(binary: :binary.copy("x", 100 * 1024 * 1024 + 1))

    assert binary(dir) ==
             {:error,
              "ehosctl_linux_x64 of v#{Ehosctl.version()} is larger than a binary of ehosctl"}

    refute File.exists?(Path.join(dir, "ehosctl"))
  end

  test "says when the release has no such file", %{tmp_dir: dir} do
    Req.Test.stub(__MODULE__, &Plug.Conn.send_resp(&1, 404, ""))

    assert binary(dir) ==
             {:error,
              "EmpoweredHouse/ehos-tools's release v#{Ehosctl.version()} has no SHA256SUMS to " <>
                "download"}
  end

  test "says what GitHub answered when it refuses a download", %{tmp_dir: dir} do
    github(binary_status: 403)

    assert binary(dir) ==
             {:error, "ehosctl_linux_x64 of v#{Ehosctl.version()}: GitHub answered 403"}
  end

  test "runs again a binary downloaded before whose SHA-256 is pinned, asking GitHub nothing", %{
    tmp_dir: dir
  } do
    File.write!(Path.join(dir, "ehosctl"), @binary)
    pinned = sha256(@binary) <> "  ehosctl_linux_x64\n"

    assert Ehosctl.binary(dir, asset: "ehosctl_linux_x64", pinned: pinned) ==
             {:ok, Path.join(dir, "ehosctl")}

    refute_received {:asked, _host, _path}
  end

  # #867's review: the binary is kept in _build, which CI restores from a cache; a link there is
  # not run, even to the pinned build, since what it points to can change after the check.
  test "keeps no link at the binary's path, even to the pinned build", %{tmp_dir: dir} do
    github()
    elsewhere = Path.join(dir, "elsewhere")
    File.write!(elsewhere, @binary)
    File.ln_s!(elsewhere, Path.join(dir, "ehosctl"))

    assert pinned_binary(dir) == {:ok, Path.join(dir, "ehosctl")}
    binary_path = downloads() <> "/ehosctl_linux_x64"
    assert_received {:asked, "github.com", ^binary_path}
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
             Ehosctl.binary(dir,
               asset: "ehosctl_linux_x64",
               pinned: sha256(File.read!(path)) <> "  ehosctl_linux_x64\n",
               plug: {Req.Test, __MODULE__}
             )

    assert message =~ "is not the one SHA256SUMS names"
    binary_path = downloads() <> "/ehosctl_linux_x64"
    assert_received {:asked, "github.com", ^binary_path}
  end

  test "replaces a binary that is not the pinned one with the download, writing through no link",
       %{tmp_dir: dir} do
    github()
    elsewhere = Path.join(dir, "elsewhere")
    File.write!(elsewhere, "someone else's")
    File.ln_s!(elsewhere, Path.join(dir, "ehosctl"))

    assert {:ok, path} = pinned_binary(dir)
    assert File.read!(path) == @binary
    assert File.read!(elsewhere) == "someone else's"
    assert {:ok, %File.Stat{type: :regular, mode: mode}} = File.lstat(path)
    assert Bitwise.band(mode, 0o777) == 0o700
  end
end
