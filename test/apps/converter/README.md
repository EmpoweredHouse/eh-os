# converter

A utility service for EHOS's cluster tests
([D-175](../../../docs/adr/0175-a-utility-service-is-an-application-with-no-contract-deployed-to-environments-as-any-other-and-another-application-reaches-it-only-once-the-service-s-side-agrees.md)):
one Python file, with no Elixir and no library of EHOS. `POST /convert` on port 8080 returns the
body in upper case. `GET /ready` and `GET /live` on port 8081 answer 200. Its `ehos.yaml` names one
host outside the installation, `example.com` on port 443, so an application that calls it needs
the agreement of both sides.

`test/cluster/utility_service_test.exs` builds the image, pushes it to the local cluster's
registry, and deploys and promotes it from the manifest that `ehos.yaml` gives.
