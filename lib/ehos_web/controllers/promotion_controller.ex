defmodule EhosWeb.PromotionController do
  @moduledoc """
  Lists an application's candidates and asks for, reviews and decides their promotions to
  production through EHOS's API (D-105), for a
  caller `EhosWeb.Plugs.APIAuth` has authenticated, by the same functions as the console's
  (`Ehos.Promotions`):

  - `GET /api/v1/applications/:name/promotions` lists its candidates, each with the addresses of
    its public entries, the production environments, its promotions, newest first, and whether four
    eyes holds. For a holder of `ehos.application.deploy`, `ehos.application.register` or
    `ehos.release.approve` in the application; 403, recorded as `promotion.read`, otherwise;
  - `POST /api/v1/applications/:name/promotions` with `{"candidate": <deployment id>,
    "environment": <production environment>}` asks for a promotion: 201. Someone else's request
    waiting there is withdrawn only when `"replace"` names it; otherwise 409 `already_requested`,
    with the one waiting as `waiting`. The same person asking again for the same candidate
    gets the request already waiting. One that would stop publishing a name another application
    there subscribes to is refused, 409 `would_be_refused`, unless `"break"` gives a reason for
    breaking those readers on purpose;
  - `GET /api/v1/promotions` lists the promotions waiting for the caller's approval, as the
    console's Promotions page does (`Ehos.Promotions.waiting/1`);
  - `GET /api/v1/promotions/:id` is its review, as the console shows it before an approval
    (`Ehos.Promotions.review/3`): production's side, its version, the link to what the candidate
    changes there (`compare`) and the commits between (`changes`), the authority against
    it and its refusals, what the check
    of the readers there says (`readers_said`) and, for a break on purpose, the readers it breaks (`breaks`) and whether the caller may approve that
    (`breaks_held`), only to a caller who acts there; 403, recorded as `promotion.read`, to one who
    may read nothing of the application;
  - `POST /api/v1/promotions/:id/approve` approves it, which decides production's deployment and
    writes its objects: 200, with the deployment;
  - `POST /api/v1/promotions/:id/refuse` with `{"reason": …}` refuses it: 200;
  - `POST /api/v1/promotions/:id/withdraw` withdraws it: 200.

  | Status | When |
  | --- | --- |
  | 403 | The caller does not hold what the decision needs there (`needs` says which), or is not a person |
  | 404 | No such application, environment, candidate or promotion |
  | 409 | `not_a_candidate`, `not_production`, `already_requested` (with `waiting`), `would_be_refused` (with `refusals`), `not_requested`, `candidate_gone`, `self_approval`, `requester_cannot_deploy`, `readers_not_held`, `changed`, or a refusal of production's deployment as `POST /api/v1/deployments` names it (`conflict` for one it does not name) |
  | 422 | `invalid`: a parameter is missing, `replace` is not a promotion's id, a refusal's reason or `break` is not text of 1 to 1024 characters, or the candidate's manifest is refused, with its reasons; `image_not_allowed`: the candidate's image is outside the prefixes the installation runs images from |
  | 503 | `secrets_unavailable`: the secret store did not answer, and the manifest declares secrets |

  A refusal answers `{"error", "message"}`, `docs/refusals.md`'s code and its sentence; every
  refusal but a 404 and a 422 for a missing parameter is in the audit record.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4, refuse: 5]

  alias Ehos.Applications
  alias Ehos.Promotions

  @doc """
  `GET /api/v1/applications/:name/promotions`: the application's candidates and their promotions.
  """
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, %{"name" => name}) do
    case Promotions.overview(conn.assigns.current_scope, name) do
      {:ok, overview} -> json(conn, overview(overview))
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc "`GET /api/v1/promotions`: the promotions waiting for the caller's approval."
  @spec waiting(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def waiting(conn, _params) do
    waiting = Promotions.waiting(conn.assigns.current_scope)

    json(conn, %{
      promotions:
        for promotion <- waiting do
          promotion
          |> promotion()
          |> Map.merge(%{
            application: promotion.application.name,
            environment: promotion.environment.name,
            candidate_environment: promotion.candidate.environment.name
          })
        end
    })
  end

  @doc "`GET /api/v1/promotions/:id`: a promotion's review."
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"id" => id}) do
    case Promotions.review(conn.assigns.current_scope, id) do
      {:ok, review} -> json(conn, reviewed(review))
      {:error, reason} -> refused(conn, reason)
    end
  end

  # What the console's review shows, in JSON's terms; production's side only to those who act
  # there (`there`), as `Ehos.Promotions.review/3` gives it.
  defp reviewed(review) do
    promotion = review.promotion

    %{
      promotion:
        promotion
        |> promotion()
        |> Map.merge(%{
          application: promotion.application.name,
          environment: promotion.environment.name,
          candidate_environment: promotion.candidate.environment.name
        }),
      there: review.there?,
      four_eyes: review.four_eyes,
      self: review.self,
      may_approve: review.approve?,
      may_withdraw: review.withdraw?,
      approvable: review.approvable?,
      in_force: review.in_force,
      changed: review.changed,
      # D-146: GitHub's comparison of production's deployment with the candidate, or what is
      # missing to make it; production's side, as `in_force` is.
      compare: review.compare,
      # and the commits between, as the candidate's build stated them, or null.
      changes: review.changes,
      # D-146: the build the candidate was made from, or null.
      build: promotion.candidate.build_id,
      authority: review.authority,
      register: review.register,
      refusals: review.refusals,
      # D-132: what the check of the readers there says, and what a break on purpose breaks.
      readers_said: review.readers_said,
      breaks: review.breaks,
      breaks_held: review.breaks_held,
      requester_can_deploy: review.requester_can_deploy,
      candidate_active: review.candidate_active,
      # D-129: where the candidate came from, and where to try it while it runs (#765).
      source: promotion.candidate.source,
      addresses: review.addresses,
      diff: review.diff && Applications.json_diff(review.diff),
      # D-141: the added hosts that are the installation's mail relay.
      mail_relay: review.mail_relay,
      described: review.described,
      # D-175: a utility service's promotion that adds a host decides for its callers, and an
      # application that starts to ask for a utility service reaches its hosts.
      callers: review.callers,
      services_hosts: review.services_hosts,
      # D-175 (#1645): what the application is, so a utility service's review says what an approver
      # confirms for a program with no contract, and its callers there with their agreements.
      kind: promotion.application.kind,
      service_callers: review.service_callers,
      # D-214: each capability whose exposure to an AI assistant, confirmation or guidance the
      # candidate changes there, while it waits; null once it is decided.
      assistants: review.assistants,
      # what it opens that only an earlier deployment there, in force again if the newer ones
      # fail, hides, which the list does not show opened (#2246);
      assistants_opened_earlier: review.assistants_opened_earlier,
      # and whether the document in force there is no longer the one at the request (#2053).
      assistants_changed: review.assistants_changed,
      # D-EI: what the candidate lets out to EHOS's reader against production's export as it was
      # asked for, while it waits; null once it is decided.
      ei_export: review.ei_export
    }
  end

  @doc """
  `POST /api/v1/applications/:name/promotions`: asks for a promotion of a candidate to production.
  """
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, %{"name" => name} = params) do
    with {:ok, candidate} <- given(params, "candidate"),
         {:ok, environment} <- given(params, "environment"),
         {:ok, replace} <- replace(params) do
      requested(conn, name, candidate, environment, replace, params["break"])
    else
      {:error, field} -> missing(conn, field)
    end
  end

  defp requested(conn, name, candidate, environment, replace, break) do
    case Promotions.request(conn.assigns.current_scope, name, candidate, environment,
           replace: replace,
           break: break
         ) do
      {:ok, promotion} ->
        conn |> put_status(:created) |> json(%{promotion: promotion(promotion)})

      {:error, reason} ->
        refused(conn, reason)
    end
  end

  @doc "`POST /api/v1/promotions/:id/approve`: approves a promotion and deploys to production."
  @spec approve(Plug.Conn.t(), map()) :: Plug.Conn.t()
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

  @doc "`POST /api/v1/promotions/:id/refuse`: refuses a promotion, with a reason."
  @spec refuse(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def refuse(conn, %{"id" => id} = params) do
    case Promotions.refuse(conn.assigns.current_scope, id, params["reason"]) do
      {:ok, promotion} -> json(conn, %{promotion: promotion(promotion)})
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc "`POST /api/v1/promotions/:id/withdraw`: withdraws a promotion."
  @spec withdraw(Plug.Conn.t(), map()) :: Plug.Conn.t()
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

  # #649: the request someone else made there that this one replaces, by its id.
  defp replace(params) do
    case params["replace"] do
      nil -> {:ok, nil}
      given -> promotion_id(given)
    end
  end

  defp promotion_id(given) do
    with :error <- Ecto.UUID.cast(given), do: {:error, :replace}
  end

  defp missing(conn, :replace),
    do:
      refuse(conn, :unprocessable_entity, :invalid, "replace names a promotion by its id.", %{
        fields: %{"replace" => ["is not a promotion's id"]}
      })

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
            addresses: candidate.addresses,
            # D-129: where it came from; `source.kind` says who vouches for it.
            source: candidate.deployment.source,
            # D-146: the build it was made from, or null.
            build: candidate.deployment.build_id
          }
        end,
      production: Enum.map(overview.production, & &1.name),
      # #802: where the application is on its way to each production environment.
      way:
        Map.new(overview.production, fn environment ->
          {environment.name,
           Map.take(overview.way[environment.id], [:at, :in_production, :known])}
        end),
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
      :break_reason,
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
          "ehos.application.deploy in that production environment, and approving or refusing " <>
          "needs ehos.release.approve there. Approving needs ehos.application.register there " <>
          "too, for any of these: the promotion changes the authority, it opens to an assistant " <>
          "a capability that production hides, it starts to let out a personal value to " <>
          "recipients, or it lets out as it is an identifier that was a pseudonym for recipients."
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

  defp refused(conn, :invalid_break_reason),
    do:
      refuse(
        conn,
        :unprocessable_entity,
        :invalid,
        "#{capitalised(Promotions.summary(:invalid_break_reason))}.",
        %{fields: %{"break" => ["is text of 1 to 1024 characters"]}}
      )

  # D-237: at the request or the approval, with the prefixes the installation allows now.
  defp refused(conn, :image_not_allowed),
    do: refuse(conn, :unprocessable_entity, :image_not_allowed, Ehos.Installation.image_refusal())

  defp refused(conn, :secrets_unavailable),
    do:
      refuse(
        conn,
        :service_unavailable,
        :secrets_unavailable,
        "#{capitalised(Promotions.summary(:secrets_unavailable))}. Try again."
      )

  defp refused(conn, {:already_requested, waiting}),
    do:
      refuse(
        conn,
        :conflict,
        :already_requested,
        "#{capitalised(Promotions.summary(:already_requested))}.",
        %{waiting: waiting}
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
