defmodule Tinderbox.Gen.SaasTest do
  # The Ash domain list is read from the application env, which is global.
  use ExUnit.Case, async: false

  import Igniter.Test
  import Tinderbox.Test.SaasFixtures
  import Tinderbox.Test.SourceHelpers

  alias Tinderbox.Gen.Saas

  setup_all do
    Application.put_env(:test, :ash_domains, [Test.Accounts])
    on_exit(fn -> Application.delete_env(:test, :ash_domains) end)

    {:ok, igniter: Saas.apply(saas_project(), [])}
  end

  test "creates the accounts, billing, notification, event and connection modules", %{
    igniter: igniter
  } do
    for path <- ~w(
          lib/test/accounts/organization.ex
          lib/test/accounts/membership.ex
          lib/test/accounts/invitation.ex
          lib/test/accounts/changes/set_slug.ex
          lib/test/accounts/changes/inherit_organization.ex
          lib/test/accounts/changes/notify_managers.ex
          lib/test/accounts/validations/not_last_owner.ex
          lib/test/accounts/validations/same_organization.ex
          lib/test/accounts/checks/actor_manages_organization.ex
          lib/test/accounts/version_indexes.ex
          lib/test/activity.ex
          lib/test/billing.ex
          lib/test/billing/plans.ex
          lib/test/billing/subscription.ex
          lib/test/billing/stripe_event.ex
          lib/test/billing/changes/sync_subscription.ex
          lib/test/notifications.ex
          lib/test/notifications/notification.ex
          lib/test/notifications/preference.ex
          lib/test/notifications/adapters/local.ex
          lib/test/notifications/recipients.ex
          lib/test/notifications/slack_webhook.ex
          lib/test/notifications/slack.ex
          lib/test/notifications/workers/send_slack.ex
          lib/test/notifications/adapters/knock.ex
          lib/test/notifications/workers/trigger_knock.ex
          lib/test/events.ex
          lib/test/events/stream_bootstrap.ex
          lib/test/events/consumer.ex
          lib/test/events/ash_notifier.ex
          lib/test/prom_ex.ex
          lib/test/prom_ex/plugins/app.ex
          lib/test/feature_flags.ex
          lib/test_web/dashboard_live.ex
          lib/test_web/live_helpers.ex
          lib/test_web/inbox_live.ex
          lib/test_web/activity_live.ex
          lib/test_web/billing_live.ex
          lib/test_web/admin/dashboard_live.ex
          lib/test_web/admin/users_live.ex
          lib/test_web/health_controller.ex
          lib/test_web/organization_controller.ex
          lib/test_web/file_controller.ex
          test/test_web/controllers/file_controller_test.exs
          lib/test_web/stripe_webhook_handler.ex
          .github/workflows/ci.yml
          lib/test/connections.ex
          lib/test/connections/connection.ex
          lib/test/connections/provider.ex
          lib/test/connections/providers/hydra.ex
          lib/test/connections/providers/auth0.ex
          lib/test/connections/providers/fake.ex
          lib/test/connections/tokens.ex
          lib/test/connections/changes/register_client.ex
          lib/test/connections/changes/delete_client.ex
          lib/test_web/plugs/load_connection.ex
          lib/test_web/plugs/rate_limit.ex
          lib/test/rate_limit.ex
          lib/test_web/connections_live.ex
          lib/mix/tasks/test.gen.domain.ex
          test/support/fixtures.ex
          test/support/live_test_helpers.ex
          test/test_web/live/members_live_test.exs
          test/test/notifications_test.exs
          test/test/notifications/knock_test.exs
          test/test_web/live/notification_settings_live_test.exs
          test/test_web/live/activity_live_test.exs
          test/test_web/live/connections_live_test.exs
          test/test_web/api_connections_test.exs
          priv/repo/migrations/20250101000000_create_fun_with_flags_toggles.exs
          lib/test/concept.ex
          concept.exs
          lib/test/analytics.ex
          lib/test/analytics/event.ex
          lib/test/analytics/funnel.ex
          lib/test/analytics/changes/track.ex
          lib/test/waitlist.ex
          lib/test/waitlist/signup.ex
          lib/test_web/waitlist_controller.ex
          lib/test_web/admin/validation_live.ex
          lib/test_web/admin/waitlist_live.ex
          lib/test_web/admin/waitlist_controller.ex
          test/test/analytics_test.exs
          test/test_web/controllers/waitlist_controller_test.exs
          test/test_web/live/admin/validation_live_test.exs
          test/test_web/ui/components_test.exs
          lib/mix/test_gen.ex
          lib/mix/tasks/test.gen.resource.ex
          lib/mix/tasks/test.gen.live.ex
          lib/mix/tasks/test.gen.concept.ex
          priv/templates/test.gen/resource.ex.eex
          priv/templates/test.gen/index_live.ex.eex
          priv/templates/test.gen/show_live.ex.eex
          priv/templates/test.gen/form_live.ex.eex
          priv/templates/test.gen/live_test.exs.eex
          priv/templates/test.gen/fixture.ex.eex
          priv/templates/test.gen/nav_item.heex.eex
          priv/templates/test.gen/concept.ex.eex
          fly.toml
          fly/nats/fly.toml
        ) do
      assert_creates(igniter, path)
    end
  end

  test "the user signs in with a password or SSO and can be an admin", %{igniter: igniter} do
    user = source(igniter, "lib/test/accounts/user.ex")

    assert_has(user, "attribute :role, :atom")
    assert_has(user, "oidc :sso do")
    assert_has(user, "create :register_with_sso do")
    assert_has(user, "update :set_role do")
    assert_has(user, "change Test.Accounts.Changes.AssignRole, on: [:create]")
    assert_has(user, "has_many :memberships, Test.Accounts.Membership")
    assert_has(user, "create_timestamp :created_at")
    refute_has(user, "forbid_if always()")

    # An SSO-only user has no password.
    assert [_before, attribute] =
             String.split(plain(user), "attribute :hashed_password", parts: 2)

    assert attribute |> String.split("end", parts: 2) |> hd() =~ "allow_nil? true"
  end

  test "the identity resource leaves its read action to the extension", %{igniter: igniter} do
    identity = source(igniter, "lib/test/accounts/user_identity.ex")

    # A `defaults [:read]` beside the one AshAuthentication.UserIdentity builds is a
    # second `read`, which ash 3.36 refuses to compile.
    refute_has(identity, "defaults [:read]")
    assert_has(identity, "user_resource Test.Accounts.User")
  end

  test "the SSO strategy reads its settings from secrets backed by the runtime config",
       %{igniter: igniter} do
    secrets = source(igniter, "lib/test/secrets.ex")

    for {option, key} <- [
          client_id: "sso_client_id",
          client_secret: "sso_client_secret",
          redirect_uri: "sso_redirect_uri",
          base_url: "sso_base_url"
        ] do
      assert_has(secrets, "[:authentication, :strategies, :sso, :#{option}]")
      assert_has(secrets, "Application.fetch_env(:test, :#{key})")
    end

    runtime = source(igniter, "config/runtime.exs")

    assert_has(runtime, ~s|System.get_env("SSO_BASE_URL", "http://localhost:5556/dex")|)
    assert_has(runtime, "admin_emails")
  end

  test "ADMIN_EMAILS is only defaulted outside production", %{igniter: igniter} do
    runtime = source(igniter, "config/runtime.exs")

    assert_has(runtime, ~s|if(config_env() == :prod, do: "", else: "admin@example.com")|)
  end

  test "the router has the app's routes and loses the magic link route", %{igniter: igniter} do
    router = source(igniter, "lib/test_web/router.ex")

    for route <- [
          ~s|live "/dashboard", DashboardLive|,
          ~s|live "/billing", BillingLive|,
          ~s|live "/inbox", InboxLive|,
          ~s|post "/organizations/switch", OrganizationController, :switch|,
          ~s|get "/health", HealthController, :show|,
          ~s|scope "/admin", TestWeb|,
          "ash_authentication_live_session :admin_routes",
          ~s|live "/users", Admin.UsersLive|,
          ~s|scope "/admin/flags"|,
          "FunWithFlags.UI.Router",
          "plug TestWeb.Plugs.RequireAdmin"
        ] do
      assert_has(router, route)
    end

    refute_has(router, "magic_sign_in_route")
  end

  test "/activity is routed inside the signed-in session and linked after Members", %{
    igniter: igniter
  } do
    router = source(igniter, "lib/test_web/router.ex")
    session = "ash_authentication_live_session :authenticated_routes"

    [_before, after_session] = router |> plain() |> String.split(plain(session), parts: 2)
    [inside, _rest] = String.split(after_session, " end ", parts: 2)
    assert inside =~ plain(~s|live "/activity", ActivityLive|)

    layouts = source(igniter, "lib/test_web/components/layouts.ex")

    assert_has(layouts, ~s|navigate={~p"/activity"}|)
    assert_has(layouts, ~s|icon="hero-clock"|)
    assert order(layouts, ~s|~p"/organizations/members"|) < order(layouts, ~s|~p"/activity"|)
    assert order(layouts, ~s|~p"/activity"|) < order(layouts, ~s|~p"/billing"|)
  end

  test "the activity feed reads the versions of every versioned resource of the organization",
       %{igniter: igniter} do
    activity = source(igniter, "lib/test/activity.ex")

    assert_has(activity, "def feed(organization, opts \\\\ [limit: @default_limit])")
    assert_has(activity, "AshPaperTrail.Resource.Info.version_resource()")
    assert_has(activity, "Ash.Query.filter(query, version_source_id == ^id)")
    assert_has(activity, "Ash.Query.filter(query, organization_id == ^id)")
    assert_has(activity, "Ash.Query.sort(version_inserted_at: :desc)")
    assert_has(activity, "Ash.read!(authorize?: false)")
    assert_has(activity, "%{sensitive?: true, name: name}")

    live = source(igniter, "lib/test_web/activity_live.ex")

    assert_has(live, "Activity.feed(socket.assigns.current_organization)")
    assert_has(live, "current_page={:activity}")
    assert_has(live, "<.empty_state :if={@entries == []}")
  end

  test "organization-scoped resources keep the organization on their version rows, indexed",
       %{igniter: igniter} do
    mixin = source(igniter, "lib/test/accounts/version_indexes.ex")

    assert_has(mixin, "defmacro __using__(_opts)")
    assert_has(mixin, "index [:organization_id, :version_inserted_at]")

    for path <- ~w(lib/test/accounts/membership.ex lib/test/accounts/invitation.ex
                   lib/test/billing/subscription.ex lib/test/connections/connection.ex) do
      resource = source(igniter, path)

      assert_has(resource, "attributes_as_attributes [:organization_id]")
      assert_has(resource, "mixin Test.Accounts.VersionIndexes")
    end

    # Its versions are found through `version_source_id`.
    refute_has(source(igniter, "lib/test/accounts/organization.ex"), "attributes_as_attributes")
  end

  test "files are downloaded through a controller in the browser scope, routed once", %{
    igniter: igniter
  } do
    route = ~s|get "/files/*key", FileController, :show|
    router = source(igniter, "lib/test_web/router.ex")

    assert_has(router, route)
    assert order(router, ~s|post "/organizations/switch"|) < order(router, route)

    again = source(Saas.apply(igniter, []), "lib/test_web/router.ex")
    assert length(String.split(plain(again), plain(route))) == 2

    controller = source(igniter, "lib/test_web/file_controller.ex")
    assert_has(controller, "defmodule TestWeb.FileController")
    assert_has(controller, "Test.Accounts.Membership")
    assert_has(controller, ~s|send_resp(conn, 404, "Not found")|)
    assert_has(controller, ~s|{"application/octet-stream", "attachment"}|)
    assert_has(controller, ~s|put_resp_header("x-content-type-options", "nosniff")|)

    assert_has(source(igniter, "lib/test_web/live_helpers.ex"), "def file_link(assigns)")

    test = source(igniter, "test/test_web/controllers/file_controller_test.exs")
    assert_has(test, "defmodule TestWeb.FileControllerTest")
  end

  test "the JSON:API router is mounted at /api", %{igniter: igniter} do
    router = source(igniter, "lib/test_web/router.ex")

    assert_has(router, ~s|scope "/api"|)
    assert_has(router, "forward \"/\", TestWeb.AshJsonApiRouter")
    assert_has(source(igniter, "lib/test_web/ash_json_api_router.ex"), "Test.Accounts")
  end

  test "API connections: the plug sits after the user actor, the page is routed, the config and domain are registered",
       %{igniter: igniter} do
    router = source(igniter, "lib/test_web/router.ex")

    assert order(router, "plug :set_actor, :user") <
             order(router, "plug TestWeb.Plugs.LoadConnection")

    assert_has(router, ~s|live "/connections", ConnectionsLive|)

    runtime = source(igniter, "config/runtime.exs")

    assert_has(runtime, "config :test, :connections")
    assert_has(runtime, ~s|System.get_env("OAUTH_ISSUER", "http://localhost:4444/")|)

    assert_has(source(igniter, "config/config.exs"), "Test.Connections")
    assert_has(source(igniter, "lib/test/accounts/organization.ex"), "actor(:organization_id)")

    assert_has(
      source(igniter, "lib/test_web/components/layouts.ex"),
      ~s|navigate={~p"/connections"}|
    )

    assert_has(source(igniter, "test/support/fixtures.ex"), "def connection_fixture(")
    assert_has(source(igniter, "lib/test/connections/provider.ex"), ~s|"auth0" -> |)
  end

  test "API rate limiting: the plug follows LoadConnection, Hammer is supervised after the vault, the limits are configured",
       %{igniter: igniter} do
    router = source(igniter, "lib/test_web/router.ex")

    assert order(router, "plug TestWeb.Plugs.LoadConnection") <
             order(router, "plug TestWeb.Plugs.RateLimit")

    application = source(igniter, "lib/test/application.ex")
    assert order(application, "Test.Vault") < order(application, "Test.RateLimit")

    assert_has(source(igniter, "lib/test/rate_limit.ex"), "use Hammer, backend: :ets")
    assert_has(source(igniter, "lib/test_web/plugs/rate_limit.ex"), "RateLimit.hit(key(conn)")

    runtime = source(igniter, "config/runtime.exs")
    assert_has(runtime, ~s|System.get_env("API_RATE_LIMIT", "600")|)
    assert_has(runtime, ~s|System.get_env("API_RATE_WINDOW_MS", "60000")|)
    assert_has(source(igniter, "config/test.exs"), "Test.RateLimit")

    assert_has(
      source(igniter, "test/test_web/api_connections_test.exs"),
      ~s|"x-ratelimit-remaining"|
    )
  end

  test "the endpoint verifies Stripe's signature before the body is parsed", %{igniter: igniter} do
    endpoint = source(igniter, "lib/test_web/endpoint.ex")

    assert order(endpoint, "plug Stripe.WebhookPlug") < order(endpoint, "plug Plug.Parsers")
    assert_has(endpoint, "secret: {Application, :get_env, [:test, :stripe_webhook_secret]}")
    assert order(endpoint, "plug PromEx.Plug") < order(endpoint, "plug Plug.RequestId")
  end

  test "PromEx serves the application's own plugin next to the stock ones", %{igniter: igniter} do
    assert_has(source(igniter, "lib/test/prom_ex.ex"), "Test.PromEx.Plugins.App")
  end

  test "the event notifier keeps sensitive attributes off the bus", %{igniter: igniter} do
    notifier = source(igniter, "lib/test/events/ash_notifier.ex")

    assert_has(notifier, "Enum.reject(& &1.sensitive?)")
    assert order(notifier, "public_attributes") < order(notifier, "Enum.reject(& &1.sensitive?)")
    assert_has(notifier, "`sensitive?` ones")
  end

  test "the supervision tree starts metrics first and NATS before its consumers",
       %{igniter: igniter} do
    application = source(igniter, "lib/test/application.ex")

    assert order(application, "Test.PromEx") < order(application, "TestWeb.Telemetry")
    assert order(application, "Test.Repo") < order(application, "Gnat.ConnectionSupervisor")

    assert order(application, "Gnat.ConnectionSupervisor") <
             order(application, "Test.Events.StreamBootstrap")

    assert order(application, "Test.Events.StreamBootstrap") <
             order(application, "Test.Events.Consumer")

    # Tracing is instrumented before anything can emit a span.
    assert order(application, "OpentelemetryPhoenix.setup") < order(application, "children = [")
    assert_has(application, "OpentelemetryPhoenix.setup(adapter: :bandit)")
    assert_has(application, "OpentelemetryEcto.setup([:test, :repo])")
  end

  test "runtime config covers Stripe, SSO, SMTP and tracing", %{igniter: igniter} do
    runtime = source(igniter, "config/runtime.exs")

    assert_has(runtime, "config :stripity_stripe, api_key:")
    assert_has(runtime, ~s|System.get_env("STRIPE_PRICE_STARTER", "price_replace_me")|)
    assert_has(runtime, "stripe_configured?")
    assert_has(runtime, "sso_client_id")
    assert_has(runtime, "mail_from")
    assert_has(runtime, "config :test, :nats, %{")
    assert_has(runtime, "config :opentelemetry")

    # SMTP must not replace the test mailer.
    assert order(runtime, "if config_env() != :test do") < order(runtime, "Swoosh.Adapters.SMTP")

    # Authenticated, verified TLS only when a username is given.
    assert_has(runtime, ~s|System.get_env("SMTP_USERNAME")|)
    assert_has(runtime, "tls: :always")
    assert_has(runtime, "verify: :verify_peer")

    assert_has(runtime, "NATS_INET6")

    # The PgBouncer switch only touches production.
    assert_has(runtime, "DATABASE_POOLER")
    assert_has(runtime, "prepare: :unnamed")
    assert_has(runtime, "Oban.Notifiers.PG")
  end

  test "/health is exempt from force_ssl in production", %{igniter: igniter} do
    prod = source(igniter, "config/prod.exs")

    assert prod =~ ~s(paths: ["/health"],)
    refute prod =~ ~s(# paths: ["/health"])
  end

  test "<.button> passes type through", %{igniter: igniter} do
    components = source(igniter, "lib/test_web/components/core_components.ex")

    assert components =~ "name value disabled type)"
  end

  test "tests run without transaction-hook warnings", %{igniter: igniter} do
    assert source(igniter, "config/test.exs") =~ "warn_on_transaction_hooks?: false"
  end

  test "config.exs registers the domains, the flag store and the extra queues",
       %{igniter: igniter} do
    config = source(igniter, "config/config.exs")

    assert_has(config, "FunWithFlags.Store.Persistent.Ecto")
    assert_has(config, "FunWithFlags.Notifications.PhoenixPubSub")
    assert_has(config, "billing: 5")
    assert_has(config, "notifications: 10")
    assert_has(config, "Test.Billing")
    assert_has(config, "Test.Notifications")
    assert_has(config, "default: 10")
  end

  test "the SaaS stack themes with the default themepack and drops Petal", %{igniter: igniter} do
    css = source(igniter, "assets/css/app.css")

    assert css =~ "/* tinderbox:themepack ember"
    refute css =~ "petal_components"
    refute source(igniter, "assets/js/app.js") =~ "PetalComponents"
  end

  test "the layout and landing page know the signed-in user", %{igniter: igniter} do
    layouts = source(igniter, "lib/test_web/components/layouts.ex")

    assert_has(layouts, "attr :current_user")
    assert_has(layouts, "<.app_shell")
    assert_has(layouts, "attr :wide, :boolean")
    assert_has(layouts, ~s|action={~p"/organizations/switch"}|)
    assert_has(layouts, "def flash_group(assigns)")
    assert_has(layouts, "def theme_toggle(assigns)")

    assert source(igniter, "test/test_web/controllers/page_controller_test.exs") =~
             ~s|=~ "Sign in"|

    assert source(igniter, "lib/test_web/controllers/page_html/home.html.heex") =~
             "Go to dashboard"
  end

  test "pages use the kit through html_helpers", %{igniter: igniter} do
    web = source(igniter, "lib/test_web.ex")
    users = source(igniter, "lib/test_web/admin/users_live.ex")

    assert_has(web, "use TestWeb.UI")
    refute_has(web, "admin_live_view")
    assert_has(users, "ListState.update")
    refute_has(users, "PetalComponents")
  end

  test "the organization pages share LiveHelpers, and a manager-only hook exists",
       %{igniter: igniter} do
    assert_has(source(igniter, "lib/test_web/live_helpers.ex"), "def manager?(%{role: role})")

    assert_has(
      source(igniter, "lib/test_web/live_helpers.ex"),
      "def report(socket, :ok, message)"
    )

    assert_has(source(igniter, "lib/test_web/members_live.ex"), "socket |> report(result")

    for page <- ~w(members_live invitation_live billing_live) do
      live_view = source(igniter, "lib/test_web/#{page}.ex")

      assert_has(live_view, "import TestWeb.LiveHelpers")
      refute_has(live_view, "defp manager?")
    end

    refute_has(source(igniter, "lib/test_web/members_live.ex"), "defp error_message")
    refute_has(source(igniter, "lib/test_web/invitation_live.ex"), "defp error_message")

    assert_has(
      source(igniter, "lib/test_web/live_organization.ex"),
      "def on_mount(:require_manager, params, session, socket)"
    )
  end

  test "the Accounts domain carries versions and JSON:API", %{igniter: igniter} do
    accounts = source(igniter, "lib/test/accounts.ex")

    assert_has(accounts, "AshPaperTrail.Domain")
    assert_has(accounts, "AshJsonApi.Domain")
    assert_has(accounts, "include_versions?")

    for resource <- ~w(Organization Membership Invitation UserIdentity) do
      assert_has(accounts, "resource Test.Accounts.#{resource}")
    end

    assert_has(accounts, "def managers(organization_id)")
  end

  test "billing notifies the organization's managers through Accounts.managers/1",
       %{igniter: igniter} do
    sync = source(igniter, "lib/test/billing/changes/sync_subscription.ex")

    assert_has(sync, "recipients: [organization | Test.Accounts.managers(organization.id)]")
    refute_has(sync, "defp managers")
  end

  test "the facade resolves recipients, so every adapter notifies the same people",
       %{igniter: igniter} do
    facade = source(igniter, "lib/test/notifications.ex")
    recipients = source(igniter, "lib/test/notifications/recipients.ex")
    local = source(igniter, "lib/test/notifications/adapters/local.ex")

    assert_has(facade, "adapter().trigger(key, Recipients.targets(recipients, actor), data")
    assert_has(recipients, "defp resolve(%Organization{id: id}), do: {:organization, id}")
    refute_has(local, "defp resolve(")
  end

  test "Slack is one encrypted webhook per organization, connected on the settings page",
       %{igniter: igniter} do
    webhook = source(igniter, "lib/test/notifications/slack_webhook.ex")
    facade = source(igniter, "lib/test/notifications.ex")
    local = source(igniter, "lib/test/notifications/adapters/local.ex")
    page = source(igniter, "lib/test_web/notification_settings_live.ex")

    assert_has(webhook, "vault Test.Vault")
    assert_has(webhook, "attributes [:url]")
    assert_has(facade, "resource Test.Notifications.SlackWebhook")
    assert_has(facade, "def connect_slack(user, organization, url)")
    assert_has(local, "defp deliver(key, {:organization, organization_id}, data)")
    assert_has(page, ~s(phx-submit="connect_slack"))
    assert_has(page, ~s(name="webhook_url"))

    accept = source(igniter, "lib/test/accounts/changes/accept_invitation.ex")
    notify = source(igniter, "lib/test/accounts/changes/notify_managers.ex")
    assert_has(accept, "[organization | managers]")

    assert_has(
      notify,
      "%{organization_id: record.organization_id} | Accounts.managers(record.organization_id)"
    )

    assert source(igniter, "config/config.exs") =~
             ~r/filter_parameters[:,]\s*\["password", "webhook_url"\]/
  end

  test "NOTIFICATIONS_ADAPTER selects the local or the Knock adapter, and tests stub HTTP",
       %{igniter: igniter} do
    runtime = source(igniter, "config/runtime.exs")
    knock = source(igniter, "lib/test/notifications/adapters/knock.ex")

    assert_has(runtime, ~s[System.get_env("NOTIFICATIONS_ADAPTER", "local")])
    assert_has(runtime, ~s("knock" -> Test.Notifications.Adapters.Knock))
    assert_has(runtime, "plug: {Req.Test, Test.Notifications}")
    assert_has(knock, "URI.encode(notification_id, &URI.char_unreserved?/1)")
    assert_has(knock, "connect_options: [timeout: 2_000]")
  end

  test "queues the release image, one migration run and the notices", %{igniter: igniter} do
    assert {"phx.gen.release", ["--docker"]} in igniter.tasks
    assert Enum.any?(igniter.tasks, &match?({"ash.codegen", [name | _]} when is_binary(name), &1))

    # Ash's own formatting of the migration is not stable, and CI checks formatting.
    names = Enum.map(igniter.tasks, &elem(&1, 0))

    assert Enum.find_index(names, &(&1 == "format")) >
             Enum.find_index(names, &(&1 == "ash.codegen"))

    assert_has_notice(igniter, &(&1 =~ "mise trust && mise run dev"))

    assert_has_notice(
      igniter,
      &(&1 =~ "then edit concept.exs and run `mise exec -- mix test.gen.concept`")
    )

    assert_has_notice(igniter, &(&1 =~ "Stripe: create two recurring Prices"))
  end

  test "Phoenix's stock README becomes one about running and extending the app",
       %{igniter: igniter} do
    readme = source(igniter, "README.md")

    assert readme =~ "# Test\n"
    assert readme =~ "mise run dev"
    assert readme =~ "Test.Accounts.managers/1"
    assert readme =~ "Test.Accounts.Changes.InheritOrganization"
    assert readme =~ "Test.Accounts.Changes.NotifyManagers"
    assert readme =~ "DATABASE_POOLER=pgbouncer"
    assert readme =~ "raises outside"
    refute readme =~ "mix setup"
  end

  test "a README that is no longer Phoenix's stock one is left alone" do
    custom = "# Test\n\nRun it with `mise run dev`, then read the wiki.\n"

    igniter = Saas.apply(saas_project(files: [{"README.md", custom}]), [])

    assert source(igniter, "README.md") == custom
  end

  test "CI installs Hex and fetches deps before running the check", %{igniter: igniter} do
    ci = source(igniter, ".github/workflows/ci.yml")

    assert order(ci, "mix local.hex --force") < order(ci, "- run: mix deps.get")
    assert order(ci, "- run: mix deps.get") < order(ci, "- run: mise run check")
  end

  test "adds the storage dependencies the Phoenix project lacks and keeps its req", %{
    igniter: igniter
  } do
    mix_exs = source(igniter, "mix.exs")

    assert_has(mix_exs, ~s|{:ex_aws, "~> 2.7"}|)
    assert_has(mix_exs, ~s|{:req, "~> 0.5"}|)
    refute_has(mix_exs, ~s|{:req, "~> 0.7"}|)
  end

  test "FunWithFlags starts in the app's tree and still ships in a release", %{igniter: igniter} do
    mix_exs = source(igniter, "mix.exs")

    # `included_applications` would make `mix release` fail: `fun_with_flags_ui`
    # needs `:fun_with_flags` as a regular application.
    assert_has(mix_exs, "releases:")
    assert_has(mix_exs, "applications: [fun_with_flags: :load, fun_with_flags_ui: :load]")
    refute_has(mix_exs, "included_applications")
    assert_has(source(igniter, "lib/test/application.ex"), "FunWithFlags.Supervisor")
  end

  describe "the concept" do
    test "the starter concept.exs is already formatted and evaluates to a manifest", %{
      igniter: igniter
    } do
      content = source(igniter, "concept.exs")

      assert content |> Code.format_string!() |> IO.iodata_to_binary() ==
               String.trim_trailing(content)

      {manifest, _binding} = Code.eval_string(content)
      assert %{name: "Test", cta: :waitlist, domain: "Core", resources: []} = manifest
      assert manifest.thresholds.within_days == 30
    end

    test "Test.Concept starts neutral, and is marked as concept.exs's", %{igniter: igniter} do
      concept = source(igniter, "lib/test/concept.ex")

      assert_has(concept, "# generated-from: concept.exs")
      assert_has(concept, ~s|def name, do: "Test"|)
      assert_has(concept, "def cta, do: :register")
      assert_has(concept, ~s|def activation_event, do: "organization.created"|)
      assert_has(concept, "within_days: 30, waitlist: nil")
    end

    test "the landing page and the browser tab are drawn from it", %{igniter: igniter} do
      home = source(igniter, "lib/test_web/controllers/page_html/home.html.heex")

      assert home =~ "{@concept.tagline}"
      assert home =~ "@concept.cta == :waitlist"
      assert home =~ ~s|id="waitlist-form"|
      assert home =~ ~s|action={~p"/waitlist"}|
      assert home =~ ~s|name="signup[source]"|
      assert home =~ ~s|id="pricing"|
      assert_has(home, "max-w-3xl sm:grid-cols-2")
      assert_has(home, "length(@concept.plans) >= 3 && \"sm:grid-cols-2 lg:grid-cols-3\"")

      root = source(igniter, "lib/test_web/components/layouts/root.html.heex")
      assert root =~ "<.live_title default={tab_default()} suffix={tab_suffix()} phx-no-format>"
      refute root =~ "Phoenix Framework"

      layouts = source(igniter, "lib/test_web/components/layouts.ex")
      assert_has(layouts, ~s|defp tab_suffix, do: " · " <> Test.Concept.name()|)
      assert_has(layouts, "defp tab_default, do: Test.Concept.tagline()")
      assert_has(layouts, "{Test.Concept.name()}")
      assert_has(source(igniter, "lib/test_web/admin/layouts.ex"), "{Test.Concept.name()} admin")

      assert source(igniter, "test/test_web/controllers/page_controller_test.exs") =~
               "Test.Concept.tagline()"
    end
  end

  describe "validation" do
    test "no visit gets a cookie, the landing page links to /cookies, the waitlist is routed",
         %{igniter: igniter} do
      router = source(igniter, "lib/test_web/router.ex")

      refute_has(router, "Plugs.Visitor")
      refute_creates(igniter, "lib/test_web/plugs/visitor.ex")
      assert_has(router, ~s|get "/cookies", PageController, :cookies|)
      assert_has(router, ~s|post "/waitlist", WaitlistController, :create|)
      assert_has(router, ~s|live "/validation", Admin.ValidationLive|)
      assert_has(router, ~s|live "/waitlist", Admin.WaitlistLive|)
      assert_has(router, ~s|get "/waitlist.csv", Admin.WaitlistController, :export|)

      # The CSV is behind the admin-only plug pipeline, not the browser one.
      [_before, csv_scope] = router |> plain() |> String.split("pipe_through :admin_tools get")
      assert csv_scope =~ plain(~s|"/waitlist.csv"|)

      page = source(igniter, "lib/test_web/controllers/page_controller.ex")
      refute_has(page, "landing.viewed")
      assert_has(page, "def cookies(conn, _params)")
      assert_has(page, "render(conn, :home, concept: concept(), utm: utm, referrer: referrer")
      assert_has(page, "cta: Concept.cta()")
    end

    test "visits are counted by Plausible, off until the site is named", %{igniter: igniter} do
      for path <- ~w(
            assets/vendor/plausible.js
            assets/js/plausible.js
            lib/test_web/controllers/page_html/cookies.html.heex
            test/test_web/cookies_page_test.exs
          ) do
        assert_creates(igniter, path)
      end

      assert source(igniter, "assets/js/app.js") =~ ~s|import "./plausible"|
      assert source(igniter, "assets/js/plausible.js") =~ ~s|new Set(["/", "/cookies"|

      assert source(igniter, "lib/test_web/components/layouts/root.html.heex") =~
               ~s|<meta :if={plausible_domain()} name="plausible-domain"|

      assert_has(
        source(igniter, "lib/test_web/components/layouts.ex"),
        "def plausible_domain, do: Application.get_env(:test, :plausible_domain)"
      )

      assert source(igniter, "lib/test_web/controllers/page_html/home.html.heex") =~
               ~s|id="cookies-link"|

      cookies = source(igniter, "lib/test_web/controllers/page_html/cookies.html.heex")
      assert cookies =~ ~s|label="_test_key"|
      refute cookies =~ "remember_me"
      assert cookies =~ "It exists to keep you signed in"

      runtime = source(igniter, "config/runtime.exs")
      assert runtime =~ ~s|System.get_env("PLAUSIBLE_DOMAIN")|
      assert runtime =~ "config :test, :plausible_domain"

      assert source(igniter, "fly.toml") =~ ~s|PLAUSIBLE_DOMAIN = "test.fly.dev"|
    end

    test "analytics and the waitlist are registered domains", %{igniter: igniter} do
      config = source(igniter, "config/config.exs")

      assert_has(config, "Test.Analytics")
      assert_has(config, "Test.Waitlist")
    end

    test "organizations, sign-ins and waitlist sign-ups are recorded", %{igniter: igniter} do
      assert_has(
        source(igniter, "lib/test/accounts/organization.ex"),
        ~s|change {Test.Analytics.Changes.Track, event: "organization.created", organization: :self}|
      )

      assert_has(
        source(igniter, "lib/test_web/mfa_controller.ex"),
        ~s|Test.Analytics.track("user.signed_in"|
      )

      assert_has(
        source(igniter, "lib/test/waitlist/signup.ex"),
        ~s|change {Test.Analytics.Changes.Track, event: "waitlist.joined"}|
      )
    end

    test "the admin section links the validation pages", %{igniter: igniter} do
      admin = source(igniter, "lib/test_web/admin/layouts.ex")

      assert_has(admin, ~s|validation: "Validation"|)
      assert_has(admin, ~s|waitlist: "Waitlist"|)
      assert admin =~ ~r/values: \[[^\]]*:validation,\s*:waitlist/
      assert_has(admin, ~s|~p"/admin/validation"|)
      assert_has(admin, ~s|~p"/admin/waitlist"|)

      assert_has(source(igniter, "test/support/fixtures.ex"), "def admin_fixture(attrs")
    end

    test "the README explains what is counted and how to record more", %{igniter: igniter} do
      readme = source(igniter, "README.md")

      assert readme =~ "## Validation"
      assert readme =~ "mix test.gen.concept"
      assert readme =~ ~s|Test.Analytics.track("thing.done"|
      assert readme =~ "/admin/waitlist.csv"
    end
  end

  test "generating twice leaves the files the installers wrote exactly as after the first run",
       %{igniter: igniter} do
    again = Saas.apply(igniter, [])

    for path <- ~w(
          lib/test_web/router.ex
          lib/test_web/endpoint.ex
          lib/test/application.ex
          lib/test_web.ex
          lib/test/accounts/user.ex
          lib/test/accounts.ex
          lib/test/secrets.ex
          assets/css/app.css
          assets/js/app.js
          config/prod.exs
          config/test.exs
          lib/test_web/components/core_components.ex
          config/runtime.exs
          config/config.exs
          mix.exs
          README.md
          lib/test_web/components/layouts.ex
          lib/test_web/components/layouts/root.html.heex
          lib/test_web/controllers/page_controller.ex
          concept.exs
          fly.toml
        ) do
      assert source(again, path) == source(igniter, path), "#{path} changed on the second run"
    end
  end

  test "refuses a project without Phoenix" do
    assert_raise Mix.Error, ~r/requires a Phoenix project/, fn ->
      Saas.apply(test_project(), [])
    end
  end
end
