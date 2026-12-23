defmodule Ehos.ClusterCaseTest do
  # Ehos.ClusterCase's own logic, which needs no cluster: the cluster tests are excluded by default.
  use ExUnit.Case, async: true

  alias Ehos.ClusterCase
  alias Ehos.Operator.Binding
  alias Ehos.Operator.Nats.Nkey

  describe "what request/2 sends again" do
    test "retries a read after a gateway error or a failed connection" do
      for method <- [:get, :head],
          result <- [
            %Req.Response{status: 502},
            %Req.Response{status: 503},
            %Req.Response{status: 504},
            %Req.TransportError{reason: :econnrefused},
            %Req.TransportError{reason: :timeout},
            %Req.TransportError{reason: :closed}
          ] do
        assert ClusterCase.retry?(Req.new(method: method), result),
               inspect({method, result})
      end
    end

    test "never retries a certificate that does not verify, nor an answer EHOS gave" do
      for result <- [
            %Req.TransportError{reason: {:tls_alert, {:unknown_ca, ~c"unknown ca"}}},
            %Req.Response{status: 200},
            %Req.Response{status: 500}
          ] do
        refute ClusterCase.retry?(Req.new(method: :get), result), inspect(result)
      end
    end

    @tag evidence: "#836"
    test "retries a request that changes something only when nothing was sent" do
      for method <- [:post, :put, :patch, :delete] do
        assert ClusterCase.retry?(
                 Req.new(method: method),
                 %Req.TransportError{reason: :econnrefused}
               )

        # EHOS may have acted on these: the ingress answered for it, or the answer never came.
        for result <- [
              %Req.Response{status: 502},
              %Req.Response{status: 503},
              %Req.Response{status: 504},
              %Req.TransportError{reason: :timeout},
              %Req.TransportError{reason: :closed}
            ] do
          refute ClusterCase.retry?(Req.new(method: method), result),
                 inspect({method, result})
        end
      end
    end
  end

  describe "what pod_ip!/2 fails with (#1349)" do
    test "names each pod's phase, address and deletion, and never its spec" do
      pods = %{
        "items" => [
          %{
            "metadata" => %{"name" => "governance-1"},
            "spec" => %{"containers" => [%{"env" => [%{"name" => "TOKEN", "value" => "s3cret"}]}]},
            "status" => %{"phase" => "Pending"}
          },
          %{
            "metadata" => %{
              "name" => "governance-0",
              "deletionTimestamp" => "2026-11-10T10:00:00Z"
            },
            "status" => %{"phase" => "Running", "podIP" => "10.42.0.7"}
          }
        ]
      }

      assert ClusterCase.no_running_pod(
               ["get", "pods"],
               {Jason.encode!(pods), "a warning", 0}
             ) == """
             no running pod with an address within 90 s: kubectl get pods exited 0
             pods:
             governance-1: phase "Pending", address nil, deleting since nil
             governance-0: phase "Running", address "10.42.0.7", deleting since "2026-11-10T10:00:00Z"
             stderr:
             a warning\
             """
    end

    test "says there was no pod when the selector matched none" do
      assert ClusterCase.no_running_pod(["get", "pods"], {~s({"items": []}), "", 0}) == """
             no running pod with an address within 90 s: kubectl get pods exited 0
             pods:
             (none)
             stderr:
             """
    end

    test "says only what kubectl printed to stderr when it failed" do
      assert ClusterCase.no_running_pod(["get", "pod", "p"], {"", "NotFound", 1}) == """
             no running pod with an address within 90 s: kubectl get pod p exited 1
             pods:
             (none)
             stderr:
             NotFound\
             """
    end
  end

  describe "which address pod_ip!/2 takes (#1349)" do
    test "takes the first pod that is running, not being deleted, with an IPv4 address" do
      pods = %{
        "items" => [
          %{"metadata" => %{}, "status" => %{"phase" => "Pending"}},
          %{
            "metadata" => %{"deletionTimestamp" => "2026-11-10T10:00:00Z"},
            "status" => %{"phase" => "Running", "podIP" => "10.42.0.6"}
          },
          %{"metadata" => %{}, "status" => %{"phase" => "Running", "podIP" => "fd00::7"}},
          %{"metadata" => %{}, "status" => %{"phase" => "Running", "podIP" => "10.42.0.7"}}
        ]
      }

      assert ClusterCase.running_ip({Jason.encode!(pods), "a warning", 0}) == "10.42.0.7"
    end

    test "takes the address of the one pod that named_pod_ip!/2 asks for" do
      pod = %{"metadata" => %{}, "status" => %{"phase" => "Running", "podIP" => "10.42.0.8"}}

      assert ClusterCase.running_ip({Jason.encode!(pod), "", 0}) == "10.42.0.8"
    end

    test "asks again when kubectl failed or printed no JSON" do
      assert ClusterCase.running_ip({"", "NotFound", 1}) == nil
      assert ClusterCase.running_ip({"", "", 0}) == nil
      assert ClusterCase.running_ip({"not json", "", 0}) == nil
    end
  end

  describe "what a wait for a deployment reads and says (#2797)" do
    test "reads a row's names, state and a failure that holds the separator and lines" do
      assert ClusterCase.deployment_row("isolation|ledger|failed|Ready: no | yes\nagain\n", "d") ==
               {:ok, "failed", "Ready: no | yes\nagain", {"isolation", "ledger"}}

      assert ClusterCase.deployment_row("production|ledger|active|\n", "d") ==
               {:ok, "active", "", {"production", "ledger"}}
    end

    test "says there is no deployment when psql printed no row" do
      assert ClusterCase.deployment_row("\n", "d1") == {:unread, "no deployment d1"}
    end

    test "keeps the pods it read last when a later read finds none or fails" do
      one = {{"ehos-env-isolation", "pod/ledger-1"}, "ledger-1"}

      assert ClusterCase.kept_pods([], {:pods, [one]}) == [one]
      assert ClusterCase.kept_pods([one], :none) == [one]
      assert ClusterCase.kept_pods([one], {:unread, "timed out"}) == [one]
      assert ClusterCase.kept_pods([], {:unread, "timed out"}) == [{:unread, "timed out"}]
      assert ClusterCase.kept_pods([], :none) == []
    end

    test "keeps a pod another read did not find, after the ones read now, four at most" do
      pod = fn name -> {{"ehos-env-isolation", "pod/" <> name}, name} end
      again = {{"ehos-env-isolation", "pod/ledger-1"}, "ledger-1 again"}

      assert ClusterCase.kept_pods([pod.("ledger-1"), pod.("ledger-2")], {:pods, [again]}) ==
               [again, pod.("ledger-2")]

      assert ClusterCase.kept_pods([{:unread, "timed out"}], {:pods, [pod.("ledger-1")]}) ==
               [pod.("ledger-1")]

      kept = Enum.map(~w(a b c d), pod)

      assert ClusterCase.kept_pods(kept, {:pods, [pod.("e")]}) == Enum.map(~w(e a b c), pod)
    end

    test "prints the kept pods' text, or nothing when it kept none" do
      assert ClusterCase.pods_text([{{"n", "pod/a"}, "a"}, {:unread, "timed out"}]) ==
               "a\ntimed out"

      assert ClusterCase.pods_text([]) == nil
    end

    test "first reads the pods 30 s after the wait starts, on a clock below zero too" do
      assert ClusterCase.pods_schedule(-576_460_752) == {-576_460_722, []}
    end

    test "reads the pods once a read is due, and then every 30 s" do
      start = -576_460_752
      one = {{"ehos-env-isolation", "pod/ledger-1"}, "ledger-1"}
      read = fn -> {:pods, [one]} end

      assert ClusterCase.pods_after(start, {start + 30, []}, read) == {start + 30, []}
      assert ClusterCase.pods_after(start + 30, {start + 30, []}, read) == {start + 60, [one]}

      assert ClusterCase.pods_after(start + 35, {start + 60, [one]}, fn -> :none end) ==
               {start + 60, [one]}
    end

    test "leaves out a log line too long to print, whole, and keeps the others" do
      long = String.duplicate("a", 8193)

      assert ClusterCase.long_lines_out("start\n#{long}\nwhy it stopped\n") ==
               "start\n[a line of 8193 bytes]\nwhy it stopped\n"

      assert ClusterCase.long_lines_out(String.duplicate("b", 8192)) ==
               String.duplicate("b", 8192)
    end

    test "fails with the last look and the pods it kept, each credential cut out" do
      last = {:ok, "failed", "ProgressDeadlineExceeded", {"isolation", "ledger"}}
      pods = ~s(ehos-env-isolation/pod/ledger-1\n{"msg":"connect","password":"KQ ZX"})

      assert ClusterCase.not_reached("d1", "active", 600, last, pods) == """
             d1 was not active within 600 s; last look: {:ok, "failed", "ProgressDeadlineExceeded"}
             Its application's pods, as last seen while the wait went on:
             ehos-env-isolation/pod/ledger-1
             {"msg":"connect","password":"[password]"}\
             """
    end

    test "says no pod was seen, and why the last look was unread" do
      assert ClusterCase.not_reached("d1", "active", 60, {:unread, "no primary (1): x"}, nil) ==
               """
               d1 was not active within 60 s; last look: {:unread, "no primary (1): x"}
               Its application's pods: none was seen while the wait went on.\
               """
    end
  end

  describe "what a script that fails says of the pods that were not ready (#2797)" do
    test "finds the pods not ready, the one made last first, and not one deleted or finished" do
      pods = %{
        "items" => [
          pod("ledger-1", "09:00", [%{"type" => "Ready", "status" => "False"}]),
          pod("ledger-2", "09:10", [%{"type" => "Ready", "status" => "True"}]),
          pod("ledger-3", "09:20", []),
          put_in(pod("ledger-4", "09:30", []), ["metadata", "deletionTimestamp"], "10:00"),
          put_in(pod("ledger-5", "09:40", []), ["status", "phase"], "Failed"),
          put_in(pod("ledger-6", "09:50", []), ["status", "phase"], "Succeeded")
        ]
      }

      assert ClusterCase.unready(Jason.encode!(pods)) == [
               {"ehos-env-isolation", "pod/ledger-3"},
               {"ehos-env-isolation", "pod/ledger-1"}
             ]
    end

    test "finds none when kubectl printed no JSON" do
      assert ClusterCase.unready("error: timed out") == []
    end

    test "fails with the script's message and the pods it kept, each credential cut out" do
      assert ClusterCase.eval_failed("the candidate is failed", ~s(log "password":"KQ ZX")) == """
             the candidate is failed
             The applications' pods that were not ready, as last seen while the script ran:
             log "password":"[password]"\
             """
    end

    test "fails with the script's message alone when no pod was seen" do
      assert ClusterCase.eval_failed("the candidate is failed", nil) == "the candidate is failed"

      assert ClusterCase.eval_failed(~s(failed: password: "KQ ZX"), nil) ==
               ~s(failed: password: "[password]")
    end
  end

  describe "what a failure message prints (#2228)" do
    test "cuts out a NATS seed of each kind, a JWT and a SCRAM verifier, and keeps the rest" do
      seeds = for kind <- [:operator, :account, :user], do: Nkey.new(kind)
      jwt = "eyJ0eXAiOiJKV1QiLCJhbGciOiJlZDI1NTE5LW5rZXkifQ.eyJzdWIiOiJVQUJDIn0.c2lnbmF0dXJl"
      verifier = "SCRAM-SHA-256$4096:c2FsdA==$c3RvcmVk:c2VydmVy"

      crash =
        "** (FunctionClauseError) no function clause matching in JetStream.as_account/4\n" <>
          "    # 3\n    #{inspect(Enum.at(seeds, 1))}\n" <>
          "keys: #{inspect(seeds)}, jwt: #{jwt}, verifier: #{verifier}"

      redacted = ClusterCase.redacted(crash)

      for secret <- [jwt, verifier | seeds], do: refute(redacted =~ secret)
      assert redacted =~ "no function clause matching in JetStream.as_account/4"

      assert redacted =~
               ~s(keys: ["[seed]", "[seed]", "[seed]"], jwt: [jwt], verifier: [verifier])
    end

    test "cuts out a whole JWT whose part reads as a seed, and a URL's password" do
      seed = Nkey.new(:account)
      jwt = "eyJ0eXAiOiJKV1QifQ.eyJzdWIiOiJV-#{seed}x.c2ln-#{seed}"
      url = "ecto://ledger:s3cr%2Ft@shared-rw.ehos-data:5432/apps"
      json = ~s({"url":"https://api:443/x","by":"a@b"})

      redacted =
        ClusterCase.redacted("token #{jwt}, #{url}, redis://:pw@cache, #{json}, after #{seed}")

      assert redacted ==
               "token [jwt], ecto://ledger:[password]@shared-rw.ehos-data:5432/apps, " <>
                 ~s(redis://:[password]@cache, {"url":"https://api:443/x","by":"a@b"}, after [seed])
    end

    test "cuts out a password given as a keyword, in JSON, as a parameter or in an inspected URI" do
      uri = URI.parse("ecto://ledger:p@ss@shared-rw:5432/apps")

      text =
        ~s(password: "p\\"w", {"password":"pw2"}, host=db password=pw3 user=x, ) <>
          inspect(uri)

      redacted = ClusterCase.redacted(text)

      for secret <- ["p\\\"w", "pw2", "pw3", "p@ss"], do: refute(redacted =~ secret)
      assert redacted =~ ~s(password: "[password]", {"password":"[password]"})
      assert redacted =~ "host=db password=[password] user=x"
      assert redacted =~ ~s(userinfo: "[password]")
      assert redacted =~ ~s(authority: "ledger:[password]@shared-rw:5432")
    end

    test "cuts out a password that a JSON log line holds, its quotes escaped" do
      crash = %{"password" => "c2VjcmV0", "user" => "app"}
      line = Jason.encode!(%{"message" => "#{inspect(crash)} password: \"abc\" left"})

      redacted = ClusterCase.redacted(line)

      for secret <- ["c2VjcmV0", "abc"], do: refute(redacted =~ secret)

      assert redacted ==
               ~S({"message":"%{\"password\" => \"[password]\", \"user\" => \"app\"} ) <>
                 ~S(password: \"[password]\" left"})
    end

    test "cuts out a password with a quote, or in an inspected URI, from a JSON log line" do
      text =
        inspect(%{"password" => ~s(zq"xj)}) <>
          " " <>
          inspect(URI.parse("postgres://u:sekrit@h/d")) <>
          " " <>
          inspect(URI.parse("postgres://u:se/krit@h/d")) <> ~s( PGPASSWORD="pg pw" x)

      redacted = ClusterCase.redacted(Jason.encode!(%{"message" => text}))

      for secret <- ["xj", "sekrit", "se/krit", ~S(:se\"), "pg pw"],
          do: refute(redacted =~ secret)

      assert redacted =~ ~S(PGPASSWORD=[password] x)
      assert redacted =~ ~S(%{\"password\" => \"[password]\"})
      assert redacted =~ ~S(authority: \"u:[password]@h\")
      assert redacted =~ ~S(authority: \"u:[password]\")
    end

    test "cuts out a password from a JSON log line that another JSON log line holds" do
      text =
        inspect(%{"password" => ~s(zq"xj), "user" => "app"}) <>
          " " <>
          inspect(URI.parse("postgres://u:sekrit@h/d")) <>
          " " <>
          inspect(URI.parse("postgres://u:se/krit@h/d")) <> ~s( PGPASSWORD="pg pw" x)

      inner = Jason.encode!(%{"message" => text})
      redacted = ClusterCase.redacted(Jason.encode!(%{"message" => inner}))

      for secret <- ["xj", "sekrit", "se/krit", "pg pw"], do: refute(redacted =~ secret)
      assert redacted =~ ~S(\\\"password\\\" => \\\"[password]\\\", \\\"user\\\" => \\\"app\\\")
      assert redacted =~ ~S(authority: \\\"u:[password]@h\\\")
      assert redacted =~ ~S(authority: \\\"u:[password]\\\")
      assert redacted =~ ~S(PGPASSWORD=[password] x)
    end

    test "cuts out a password inspected as a charlist or a binary, plain or in a JSON log line" do
      text =
        inspect([password: ~c"chars", user: "app"], charlists: :as_charlists) <>
          " " <> inspect(%{"password" => <<255, 1, 2>>, "user" => "app"})

      for line <- [text, Jason.encode!(%{"message" => text})] do
        redacted = ClusterCase.redacted(line)

        for secret <- ["chars", "255, 1, 2"], do: refute(redacted =~ secret)
        assert redacted =~ "user"
        assert redacted =~ "app"
      end
    end

    test "cuts out a password the operator makes, printed alone, and keeps a name of its length" do
      password = Binding.new_password()
      name = String.duplicate("ehos-env-a", 4) <> "abc"

      redacted =
        ClusterCase.redacted(
          "** (FunctionClauseError) no function clause matching in found/6\n" <>
            "    # 1\n    #{inspect(password)}\n    # 2\n    #{inspect(name)}"
        )

      refute redacted =~ password
      assert redacted =~ ~s("[password]")
      assert redacted =~ name

      line = Jason.encode!(%{"message" => "found:\n#{password}\tleft"})
      assert ClusterCase.redacted(line) == ~S({"message":"found:\n[password]\tleft"})
    end

    test "cuts out a conninfo's password that ends in a backslash, escaped, and keeps what follows" do
      for depth <- 1..3 do
        line =
          Enum.reduce(1..depth, ~s(PGPASSWORD="pw\\\\" psql -h h), fn _depth, text ->
            Jason.encode!(%{"message" => text})
          end)

        redacted = ClusterCase.redacted(line)

        refute redacted =~ "pw", "depth #{depth}"
        assert redacted =~ "PGPASSWORD=[password] psql -h h", "depth #{depth}"
      end
    end

    test "cuts out an unquoted conninfo's password that holds a backslash" do
      assert ClusterCase.redacted(~S(PGPASSWORD=\topsecret psql password=ab\cd x)) ==
               "PGPASSWORD=[password] psql password=[password] x"

      line = Jason.encode!(%{"message" => ~s(dsn: "host=h password=pw1" and [::1]:5432)})

      assert ClusterCase.redacted(line) ==
               ~S({"message":"dsn: \"host=h password=[password]\" and [::1]:5432"})

      assert ClusterCase.redacted("password=ab\\cd\\ psql password=\\ x password=q\\") ==
               "password=[password] psql password=[password] x password=[password]"

      ipv6 = ~s(authority: "[::1]:5432")
      assert ClusterCase.redacted(ipv6) == ipv6

      user = inspect(URI.parse("postgres://u[1]:KQ@h:5432/db"))
      assert ClusterCase.redacted(user) =~ ~s(authority: "u[1]:[password]@h:5432")
      assert ClusterCase.redacted(~S(authority: "h:pw\\")) == ~s(authority: "h:[password]")
      assert ClusterCase.redacted(~s(authority: "[u]:KQ/x")) == ~s(authority: "[u]:[password]")
      assert ClusterCase.redacted(~s(authority: "[2001:db8::1]:5432")) =~ "[2001:db8::1]:5432"
    end

    test "cuts out an authority's password that holds a quote or a backslash, plain or escaped" do
      authority = fn value -> "authority: " <> inspect(value) end
      text = authority.(~S(u:KQ"\ZX@h:1)) <> ", " <> authority.(~S(u:KQ"\ZX/x@h:1))

      for depth <- 0..2 do
        line =
          Enum.reduce(1..depth//1, text, fn _depth, text ->
            Jason.encode!(%{"message" => text})
          end)

        redacted = ClusterCase.redacted(line)

        refute redacted =~ ~r/KQ|ZX/, "depth #{depth}"
        assert redacted =~ ":[password]@h:1", "depth #{depth}"
      end
    end

    test "cuts out an authority's or a conninfo's password from a value of megabytes" do
      long = "authority: \"u:KQ" <> String.duplicate("j", 6_000_000) <> "@h:1\""

      assert ClusterCase.redacted(long) == ~s(authority: "u:[password]@h:1")

      conninfo = "password=KQ" <> String.duplicate("\\x", 2_500_000) <> " x"
      assert ClusterCase.redacted(conninfo) == "password=[password] x"
    end

    test "cuts out a binary password alone and keeps a line after a `<<` left open" do
      text = "password: <<1, 2, 255>> ok\npassword: <<1, 2\nreason: timeout>> tail"

      assert ClusterCase.redacted(text) ==
               "password: [password] ok\npassword: <<1, 2\nreason: timeout>> tail"

      wrapped = inspect(%{password: :binary.copy(<<255>>, 32)}, pretty: true, width: 40)
      line = Jason.encode!(%{"message" => wrapped})

      assert ClusterCase.redacted(line) == ~S({"message":"%{\n  password: [password]\n}"})
    end

    test "cuts out a password with a URL's reserved characters from Ecto's message about the URL" do
      for {url, password} <- [
            {"ecto://u:p@ss@h:1/d", "p@ss"},
            {"ecto://u:p/w@h:1/d", "p/w"},
            {"ecto://u:p#w@h:1/d", "p#w"}
          ] do
        message = Exception.message(Ecto.InvalidURLError.exception(url: url, message: "invalid"))
        message = message <> " " <> inspect(URI.parse(url))
        redacted = ClusterCase.redacted(message)

        refute redacted =~ password
        refute redacted =~ ~s(:p")
        assert redacted =~ "ecto://u:[password]@h:1/d"
      end
    end

    test "cuts out a password in an inspected map and a quoted conninfo, and keeps a port" do
      text =
        ~s(%{"password" => "pw4"} password='a b' password=ab,cd PGPASSWORD="sec1" ) <>
          inspect(URI.parse("ecto://h:5432/d"))

      redacted = ClusterCase.redacted(text)

      for secret <- ["pw4", "a b", "ab,cd", "sec1"], do: refute(redacted =~ secret)
      assert redacted =~ ~s(authority: "h:5432")
    end

    test "cuts out a secret key base, and a password or a key as a Secret's data holds it" do
      password = Binding.new_password()
      key = 64 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
      path = "/home/runner/work/EmpoweredHouse/eh-os/test/support/cluster_case"
      digest = "sha256:" <> String.duplicate("0f", 32)

      text =
        "SECRET_KEY_BASE=#{key} data: #{Base.encode64(password)}, X=#{Base.encode64(key)} " <>
          "#{path} #{digest}"

      assert ClusterCase.redacted(text) ==
               "SECRET_KEY_BASE=[password] data: [password], X=[password] #{path} #{digest}"
    end

    test "cuts out a password after an escaped `\\b` or `\\f`, or a terminal's colour" do
      password = Binding.new_password()
      text = ~S(\b) <> password <> ~S( \f) <> password <> " \e[0m" <> password

      assert ClusterCase.redacted(text) == ~S(\b[password] \f[password] ) <> "\e[0m[password]"
      assert ClusterCase.redacted(inspect(text)) == inspect(ClusterCase.redacted(text))

      assert ClusterCase.redacted(Jason.encode!(%{"m" => "\e[1;31m" <> password})) ==
               Jason.encode!(%{"m" => "\e[1;31m[password]"})

      assert ClusterCase.redacted("\e[38;5;196m" <> password) == "\e[38;5;196m[password]"
    end

    test "cuts out a keyword in Erlang's form, in single quotes, or under another name" do
      text =
        ~s({password,"KQ"} {password,<<"ZX">>} password: 'KQ' passwd=KQ client_secret: "ZX" ) <>
          ~s(token=KQ "access_token":"ZX" secret_key_base: "KQ" password: [1, 200, 3] ) <>
          ~s(secretName: "ehos-role-x" tokenReviews)

      assert ClusterCase.redacted(text) ==
               ~s({password,"[password]"} {password,<<"[password]">>} password: '[password]' ) <>
                 ~s(passwd=[password] client_secret: "[password]" token=[password] ) <>
                 ~s("access_token":"[password]" secret_key_base: "[password]" ) <>
                 ~s(password: [password] secretName: "ehos-role-x" tokenReviews)

      json = ~s({"metadata":{"kind":"Secret","path":"/x.ex"},"secret":{"name":"ehos-tls"}})
      assert ClusterCase.redacted(json) == json

      names =
        ~s({"managingRoleSecret":"db-role","serverTLSSecret":"pg-tls","secret":"ehos-tls"} ) <>
          inspect(%{managing_role_secret: "db-role"})

      assert ClusterCase.redacted(names) == names

      tuples = ~s({:password, "KQ"} {client_secret,"ZX"} {"token", "KQ"} "password" => 'ZX')

      for text <- [~s({"token", "KQ"} {"password", [1, 2]}), ~S(password: 'a\'KQ' x)] do
        assert ClusterCase.redacted(Jason.encode!(%{"m" => text})) ==
                 Jason.encode!(%{"m" => ClusterCase.redacted(text)})
      end

      assert ClusterCase.redacted(tuples) ==
               ~s({:password, "[password]"} {client_secret,"[password]"} ) <>
                 ~s({"token", "[password]"} "password" => '[password]')
    end

    test "cuts out a conninfo's password to the next space, also left open in a JSON line" do
      assert ClusterCase.redacted("password=&KQ;ZX x") == "password=[password] x"
      assert ClusterCase.redacted(~s(password="KQ ZX\nnext)) == "password=[password]\nnext"
      assert ClusterCase.redacted(~s(password="KQ\nZX" x)) == ~s(password=[password] x)

      assert ClusterCase.redacted(Jason.encode!(%{"message" => ~s(password="KQ ZX)})) ==
               ~s({"message":"password=[password]"})
    end

    test "cuts out a single-quoted conninfo's password with an escaped quote, plain or in JSON" do
      text = ~S(password='a\'KQ' x)

      assert ClusterCase.redacted(text) == "password=[password] x"

      assert ClusterCase.redacted(Jason.encode!(%{"m" => text})) ==
               Jason.encode!(%{"m" => "password=[password] x"})
    end
  end

  defp pod(name, made_at, conditions),
    do: %{
      "metadata" => %{
        "name" => name,
        "namespace" => "ehos-env-isolation",
        "creationTimestamp" => "2026-12-23T#{made_at}:00Z"
      },
      "status" => %{"phase" => "Running", "conditions" => conditions}
    }
end
