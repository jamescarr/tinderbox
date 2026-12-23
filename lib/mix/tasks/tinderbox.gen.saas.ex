defmodule Mix.Tasks.Tinderbox.Gen.Saas do
  @shortdoc "Generates the SaaS stack (Phoenix + Ash auth/SSO, organizations, billing, admin)"

  @moduledoc """
  Generates a multi-tenant B2B SaaS skeleton in an existing Phoenix project:

  * AshAuthentication with password and generic OIDC (`sso`) sign-in; Dex runs in
    docker compose as the local OIDC provider,
  * organizations, memberships and invitations (Ash policies, AshPaperTrail),
  * multi-factor authentication: TOTP with recovery codes at `/settings/security`
    (secrets encrypted with AshCloak), an admin reset at `/admin/security`,
    `MFA_REQUIRED` to enforce it and `MFA_SSO=idp` to trust the SSO provider's MFA
    (`mix tinderbox.gen.mfa` adds it to a project generated without it),
  * Stripe subscriptions (Checkout, Billing Portal, webhooks, AshOban sync),
  * an in-house notification platform (inbox, per-key channel rules, email, and a
    Slack channel per organization through an incoming webhook) behind an adapter
    facade shaped like Knock, with a Knock adapter (`NOTIFICATIONS_ADAPTER=knock`);
    `mix tinderbox.gen.slack` brings a project generated before Slack up to date,
  * a themepack UI kit (`--themepack ember|slate|harbor`, see `mix tinderbox.gen.ui`),
    an admin section at `/admin`, FunWithFlags at `/admin/flags`,
  * AshJsonApi + OpenAPI, NATS JetStream events, Oban, Swoosh + Mailpit,
    `/health`, OpenTelemetry, PromEx, a release Dockerfile and GitHub Actions CI,
  * a landing page drawn from `concept.exs`, with a waitlist, first-party analytics
    and the validation funnel at `/admin/validation`; visits are counted by Plausible
    Analytics (`PLAUSIBLE_DOMAIN`) without a cookie, and `/cookies` says what the browser
    keeps (`mix tinderbox.gen.plausible` brings an older project there),
  * the project's own generators: `mix <app>.gen.concept`, `.gen.resource`,
    `.gen.live` and `.gen.domain`,
  * Fly.io deployment files and a runbook (`--deploy fly`, the default; `--deploy
    none` leaves them out),
  * opt-in: `--file-drop`, a file drop at `/drop` (type sniffing, deduplication,
    ClamAV scanning, a handler), and `--integrations`, a connector framework on top
    of it (sources, a record inbox, webhooks for n8n, Zapier or Make,
    `/integrations`). `mix tinderbox.gen.file_drop` and
    `mix tinderbox.gen.integrations` add them to an existing project,
  * opt-in: `--plaid`, the Plaid connector on top of integrations (banks linked
    through Plaid Link at `/integrations/plaid`, transactions synced every 15
    minutes and on Plaid's webhook); `mix tinderbox.gen.plaid` adds it to an
    existing project.

  The Ash packages are fetched and their installers are run by igniter, so this
  task must be run through `mix igniter.install`/`mix igniter.new`:

  ```sh
  mix igniter.new my_app --with phx.new \\
    --install tinderbox@path:/Users/jamescarr/projects/upmarkethq/tinderbox \\
    --stack saas
  ```
  """

  use Igniter.Mix.Task

  @impl Igniter.Mix.Task
  def info(_argv, _source) do
    %Igniter.Mix.Task.Info{
      group: :tinderbox,
      example: "mix tinderbox.gen.saas",
      schema: [
        yes: :boolean,
        compose: :boolean,
        mise: :boolean,
        auth_strategy: :csv,
        themepack: :string,
        deploy: :string,
        file_drop: :boolean,
        integrations: :boolean,
        plaid: :boolean
      ],
      defaults: [compose: true, mise: true, deploy: "fly"],
      composes: [
        "ash.install",
        "ash_postgres.install",
        "ash_json_api.install",
        "ash_authentication.install",
        "ash_authentication_phoenix.install",
        "oban.install",
        "ash_oban.install",
        "ash_authentication.add_strategy"
      ],
      # The order matters: igniter runs each package's installer with the
      # top-level argv in list order, and `ash_authentication_phoenix.install`
      # expects `<App>.Accounts.User` (created by `ash_authentication.install`)
      # to exist already.
      installs: [
        {:ash, "~> 3.34"},
        {:ash_postgres, "~> 2.14"},
        {:ash_json_api, "~> 1.7"},
        {:ash_phoenix, "~> 2.3"},
        {:ash_authentication, "~> 4.15"},
        {:ash_authentication_phoenix, "~> 2.17"},
        {:oban, "~> 2.24"},
        {:ash_oban, "~> 0.9"},
        {:ash_paper_trail, "~> 0.8"}
      ],
      adds_deps:
        [
          {:gnat, "~> 1.18"},
          {:stripity_stripe, "~> 3.3"},
          {:slugify, "~> 1.3"},
          # Not started by their own applications: `FunWithFlags.Supervisor` starts in
          # the app's tree, after PubSub (see `Tinderbox.Gen.Saas.Flags`).
          {:fun_with_flags, "~> 1.13", runtime: false},
          {:fun_with_flags_ui, "~> 1.1", runtime: false},
          {:prom_ex, "~> 1.12"},
          {:opentelemetry, "~> 1.7"},
          {:opentelemetry_api, "~> 1.5"},
          {:opentelemetry_exporter, "~> 1.11"},
          {:opentelemetry_phoenix, "~> 2.0"},
          {:opentelemetry_bandit, "~> 0.3"},
          {:opentelemetry_ecto, "~> 1.2"},
          {:opentelemetry_oban, "~> 1.2"},
          {:gen_smtp, "~> 1.3"},
          # The password strategy installer adds exactly this requirement itself; a
          # different one would make it stop and ask whether to replace it.
          {:bcrypt_elixir, "~> 3.0"},
          # Verifies the access tokens of API connections against the issuer's JWKS;
          # already in the lock through joken.
          {:jose, "~> 1.11"},
          # The API's rate limiter (`<App>.RateLimit`); 7.4 added `:fix_window_per_key`.
          {:hammer, "~> 7.4"}
        ] ++ Tinderbox.Gen.Saas.Mfa.deps() ++ Tinderbox.Gen.Saas.Handover.deps()
    }
  end

  @impl Igniter.Mix.Task
  def igniter(igniter) do
    Tinderbox.Gen.Saas.apply(igniter, igniter.args.options)
  end
end
