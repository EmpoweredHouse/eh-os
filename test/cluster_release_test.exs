defmodule Ehos.ClusterReleaseTest do
  # Ehos.ClusterRelease's own logic, which needs no cluster: the cluster tests are excluded by default.
  use ExUnit.Case, async: true

  alias Ehos.ClusterRelease

  @call ~s(failed calling webhook "webhook.cert-manager.io": failed to call webhook: Post ) <>
          ~s("https://cert-manager-webhook.cert-manager.svc:443/validate?timeout=30s": )

  describe "which failed helm command runs once more (#2461)" do
    test "runs again after a webhook call whose connection was dropped or timed out" do
      for cause <- [
            "EOF",
            "unexpected EOF",
            "net/http: TLS handshake timeout",
            "http2: client connection lost",
            "context deadline exceeded",
            "net/http: request canceled (Client.Timeout exceeded while awaiting headers)",
            "dial tcp 10.43.244.98:443: i/o timeout",
            "read tcp 10.42.0.1:51234->10.42.0.9:10250: read: connection reset by peer"
          ] do
        assert ClusterRelease.webhook_dropped?("helm upgrade exited 1:\n... #{@call}#{cause}"),
               cause
      end
    end

    test "does not run again after a webhook refused the object, or after another failure" do
      for output <- [
            ~s(admission webhook "webhook.cert-manager.io" denied the request: spec.dnsNames: Required value),
            "#{@call}dial tcp 10.43.244.98:443: connect: connection refused",
            "Error: UPGRADE FAILED: context deadline exceeded"
          ] do
        refute ClusterRelease.webhook_dropped?(output), output
      end
    end
  end
end
