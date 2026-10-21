defmodule Ehos.ClusterCaseTest do
  # Ehos.ClusterCase's own logic, which needs no cluster: the cluster tests are excluded by default.
  use ExUnit.Case, async: true

  alias Ehos.ClusterCase

  describe "gateway_error?/2, what request/2 sends again" do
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
        assert ClusterCase.gateway_error?(Req.new(method: method), result),
               inspect({method, result})
      end
    end

    test "never retries a certificate that does not verify, nor an answer EHOS gave" do
      for result <- [
            %Req.TransportError{reason: {:tls_alert, {:unknown_ca, ~c"unknown ca"}}},
            %Req.Response{status: 200},
            %Req.Response{status: 500}
          ] do
        refute ClusterCase.gateway_error?(Req.new(method: :get), result), inspect(result)
      end
    end

    @tag evidence: "#836"
    test "retries a request that changes something only when nothing was sent" do
      for method <- [:post, :put, :patch, :delete] do
        assert ClusterCase.gateway_error?(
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
          refute ClusterCase.gateway_error?(Req.new(method: method), result),
                 inspect({method, result})
        end
      end
    end
  end
end
