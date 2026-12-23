defmodule Ehos.Dev.OutsideDatabase do
  @moduledoc """
  Starts a PostgreSQL server beside the local cluster that stands for a cloud's (D-170), and lists
  it in the release as the database `outside`, so a developer of EHOS can try a database outside
  the installation on this machine.

  `start/1`, which `mix ehos.cluster outside-database` runs:

    1. makes a CA of its own and a server certificate for `#{"db.outside.test"}` under
       `_build/k3d/outside-database/`, once;
    2. starts PostgreSQL 16 in the container `ehos-outside-database` on the cluster's Docker
       network, at an address in the last /28 of that network, which holds no node; it takes
       connections over TLS alone, and its first start prepares it as the administrator's guide
       says: the managing role `ehos_manager`, the database `apps`, and the role `dba` for the
       administrator;
    3. gives pods the server's name through a CoreDNS rule;
    4. writes the managing role's Secret `outside-manager` in `ehos-data`;
    5. upgrades the release with the checkout's chart and the entry, which `deploy/1` then
       keeps (`Ehos.Dev.Cluster`'s values file, while the container is there);
    6. waits until the operator's check finds it fit, and sets its class to non-production with
       the release command, so an environment can be bound to it.

  Each step is safe to run again. The passwords and the CA are this machine's alone, in that
  directory; `Ehos.Dev.Cluster.down/1` deletes the container and the directory with the cluster.
  The CA is never one an installation uses, and no guide for an administrator names it.
  """

  alias Ehos.Dev.Cluster
  alias EhosPlatform.CommandRunnerImpl

  @dir "_build/k3d/outside-database"
  @container "ehos-outside-database"
  # Renovate keeps the digest, as for the cluster test's servers.
  @image "postgres:16.10-alpine@sha256:029660641a0cfc575b14f336ba448fb8a75fd595d42e1fa316b9fb4378742297"
  @host "db.outside.test"
  @domain "outside.test"
  @name "outside"
  @database "apps"
  @secret "outside-manager"
  @manager "ehos_manager"
  @administrator "dba"
  @coredns_key "ehos-outside-database.server"
  @coredns_rule "ehos.empowered.house/outside-database-rule"
  @namespace "ehos-system"

  @doc "The directory that holds the stand-in's CA, its passwords and its entry."
  @spec dir() :: Path.t()
  def dir, do: Ehos.Dev.path(@dir)

  @doc "The Docker container of the stand-in."
  @spec container() :: String.t()
  def container, do: @container

  @doc """
  The chart's values that list the stand-in, as `start/1` wrote them, or nil when it has not run.
  """
  @spec values(Path.t()) :: map() | nil
  # The path is this module's own under _build, or a test's, never input from a request.
  # sobelow_skip ["Traversal.FileModule"]
  def values(dir \\ dir()) do
    case File.read(Path.join(dir, "values.json")) do
      {:ok, json} -> Jason.decode!(json)
      {:error, :enoent} -> nil
    end
  end

  @doc """
  `values/1` while the container is there, or nil once Docker says it is not:
  `Ehos.Dev.Cluster.up/1` and `deploy/1` add them to their own, so a deploy keeps the entry, and a
  cluster made again does not list a server that is gone. Docker that cannot say is an error, so
  that no deploy drops the entry for a state it does not know.
  """
  @spec listed_values(module(), Path.t()) :: {:ok, map() | nil} | {:error, String.t()}
  def listed_values(runner, dir \\ dir()) do
    case state(runner) do
      {:ok, :absent} -> {:ok, nil}
      {:ok, _there} -> {:ok, values(dir)}
      {:error, _message} = error -> error
    end
  end

  # The container's state as Docker says it: running, stopped or absent; never absent for an
  # answer that is not Docker's "No such object".
  defp state(runner) do
    case runner.run("docker", [
           "inspect",
           "--type",
           "container",
           "--format",
           "{{.State.Running}}",
           @container
         ]) do
      {"true" <> _, 0} -> {:ok, :running}
      {"false" <> _, 0} -> {:ok, :stopped}
      {output, status} when is_integer(status) and status != 0 -> absent_or_failed(output, status)
      {:error, :not_found} -> {:error, "`docker` is not installed. Run `mix ehos.doctor`"}
      {output, 0} -> {:error, "`docker inspect` said what it should not: " <> output}
    end
  end

  defp absent_or_failed(output, status) do
    if output =~ ~r/no such (object|container)/i,
      do: {:ok, :absent},
      else: {:error, "`docker inspect` failed with exit status #{status}:\n" <> output}
  end

  @doc """
  Starts the stand-in and lists it in the release, as the module says.

  Options: `:runner`, `:config` and `:progress`, as for `Ehos.Dev.Cluster.up/1`; `:attempts`,
  how many times to ask whether the server takes connections and the check passed, 2 seconds
  apart (180 by default); `:dir`, in place of `dir/0`.
  """
  @spec start(keyword()) :: {:ok, String.t()} | {:error, EhosPlatform.Failure.message()}
  # The files are this module's own under _build, never input from a request.
  # sobelow_skip ["Traversal.FileModule"]
  def start(opts \\ []) do
    cluster =
      opts
      |> Keyword.get_lazy(:config, fn -> File.read!(Cluster.config_file()) end)
      |> Cluster.parse_config()

    runner = Keyword.get(opts, :runner, CommandRunnerImpl)
    progress = Keyword.get(opts, :progress, fn _event -> :ok end)
    # Past the 5 minutes after which the operator checks an unfit database again.
    attempts = Keyword.get(opts, :attempts, 180)
    dir = Keyword.get_lazy(opts, :dir, &dir/0)

    with :ok <- Cluster.require_cluster(opts),
         :ok <- File.mkdir_p(Path.join(dir, "init")),
         # No other user of this machine reads the keys, the passwords or the init in it.
         :ok <- File.chmod(dir, 0o700),
         :ok <- certificates(runner, progress, dir),
         {:ok, range, address} <- address(runner, cluster),
         # Passwords are made last before the server, after every step that can stop: a later
         # run never finds new passwords beside a server made with the old ones.
         {:ok, state} <- state(runner),
         {:ok, made} <- secrets(dir),
         :ok <- server(runner, progress, dir, cluster, address, state, made),
         :ok <- ready(runner, address, attempts, dir),
         :ok <- names(runner, progress, cluster, address),
         :ok <- secret(runner, progress, cluster, dir),
         :ok <- listed(runner, progress, cluster, dir, range),
         :ok <- fit(runner, progress, cluster, attempts),
         :ok <- classified(runner, progress, cluster) do
      {:ok,
       "The stand-in database #{@name} is fit, at #{@host}:5432/#{@database}, and serves " <>
         "non-production environments. Bind an environment to it on its page under Resources"}
    end
  end

  # Each made readable by its owner alone before anything is written to it. Answers the files it
  # made: a server that runs keeps the passwords it was made with, and one that is not made again
  # leaves none of them.
  # sobelow_skip ["Traversal.FileModule"]
  defp secrets(dir) do
    names = ["superuser.password", "manager.password", "dba.password"]

    # Pending before the first new password: a run that stops after it makes the server again.
    if Enum.any?(names, &missing?(Path.join(dir, &1))),
      do: File.write!(pending(dir), "")

    made =
      for name <- names, path = Path.join(dir, name), missing?(path) do
        written(path, 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false))
        path
      end

    {:ok, made}
  end

  # An empty file is one an earlier version's run stopped while it wrote: no password.
  # sobelow_skip ["Traversal.FileModule"]
  defp missing?(path) do
    case File.stat(path) do
      {:ok, %File.Stat{size: size}} -> size == 0
      {:error, _absent} -> true
    end
  end

  # Whole or not at all: written private beside it, then renamed over it.
  # sobelow_skip ["Traversal.FileModule"]
  defp written(path, content) do
    partial = path <> ".partial"
    File.touch!(partial)
    File.chmod!(partial, 0o600)
    File.write!(partial, content)
    File.rename!(partial, path)
  end

  # The init holds the passwords in clear; the server ran it, and a start of the same container
  # does not run it again.
  defp init_removed(:ok), do: :ok
  defp init_removed({:error, :enoent}), do: :ok
  defp init_removed({:error, reason}), do: {:error, "The init could not be deleted: #{reason}"}

  # A CA of the stand-in's own and the server's certificate for its name, made once.
  # sobelow_skip ["Traversal.FileModule"]
  defp certificates(runner, progress, dir) do
    path = &Path.join(dir, &1)

    if File.exists?(path.("server.crt")) do
      :ok
    else
      progress.({:step, "Making the stand-in's CA and its server certificate"})
      File.write!(path.("san.ext"), "subjectAltName=DNS:#{@host}\n")

      with :ok <-
             openssl(runner, ~w(ecparam -name prime256v1 -genkey -noout -out #{path.("ca.key")})),
           :ok <-
             openssl(
               runner,
               ~w(req -x509 -new -key #{path.("ca.key")} -subj /CN=ehos-outside-database-ca -days 3650 -out #{path.("ca.crt")})
             ),
           :ok <-
             openssl(
               runner,
               ~w(ecparam -name prime256v1 -genkey -noout -out #{path.("server.key")})
             ),
           :ok <-
             openssl(
               runner,
               ~w(req -new -key #{path.("server.key")} -subj /CN=#{@host} -out #{path.("server.csr")})
             ),
           :ok <-
             openssl(
               runner,
               ~w(x509 -req -in #{path.("server.csr")} -CA #{path.("ca.crt")} -CAkey #{path.("ca.key")}
                  -CAcreateserial -days 3650 -extfile #{path.("san.ext")} -out #{path.("server.crt")})
             ) do
        File.chmod!(path.("ca.key"), 0o600)
        # The container copies the key, as root, before PostgreSQL reads its own copy.
        File.chmod!(path.("server.key"), 0o600)
        File.chmod!(path.("server.crt"), 0o644)
      end
    end
  end

  defp openssl(runner, args), do: run(runner, "openssl", args)

  @doc """
  The last /28 of the cluster's Docker network, and the address in it the stand-in takes: k3d
  gives the nodes the network's first addresses, and the cluster test's stand-ins take the /28's
  first two.

      iex> Ehos.Dev.OutsideDatabase.range("172.18.0.0/16")
      {:ok, "172.18.255.240/28", "172.18.255.245"}
  """
  @spec range(String.t()) :: {:ok, String.t(), String.t()} | {:error, String.t()}
  def range(subnet) do
    with [address, prefix] <- String.split(subnet, "/"),
         {:ok, {a, b, c, d}} <- :inet.parse_ipv4strict_address(String.to_charlist(address)),
         {prefix, ""} when prefix in 8..28 <- Integer.parse(prefix) do
      base = Bitwise.bsl(a, 24) + Bitwise.bsl(b, 16) + Bitwise.bsl(c, 8) + d
      last = base + Bitwise.bsl(1, 32 - prefix) - 16
      {:ok, ip(last) <> "/28", ip(last + 5)}
    else
      _other ->
        {:error, "The cluster's Docker network has no IPv4 subnet that holds a /28: #{subnet}"}
    end
  end

  defp ip(n), do: Enum.map_join([24, 16, 8, 0], ".", &(n |> Bitwise.bsr(&1) |> Bitwise.band(255)))

  defp address(runner, cluster) do
    with {:ok, json} <- output(runner, "docker", ["network", "inspect", network(cluster)]),
         {:ok, [network | _]} <- Jason.decode(json),
         subnet when is_binary(subnet) <-
           network
           |> get_in(["IPAM", "Config"])
           |> List.wrap()
           |> Enum.map(& &1["Subnet"])
           |> Enum.find(&(is_binary(&1) and not String.contains?(&1, ":"))) do
      range(subnet)
    else
      {:error, message} when is_binary(message) -> {:error, message}
      _other -> {:error, "The cluster's Docker network #{network(cluster)} has no IPv4 subnet"}
    end
  end

  defp network(cluster), do: "k3d-" <> cluster.name

  # A server that takes connections over TLS alone. Its first start runs the init, which prepares
  # it with the statements of the administrator's guide.
  # sobelow_skip ["Traversal.FileModule"]
  defp server(runner, progress, dir, cluster, address, state, made) do
    # A server that a run began to make again, and whose server never took connections, is made
    # again whatever stopped that run: its container may hold other passwords, or no init.
    made? = made != [] or File.exists?(pending(dir))

    case state do
      # A server made with passwords this directory no longer has is made again.
      :running when not made? ->
        :ok

      # Stopped, as when Docker restarted: started again with its data.
      :stopped when not made? ->
        progress.({:step, "Starting #{@container} again"})
        run(runner, "docker", ["start", @container])

      _absent_or_made_again ->
        made(runner, progress, dir, cluster, address, made)
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp made(runner, progress, dir, cluster, address, made) do
    progress.({:step, "Starting PostgreSQL 16 as #{@container}, at #{address}"})
    File.write!(pending(dir), "")
    File.write!(Path.join(dir, "pg_hba.conf"), hba())
    File.write!(Path.join([dir, "init", "init.sql"]), init(dir))

    for file <- ["pg_hba.conf", "init/init.sql"],
        do: File.chmod!(Path.join(dir, file), 0o644)

    File.chmod!(Path.join(dir, "init"), 0o755)

    # The init holds the passwords in clear: a server that did not start leaves none of it, and
    # no container that `docker run` made and could not start, which a later run would start
    # with no init to prepare it.
    case run_server(runner, dir, cluster, address) do
      :ok ->
        :ok

      {:error, _message} = error ->
        cleared(runner, dir, made, error)
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  # Every failure is said once, the first one first: a container that stays can be started later
  # with no init, an init that stays holds the passwords, and passwords this run made for a server
  # it did not make would sit beside the old one at the next run.
  defp cleared(runner, dir, made, {:error, message}) do
    failures =
      for {:error, failure} <- [
            removed(runner),
            dir |> Path.join("init/init.sql") |> File.rm() |> init_removed()
            | Enum.map(made, &(&1 |> File.rm() |> init_removed()))
          ],
          do: failure

    {:error, [message | failures] |> Enum.uniq() |> Enum.join("\n")}
  end

  defp run_server(runner, dir, cluster, address) do
    with :ok <- removed(runner) do
      run(runner, "docker", [
        "run",
        "-d",
        "--name",
        @container,
        "--network",
        network(cluster),
        "--ip",
        address,
        "--env-file",
        env_file(dir),
        "-v",
        "#{Path.expand(dir)}:/stand-in:ro",
        "-v",
        "#{Path.expand(Path.join(dir, "init"))}:/docker-entrypoint-initdb.d:ro",
        @image,
        "sh",
        "-c",
        start_command()
      ])
    end
  end

  # The superuser's password reaches the container from a file, never an argument.
  # sobelow_skip ["Traversal.FileModule"]
  defp env_file(dir) do
    path = Path.join(dir, "superuser.env")
    File.touch!(path)
    File.chmod!(path, 0o600)
    File.write!(path, "POSTGRES_PASSWORD=" <> File.read!(Path.join(dir, "superuser.password")))
    path
  end

  # The directory is its owner's alone, so the container's root copies what PostgreSQL reads, as
  # its own user, out of it first.
  defp start_command do
    "cp /stand-in/server.key /stand-in/server.crt /stand-in/pg_hba.conf /var/lib/postgresql/ && " <>
      "chown postgres:postgres /var/lib/postgresql/server.key /var/lib/postgresql/server.crt " <>
      "/var/lib/postgresql/pg_hba.conf && " <>
      "chmod 600 /var/lib/postgresql/server.key && " <>
      "exec docker-entrypoint.sh postgres -c ssl=on " <>
      "-c ssl_cert_file=/var/lib/postgresql/server.crt " <>
      "-c ssl_key_file=/var/lib/postgresql/server.key " <>
      "-c hba_file=/var/lib/postgresql/pg_hba.conf"
  end

  defp hba do
    """
    local all all trust
    hostssl all all 0.0.0.0/0 scram-sha-256
    host all all 0.0.0.0/0 reject
    """
  end

  @doc false
  # The statements "Use a database outside the installation" in docs/INSTALLING.md gives, as the
  # server's superuser, with the stand-in's own passwords, which only this machine has.
  # sobelow_skip ["Traversal.FileModule"]
  @spec init(Path.t()) :: String.t()
  def init(dir) do
    password = &(dir |> Path.join(&1 <> ".password") |> File.read!() |> String.replace("'", "''"))

    """
    CREATE ROLE "#{@manager}" WITH LOGIN CREATEROLE NOCREATEDB CONNECTION LIMIT 10 PASSWORD '#{password.("manager")}';
    CREATE ROLE "#{@administrator}" WITH LOGIN PASSWORD '#{password.("dba")}';
    CREATE DATABASE "#{@database}";
    GRANT CREATE ON DATABASE "#{@database}" TO "#{@manager}";
    GRANT CONNECT ON DATABASE "#{@database}" TO "#{@manager}" WITH GRANT OPTION;
    GRANT CONNECT ON DATABASE "#{@database}" TO "#{@administrator}";
    REVOKE CONNECT, CREATE, TEMPORARY ON DATABASE "#{@database}" FROM PUBLIC;
    REVOKE CONNECT ON DATABASE "postgres" FROM PUBLIC;
    REVOKE CONNECT ON DATABASE "template1" FROM PUBLIC;
    """
  end

  # The init, with the passwords in clear, goes whether the server took connections or not; only
  # a server that took connections is no longer pending.
  # sobelow_skip ["Traversal.FileModule"]
  defp ready(runner, address, attempts, dir) do
    ready = ready(runner, address, attempts)
    removed = dir |> Path.join("init/init.sql") |> File.rm() |> init_removed()

    case {ready, removed} do
      {:ok, :ok} -> dir |> pending() |> File.rm() |> mark_removed(pending(dir))
      {:ok, error} -> error
      {error, :ok} -> error
      {{:error, first}, {:error, second}} -> {:error, first <> "\n" <> second}
    end
  end

  defp pending(dir), do: Path.join(dir, "pending")

  defp mark_removed(:ok, _path), do: :ok
  defp mark_removed({:error, :enoent}, _path), do: :ok

  defp mark_removed({:error, reason}, path),
    do: {:error, "The mark #{path} could not be deleted: #{reason}"}

  defp ready(runner, address, attempts) do
    await(attempts, "#{@container} did not take connections", fn ->
      match?(
        {_output, 0},
        runner.run("docker", ["exec", @container, "pg_isready", "-h", address, "-U", "postgres"])
      )
    end)
  end

  # CoreDNS answers the stand-in's name inside the cluster, as k3s imports *.server files.
  defp names(runner, progress, cluster, address) do
    progress.({:step, "Giving pods the name #{@host}"})
    block = "#{@domain}:53 {\n  hosts {\n    #{address} #{@host}\n  }\n}\n"
    patch = Jason.encode!(%{"data" => %{@coredns_key => block}})

    restart =
      Jason.encode!(%{
        "spec" => %{
          "template" => %{"metadata" => %{"annotations" => %{@coredns_rule => block_hash(block)}}}
        }
      })

    with :ok <-
           Cluster.kubectl(cluster, runner, [
             "-n",
             "kube-system",
             "patch",
             "configmap",
             "coredns-custom",
             "--type=merge",
             "-p",
             patch
           ]),
         :ok <-
           Cluster.kubectl(cluster, runner, [
             "-n",
             "kube-system",
             "patch",
             "deployment",
             "coredns",
             "--type=merge",
             "-p",
             restart
           ]) do
      Cluster.kubectl(cluster, runner, [
        "-n",
        "kube-system",
        "rollout",
        "status",
        "deployment/coredns",
        "--timeout=2m"
      ])
    end
  end

  defp block_hash(block), do: :sha256 |> :crypto.hash(block) |> Base.encode16(case: :lower)

  # The managing role's Secret, as the administrator's guide makes it, its password from a file.
  defp secret(runner, progress, cluster, dir) do
    progress.({:step, "Writing the managing role's Secret ehos-data/#{@secret}"})

    with :ok <-
           Cluster.kubectl(cluster, runner, [
             "-n",
             "ehos-data",
             "delete",
             "secret",
             @secret,
             "--ignore-not-found"
           ]) do
      Cluster.kubectl(cluster, runner, [
        "-n",
        "ehos-data",
        "create",
        "secret",
        "generic",
        @secret,
        "--type=kubernetes.io/basic-auth",
        "--from-literal=username=#{@manager}",
        "--from-file=password=#{Path.join(dir, "manager.password")}"
      ])
    end
  end

  @doc false
  # The chart's values that list the stand-in.
  @spec entry(String.t(), String.t()) :: map()
  def entry(ca, range) do
    %{
      "dataResources" => %{
        "external" => [
          %{
            "name" => @name,
            "version" => 16,
            "host" => @host,
            "port" => 5432,
            "database" => @database,
            "ca" => ca,
            "addressRanges" => [range],
            "managingRoleSecret" => @secret,
            "administratorRole" => @administrator
          }
        ]
      }
    }
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp listed(runner, progress, cluster, dir, range) do
    progress.({:step, "Listing #{@name} in the release"})
    values = Path.join(dir, "values.json")
    File.write!(values, Jason.encode!(entry(File.read!(Path.join(dir, "ca.crt")), range)))

    run(runner, "helm", [
      "--kube-context",
      Cluster.context(cluster),
      "-n",
      @namespace,
      "upgrade",
      "ehos",
      Ehos.Dev.path("deploy/charts/ehos"),
      "--reuse-values",
      "--wait",
      "--timeout",
      "10m",
      "-f",
      values
    ])
  end

  defp fit(runner, progress, cluster, attempts) do
    progress.({:step, "Waiting for the operator's check of #{@name}"})

    await(
      attempts,
      "The check of #{@name} did not pass: `kubectl -n #{@namespace} get ehosresource #{@name} -o yaml` says why",
      fn ->
        case runner.run("kubectl", [
               "--context",
               Cluster.context(cluster),
               "-n",
               @namespace,
               "get",
               "ehosresource",
               @name,
               "-o",
               "jsonpath={.status.conditions[?(@.type==\"Fit\")].status}"
             ]) do
          {"True" <> _, 0} -> true
          _other -> false
        end
      end
    )
  end

  # With the release command, as no person: `already_set` when an earlier run set it.
  defp classified(runner, progress, cluster) do
    progress.({:step, "Setting the class of #{@name} to non-production"})

    # The release does not start distribution, so the script starts the repository itself, as
    # Ehos.Release's commands do.
    script = """
    _loaded = Application.load(:ehos)

    {:ok, :ok, _apps} =
      Ecto.Migrator.with_repo(Ehos.Repo, fn repo ->
        # A new pool refuses a query no connection serves in about 4 seconds, as on a busy node.
        :ok = Ehos.Release.await(fn -> Ehos.HealthImpl.check("SELECT 1", 1_000, repo) end, 30, 2_000)
        resource = Ehos.Resources.get_resource_by_name("#{@name}")

        case Ehos.Resources.classify(Ehos.Accounts.Scope.release(), resource, :non_production) do
          {:ok, _classified} -> :ok
          {:error, :already_set} -> :ok
        end
      end)
    """

    run(runner, "kubectl", [
      "--context",
      Cluster.context(cluster),
      "-n",
      @namespace,
      "exec",
      "deployment/ehos-governance",
      "--container",
      "governance",
      "--",
      "/app/bin/ehos",
      "eval",
      script
    ])
  end

  @doc """
  Deletes the container, with its data's volume, as `Ehos.Dev.Cluster.down/1` does before it
  deletes the cluster, whose network the container is on. A container that is not there is
  deleted already.
  """
  @spec remove(module()) :: :ok | {:error, String.t()}
  def remove(runner), do: removed(runner)

  @doc "Deletes `dir`, once the cluster is deleted, so a cluster made again lists no stand-in."
  @spec forget(Path.t()) :: :ok | {:error, String.t()}
  # sobelow_skip ["Traversal.FileModule"]
  def forget(dir \\ dir()) do
    case File.rm_rf(dir) do
      {:ok, _deleted} -> :ok
      {:error, reason, path} -> {:error, "#{path} could not be deleted: #{reason}"}
    end
  end

  defp removed(runner) do
    case runner.run("docker", ["rm", "-f", "-v", @container]) do
      {_output, 0} -> :ok
      {"Error response from daemon: No such container" <> _, _status} -> :ok
      {:error, :not_found} -> {:error, "`docker` is not installed. Run `mix ehos.doctor`"}
      {output, status} -> {:error, "`docker rm` failed with exit status #{status}:\n" <> output}
    end
  end

  defp await(attempts, message, check) do
    cond do
      check.() -> :ok
      attempts <= 1 -> {:error, message}
      true -> retried(attempts, message, check)
    end
  end

  defp retried(attempts, message, check) do
    Process.sleep(2_000)
    await(attempts - 1, message, check)
  end

  defp output(runner, program, args) do
    case runner.run(program, args) do
      {output, 0} -> {:ok, output}
      {:error, :not_found} -> {:error, "`#{program}` is not installed. Run `mix ehos.doctor`"}
      {output, status} -> {:error, "`#{program}` failed with exit status #{status}:\n" <> output}
    end
  end

  defp run(runner, program, args) do
    with {:ok, _output} <- output(runner, program, args), do: :ok
  end
end
