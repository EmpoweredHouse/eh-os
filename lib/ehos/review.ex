defmodule Ehos.Review do
  @moduledoc """
  What a person reads before they deploy: what the deployment itself would do, as
  `Ehos.Deployments.preview/4` tells it, and what mail and sign-in say of it, which their own
  contexts decide (D-70, D-140). It sits above them all, so the console's deploy page and EHOS's
  API ask this context for a deployment's preview, and `Ehos.Deployments` for the deployment.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Deployments,
      Ehos.Environments,
      Ehos.Mail,
      Ehos.SignIn
    ]

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Deployments
  alias Ehos.Environments.Environment
  alias Ehos.Mail.Agreements, as: MailAgreements
  alias Ehos.SignIn.Agreements

  @typedoc """
  What deploying a manifest to an environment would do: `t:Ehos.Deployments.preview/0`, with
  `sign_in_names` replaced by what sign-in says, and what mail says beside it:

  - `sign_in`, nil when the manifest declares no `sign_in`; otherwise whether the deployment adds
    it (`adds`: no deployment in force there signs people in), and each other application it
    names, whether no deployment in force there names it (`new`, `Ehos.SignIn.Agreements.named/2`)
    and whether its side has agreed (`agreed`, D-70). One not agreed is deployed all the same,
    and its pages get no credential for it until its side agrees;
  - `mail_in_force`, what the deployments in force there ask of mail, the widest of them
    (`Ehos.Mail.Agreements.asked/2`), nil when none does or the application is new, so the review
    says what the deployment widens, narrows, adds or stops. Like `people`, the authority digest
    does not show it; the sending waits for someone who holds `ehos.mail.manage` to agree.
  """
  @type preview :: %{
          application: String.t(),
          known: boolean(),
          kind: :application | :service,
          environment: Environment.t(),
          digest: String.t(),
          authority_digest: String.t(),
          in_force: String.t() | nil,
          assistant_in_force: Ecto.UUID.t() | nil,
          in_force_deployment: Ecto.UUID.t() | nil,
          authority: String.t(),
          diff: map(),
          assistant_read: boolean(),
          described: Applications.described_diff(),
          register: %{needed: boolean(), held: boolean()},
          needs: [Deployments.need()],
          egress: [%{host: String.t(), port: 1..65_535, mail_relay: boolean()}],
          sign_in:
            %{
              adds: boolean(),
              applications: [%{name: String.t(), new: boolean(), agreed: boolean()}]
            }
            | nil,
          people: Deployments.people_asked() | %{removes: true} | nil,
          mail: %{level: :internal | :external, reply_domains: [String.t()]} | nil,
          mail_in_force: %{level: :internal | :external, reply_domains: [String.t()]} | nil,
          compute: %{cpu: String.t() | nil, memory: String.t() | nil} | nil,
          services: [String.t()],
          services_hosts: [%{service: String.t(), hosts: [String.t()]}],
          room: %{fits: boolean(), whose: String.t()},
          refusals: [String.t()]
        }

  @doc """
  What deploying `document` to `environment` would do, for `scope`, refused as
  `Ehos.Deployments.preview/4` refuses it, with its `assistant:` document or a build's
  `assistant_document_id:`: what the deployment
  itself would do, with what sign-in and mail say of it (`t:preview/0`). Nothing is written.
  """
  @spec preview(Scope.t() | nil, Environment.t(), binary(), Deployments.preview_opts()) ::
          {:ok, preview()}
          | {:error, :forbidden | :promotion_required}
          | {:error, [String.t()]}
  def preview(scope, %Environment{} = environment, document, opts \\ []) do
    with {:ok, preview} <- Deployments.preview(scope, environment, document, opts) do
      application =
        if preview.known, do: Applications.get_application_by_name(preview.application)

      {names, preview} = Map.pop(preview, :sign_in_names)

      {:ok,
       preview
       |> Map.put(:sign_in, sign_in(environment, application, names))
       |> Map.put(:mail_in_force, mail_in_force(environment, application))}
    end
  end

  # D-70: what the deployment adds to sign-in, against the deployment in force there, which the
  # authority digest does not show: sign_in is not part of a manifest's authority.
  defp sign_in(_environment, _application, nil), do: nil

  defp sign_in(environment, application, names) do
    before = application && Agreements.named(application, environment)
    agreed = if application, do: Agreements.agreed(application.id, environment.id), else: []

    %{
      adds: before == nil,
      applications:
        for name <- names do
          %{name: name, new: before == nil or name not in before, agreed: name in agreed}
        end
    }
  end

  defp mail_in_force(_environment, nil), do: nil

  defp mail_in_force(environment, %Application{} = application),
    do: MailAgreements.asked(application, environment)
end
