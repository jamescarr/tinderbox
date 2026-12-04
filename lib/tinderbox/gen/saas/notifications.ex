defmodule Tinderbox.Gen.Saas.Notifications do
  @moduledoc """
  The in-house notification platform of the SaaS stack, behind a facade shaped
  like Knock so it can be replaced by it.

  * `<App>.Notifications` — the Ash domain *and* the facade (`trigger/3`,
    `feed/2`, `unread_count/1`, `mark_read/2`, `mark_all_read/1`, `archive/2`,
    `preferences/1`, `set_preference/4`, and an organization's Slack connection:
    `slack_connection/1`, `connect_slack/3`, `disconnect_slack/2`), registered in
    `config :<app>, ash_domains`,
  * `Notification`, `Preference` and `SlackWebhook` resources (tables `notifications`,
    `notification_preferences` and `notification_slack_webhooks`; the webhook URL is
    encrypted with `<App>.Vault`),
  * `Catalog` — the keys users can mute,
  * `Recipients` — who a notification reaches: the facade resolves the recipients a
    caller gave (users, addresses, organizations) into targets, and the adapter
    delivers to each,
  * `Adapter` (behaviour), `Adapters.Local`, which stores in-app notifications, applies
    per-key channel rules, enqueues email and Slack, and `Adapters.Knock`, which hands
    everything to Knock; `NOTIFICATIONS_ADAPTER` picks one,
  * `Slack` — the webhook check, the message text and the post,
  * `Workers.SendEmail`, `Workers.SendSlack` and `Workers.TriggerKnock` — the Oban jobs,
    on a `notifications` queue added to `config :<app>, Oban, queues:`,
  * `<App>Web.LiveNotifications` — the `on_mount` hook behind the live unread badge,
  * the Slack card on the notification settings page, and tests for the facade, the
    Knock adapter and the page,
  * `config :<app>, mail_from:` and `:notifications` in `config/runtime.exs`.

  `upgrade/2` brings a project generated before Slack to this generation
  (`mix tinderbox.gen.slack`).
  """

  alias Tinderbox.Gen
  alias Tinderbox.Gen.Saas.FileDrop

  @spec apply(Igniter.t(), Tinderbox.Gen.Saas.assigns()) :: Igniter.t()
  def apply(igniter, assigns) do
    assigns = with_names(assigns)
    notifications = assigns[:notifications]

    igniter
    |> create_modules(notifications, assigns)
    |> Gen.create_modules(new_modules(assigns), assigns)
    |> register_domain(notifications, assigns)
    |> add_queue(assigns)
    |> Gen.append_to_runtime_exs(
      Gen.render_template("saas/notifications/runtime_config.exs.eex", assigns),
      Gen.runtime_configures?(assigns[:app], [:mail_from])
    )
    |> add_adapter_runtime(assigns)
    |> filter_webhook_url()
    |> add_tests(assigns, true)
  end

  @doc """
  Brings a project generated with `--stack saas` before Slack notifications to this
  generation: what `mix tinderbox.gen.slack` runs. Raises when the project is not a
  SaaS project, already has Slack, has no `<App>.Vault`, or has edited the modules
  that change together (unless `opts[:force]`).
  """
  @spec upgrade(Igniter.t(), keyword()) :: Igniter.t()
  def upgrade(igniter, opts) do
    {igniter, assigns} = Tinderbox.Gen.Saas.assigns(igniter, opts)
    assigns = with_names(assigns)
    notifications = assigns[:notifications]
    slack_webhook = Module.concat(notifications, "SlackWebhook")
    vault = assigns[:vault]

    igniter =
      FileDrop.require_saas!(igniter, assigns, "mix tinderbox.gen.slack adds Slack notifications")

    {slack?, igniter} = Igniter.Project.Module.module_exists(igniter, slack_webhook)

    if slack? do
      Mix.raise("#{inspect(slack_webhook)} already exists: this project has Slack notifications.")
    end

    {vault?, igniter} = Igniter.Project.Module.module_exists(igniter, vault)

    unless vault? do
      Mix.raise(
        "#{inspect(vault)} is missing: run mix tinderbox.gen.mfa first, " <>
          "it creates the vault that encrypts the webhook URL."
      )
    end

    {igniter, [core_a, core_b, core_c, page]} = compare(igniter, assigns)
    core = [core_a, core_b, core_c]
    force? = opts[:force] == true

    check_core!(core, notifications, force?)

    igniter = Enum.reduce(core, igniter, &replace(&2, &1, assigns))
    {igniter, live?} = upgrade_page(igniter, page, assigns, force?)

    igniter
    |> Gen.create_modules(new_modules(assigns), assigns)
    |> add_organization_recipients(assigns)
    |> add_adapter_runtime(assigns)
    |> filter_webhook_url()
    |> add_tests(assigns, live?)
    |> Ash.Igniter.codegen("add_slack")
    # Same reason as in `Tinderbox.Gen.Saas.generate/2`: Ash formats the migration
    # once, and `mix format --check-formatted` would fail on the fresh file.
    |> Igniter.add_task("format", ["priv/repo/migrations/*add_slack.exs"])
    |> Igniter.add_notice(
      "Slack notifications added: owners and admins connect their organization's channel " <>
        "at /settings/notifications. Run `mix ash.migrate`. Wherever your own code calls " <>
        "#{inspect(notifications)}.trigger/3 for an organization, put it in the recipients " <>
        "(`[organization | managers]`, or `%{organization_id: id}`). " <>
        "NOTIFICATIONS_ADAPTER=knock hands delivery to Knock (KNOCK_API_KEY, " <>
        "KNOCK_FEED_CHANNEL_ID, KNOCK_SLACK_CHANNEL_ID; see config/runtime.exs)."
    )
  end

  # The module names the templates and the generator share. The vault is the one
  # `Tinderbox.Gen.Saas.Mfa` creates; file order does not matter.
  defp with_names(assigns) do
    Keyword.merge(assigns,
      notifications: Module.concat(assigns[:prefix], "Notifications"),
      vault: Module.concat(assigns[:prefix], "Vault")
    )
  end

  # The modules this generation adds to the ones the first generation had.
  defp new_modules(assigns) do
    notifications = assigns[:notifications]

    [
      {Module.concat(notifications, "Recipients"), "saas/notifications/recipients.ex.eex"},
      {Module.concat(notifications, "SlackWebhook"), "saas/notifications/slack_webhook.ex.eex"},
      {Module.concat(notifications, "Slack"), "saas/notifications/slack.ex.eex"},
      {Module.concat([notifications, "Workers", "SendSlack"]),
       "saas/notifications/send_slack.ex.eex"},
      {Module.concat([notifications, "Adapters", "Knock"]),
       "saas/notifications/adapters/knock.ex.eex"},
      {Module.concat([notifications, "Workers", "TriggerKnock"]),
       "saas/notifications/trigger_knock.ex.eex"}
    ]
  end

  # `{module, new template, :missing | true | false}`: whether the module is still what
  # the first generation (the frozen `v1` templates) wrote. The three core modules first.
  defp compare(igniter, assigns) do
    notifications = assigns[:notifications]

    [
      {notifications, "notifications.ex.eex", "saas/notifications/notifications.ex.eex"},
      {Module.concat(notifications, "Adapter"), "adapter.ex.eex",
       "saas/notifications/adapter.ex.eex"},
      {Module.concat([notifications, "Adapters", "Local"]), "local.ex.eex",
       "saas/notifications/adapters/local.ex.eex"},
      {Module.concat(assigns[:web], "NotificationSettingsLive"),
       "notification_settings_live.ex.eex", "saas/web/live/notification_settings_live.ex.eex"}
    ]
    |> Enum.map_reduce(igniter, fn {module, v1, template}, igniter ->
      body = Gen.render_template("saas/notifications/v1/" <> v1, assigns)
      {igniter, state} = Gen.unchanged?(igniter, module, body)
      {{module, template, state}, igniter}
    end)
    |> then(fn {entries, igniter} -> {igniter, entries} end)
  end

  # The facade, the behaviour and the local adapter change signatures together: a
  # partial upgrade fails at runtime, so an edited one stops it before anything is written.
  defp check_core!(core, notifications, force?) do
    for {module, _template, :missing} <- core do
      Mix.raise(
        "#{inspect(module)} is missing: mix tinderbox.gen.slack upgrades the notification " <>
          "platform of a project generated with --stack saas."
      )
    end

    edited = for {module, _template, false} <- core, do: module

    if edited != [] and not force? do
      names = Enum.map_join(edited, ", ", &inspect/1)

      Mix.raise(
        "mix tinderbox.gen.slack replaces #{inspect(notifications)}, its Adapter and " <>
          "Adapters.Local together, and these were edited since they were generated: " <>
          "#{names}. Nothing was changed. Run it with --force to replace them anyway, " <>
          "then reapply your edits from git."
      )
    end
  end

  defp replace(igniter, {module, template, _state}, assigns) do
    Gen.replace_module(igniter, module, Gen.render_template(template, assigns), fn _current ->
      true
    end)
  end

  # The page is replaced when it is as generated, missing, or `--force`; an edited or
  # older one is left alone with a warning, and its test is not generated.
  defp upgrade_page(igniter, {module, _template, state} = page, assigns, force?) do
    if state == false and not force? do
      notifications = assigns[:notifications]

      igniter =
        Igniter.add_warning(
          igniter,
          "#{inspect(module)} is not the page tinderbox last generated (it was edited, or " <>
            "predates the UI kit), so it was left alone and has no Slack card. Owners and " <>
            "admins connect through #{inspect(notifications)}.connect_slack/3 and " <>
            "disconnect_slack/2; the card to copy is in tinderbox's " <>
            "priv/templates/saas/web/live/notification_settings_live.ex.eex. " <>
            "Its test was not generated."
        )

      {igniter, false}
    else
      {replace(igniter, page, assigns), true}
    end
  end

  # The organization-level `trigger/3` call sites: `{module, old, new, mark}`, where `mark`
  # is the fragment that proves the organization is a recipient already.
  defp add_organization_recipients(igniter, assigns) do
    accounts = assigns[:accounts]
    accounts_name = inspect(accounts)

    [
      {Module.concat([accounts, "Changes", "AcceptInvitation"]), "recipients: managers,",
       "recipients: [organization | managers],", "[organization | managers]"},
      {Module.concat([assigns[:prefix], "Billing", "Changes", "SyncSubscription"]),
       "recipients: #{accounts_name}.managers(organization.id),",
       "recipients: [organization | #{accounts_name}.managers(organization.id)],",
       "organization | #{accounts_name}.managers(organization.id)"},
      {Module.concat([accounts, "Changes", "NotifyManagers"]),
       "recipients: Accounts.managers(record.organization_id),",
       "recipients: [%{organization_id: record.organization_id} | " <>
         "Accounts.managers(record.organization_id)],",
       "%{organization_id: record.organization_id} | Accounts.managers(record.organization_id)"}
    ]
    |> Enum.reduce(igniter, fn {module, old, new, mark}, igniter ->
      Gen.rewrite_module(igniter, module, fn content ->
        cond do
          String.contains?(content, mark) ->
            {:ok, content}

          String.contains?(content, old) ->
            {:ok, String.replace(content, old, new)}

          true ->
            {:warning,
             "Could not add the organization to the recipients in #{inspect(module)}: put it " <>
               "there by hand (`recipients: [organization | managers]`), or what it notifies " <>
               "does not reach Slack."}
        end
      end)
    end)
  end

  defp add_adapter_runtime(igniter, assigns) do
    Gen.append_to_runtime_exs(
      igniter,
      Gen.render_template("saas/notifications/adapter_runtime.exs.eex", assigns),
      Gen.runtime_contains?("NOTIFICATIONS_ADAPTER")
    )
  end

  # The pasted webhook URL is a credential: keep it out of the LiveView event log.
  defp filter_webhook_url(igniter) do
    Igniter.Project.Config.configure(
      igniter,
      "config.exs",
      :phoenix,
      [:filter_parameters],
      ["password", "webhook_url"],
      updater: &Igniter.Code.List.append_new_to_list(&1, "webhook_url")
    )
  end

  # The settings page's test needs the page: `live?` is false when an older page was kept.
  defp add_tests(igniter, assigns, live?) do
    app = assigns[:app]

    live_test =
      if live? do
        [
          {"test/#{app}_web/live/notification_settings_live_test.exs",
           "notification_settings_live_test.exs.eex"}
        ]
      else
        []
      end

    [
      {"test/#{app}/notifications_test.exs", "notifications_test.exs.eex"},
      {"test/#{app}/notifications/knock_test.exs", "knock_test.exs.eex"}
      | live_test
    ]
    |> Enum.reduce(igniter, fn {path, template}, igniter ->
      Igniter.create_new_file(
        igniter,
        path,
        Gen.render_template("saas/notifications/" <> template, assigns)
      )
    end)
  end

  defp create_modules(igniter, notifications, assigns) do
    modules = [
      {notifications, "saas/notifications/notifications.ex.eex"},
      {Module.concat(notifications, "Notification"), "saas/notifications/notification.ex.eex"},
      {Module.concat(notifications, "Preference"), "saas/notifications/preference.ex.eex"},
      {Module.concat(notifications, "Catalog"), "saas/notifications/catalog.ex.eex"},
      {Module.concat(notifications, "Adapter"), "saas/notifications/adapter.ex.eex"},
      {Module.concat([notifications, "Adapters", "Local"]),
       "saas/notifications/adapters/local.ex.eex"},
      {Module.concat([notifications, "Workers", "SendEmail"]),
       "saas/notifications/send_email.ex.eex"},
      {Module.concat(assigns[:web], "LiveNotifications"),
       "saas/notifications/live_notifications.ex.eex"}
    ]

    Gen.create_modules(igniter, modules, assigns)
  end

  defp register_domain(igniter, notifications, assigns) do
    Igniter.Project.Config.configure(
      igniter,
      "config.exs",
      assigns[:app],
      [:ash_domains],
      [notifications],
      updater: fn zipper -> Igniter.Code.List.prepend_new_to_list(zipper, notifications) end
    )
  end

  # Adds `notifications: 10` to the Oban queues the Oban installer configured,
  # keeping whatever else is there.
  defp add_queue(igniter, assigns) do
    Igniter.Project.Config.configure(
      igniter,
      "config.exs",
      assigns[:app],
      [Oban, :queues],
      [notifications: 10],
      updater: fn zipper ->
        Igniter.Code.Keyword.set_keyword_key(zipper, :notifications, 10, fn queue ->
          {:ok, queue}
        end)
      end
    )
  end
end
