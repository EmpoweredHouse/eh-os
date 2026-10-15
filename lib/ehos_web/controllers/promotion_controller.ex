defmodule EhosWeb.PromotionController do
  @moduledoc """
  An application's candidates and their promotions to production through EHOS's API (D-105), for a
  caller `EhosWeb.Plugs.APIAuth` has authenticated, by the same functions as the console's
  (`Ehos.Promotions`):

  - `GET /api/v1/applications/:name/promotions` lists its candidates, each with the addresses of
    its public entries, the production environments, its promotions, newest first, and whether four
    eyes holds. For a holder of `ehos.application.deploy`, `ehos.application.register` or
    `ehos.release.approve` in the application; 403, recorded as `promotion.read`, otherwise;
  - `POST /api/v1/applications/:name/promotions` with `{"candidate": <deployment id>,
    "environment": <production environment>}` asks for a promotion: 201;
  - `POST /api/v1/promotions/:id/approve` approves it, which decides production's deployment and
    writes its objects: 200, with the deployment;
  - `POST /api/v1/promotions/:id/refuse` with `{"reason": …}` refuses it: 200;
  - `POST /api/v1/promotions/:id/withdraw` withdraws it: 200.

  | Status | When |
  | --- | --- |
  | 403 | The caller does not hold what the decision needs there (`needs` says which), or is not a person |
  | 404 | No such application, environment, candidate or promotion |
  | 409 | `not_a_candidate`, `not_production`, `would_be_refused` (with `refusals`), `not_requested`, `candidate_gone`, `self_approval`, `requester_cannot_deploy`, `changed`, or a refusal of production's deployment as `POST /api/v1/deployments` names it (`conflict` for one it does not name) |
  | 422 | `invalid`: a parameter is missing, a refusal's reason is not text of 1 to 1024 characters, or the candidate's manifest is refused, with its reasons |
  | 503 | `secrets_unavailable`: the secret store did not answer, and the manifest declares secrets |

  A refusal answers `{"error", "message"}`, `docs/refusals.md`'s code and its sentence; every
  refusal but a 404 and a 422 for a missing parameter is in the audit record.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4, refuse: 5]

  alias Ehos.Promotions

  @doc false
  def index(conn, %{"name" => name}) do
    case Promotions.overview(conn.assigns.current_scope, name) do
      {:ok, overview} -> json(conn, overview(overview))
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc false
  def create(conn, %{"name" => name} = params) do
    with {:ok, candidate} <- given(params, "candidate"),
         {:ok, environment} <- given(params, "environment") do
      case Promotions.request(conn.assigns.current_scope, name, candidate, environment) do
        {:ok, promotion} ->
          conn |> put_status(:created) |> json(%{promotion: promotion(promotion)})

        {:error, reason} ->
          refused(conn, reason)
      end
    else
      {:error, field} -> missing(conn, field)
    end
  end

  @doc false
  def approve(conn, %{"id" => id}) do
    case Promotions.approve(conn.assigns.current_scope, id) do
      {:ok, promotion} ->
        json(conn, %{
          promotion: promotion(promotion),
          deployment: %{
            id: promotion.deployment.id,
            state: promotion.deployment.state,
            failure: promotion.deployment.failure
          }
        })

      {:error, reason} ->
        refused(conn, reason)
    end
  end

  @doc false
  def refuse(conn, %{"id" => id} = params) do
    case Promotions.refuse(conn.assigns.current_scope, id, params["reason"]) do
      {:ok, promotion} -> json(conn, %{promotion: promotion(promotion)})
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc false
  def withdraw(conn, %{"id" => id}) do
    case Promotions.withdraw(conn.assigns.current_scope, id) do
      {:ok, promotion} -> json(conn, %{promotion: promotion(promotion)})
      {:error, reason} -> refused(conn, reason)
    end
  end

  defp given(params, field) do
    case params[field] do
      value when is_binary(value) and value != "" -> {:ok, value}
      _missing -> {:error, field}
    end
  end

  defp missing(conn, field),
    do:
      refuse(conn, :unprocessable_entity, :invalid, "A promotion needs #{field}.", %{
        fields: %{field => ["is required"]}
      })

  defp overview(overview) do
    %{
      four_eyes: overview.four_eyes,
      candidates:
        for candidate <- overview.candidates do
          %{
            id: candidate.deployment.id,
            environment: candidate.environment.name,
            image: candidate.deployment.image,
            manifest_digest: candidate.deployment.manifest_digest,
            authority_digest: candidate.deployment.authority_digest,
            by: candidate.by,
            at: candidate.deployment.inserted_at,
            addresses: candidate.addresses
          }
        end,
      production: Enum.map(overview.production, & &1.name),
      promotions:
        for listed <- overview.promotions do
          listed.promotion
          |> promotion()
          |> Map.merge(%{
            environment: listed.promotion.environment.name,
            candidate_environment: listed.promotion.candidate.environment.name,
            requested_by: listed.requested_by,
            decided_by: listed.decided_by
          })
        end
    }
  end

  defp promotion(promotion) do
    Map.take(promotion, [
      :id,
      :state,
      :candidate_id,
      :image,
      :image_digest,
      :manifest_digest,
      :authority_digest,
      :in_force_digest,
      :reason,
      :four_eyes,
      :self_approved,
      :deployment_id,
      :decided_at,
      :inserted_at
    ])
  end

  defp refused(conn, :forbidden),
    do:
      refuse(
        conn,
        :forbidden,
        :forbidden,
        "#{Promotions.summary(:forbidden)}: requesting or withdrawing needs " <>
          "ehos.application.deploy in that production environment, approving or refusing " <>
          "ehos.release.approve there, and ehos.application.register too when the authority changes."
      )

  defp refused(conn, :not_found),
    do: refuse(conn, :not_found, :not_found, "#{capitalised(Promotions.summary(:not_found))}.")

  defp refused(conn, :invalid_reason),
    do:
      refuse(
        conn,
        :unprocessable_entity,
        :invalid,
        "#{capitalised(Promotions.summary(:invalid_reason))}.",
        %{
          fields: %{"reason" => ["is text of 1 to 1024 characters"]}
        }
      )

  defp refused(conn, :secrets_unavailable),
    do:
      refuse(
        conn,
        :service_unavailable,
        :secrets_unavailable,
        "#{capitalised(Promotions.summary(:secrets_unavailable))}. Try again."
      )

  defp refused(conn, {:would_be_refused, refusals}),
    do:
      refuse(
        conn,
        :conflict,
        :would_be_refused,
        "Production's deployment would be refused: #{Enum.join(refusals, "; ")}.",
        %{refusals: refusals}
      )

  defp refused(conn, reasons) when is_list(reasons),
    do:
      refuse(
        conn,
        :unprocessable_entity,
        :invalid,
        "The manifest is refused: #{Enum.join(reasons, "; ")}."
      )

  # Its own refusals, and one of production's deployment, as POST /api/v1/deployments names it.
  defp refused(conn, reason) when is_atom(reason),
    do: refuse(conn, :conflict, reason, "#{capitalised(Promotions.summary(reason))}.")

  defp refused(conn, reason),
    do: refuse(conn, :conflict, :conflict, "#{capitalised(Promotions.summary(reason))}.")

  defp capitalised(sentence),
    do: String.capitalize(String.first(sentence)) <> String.slice(sentence, 1..-1//1)
end
