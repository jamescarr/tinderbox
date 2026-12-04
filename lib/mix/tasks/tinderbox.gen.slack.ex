defmodule Mix.Tasks.Tinderbox.Gen.Slack do
  @shortdoc "Adds Slack notifications and the Knock adapter to a project generated with --stack saas"

  @moduledoc """
  Brings a project generated with `--stack saas` before Slack notifications to the
  generation a new `--stack saas` project has:

  * a Slack connection per organization: owners and admins paste an incoming-webhook URL
    at `/settings/notifications`, and what the organization is notified of is posted to that
    channel; the URL is stored encrypted (`<App>.Vault`) and never travels in a job,
  * organizations as recipients: `<App>.Notifications.trigger/3` takes an organization or
    `%{organization_id: id}`, resolved by `<App>.Notifications.Recipients`; the invitation,
    billing and `NotifyManagers` call sites notify the organization too,
  * a Knock adapter, `<App>.Notifications.Adapters.Knock`, selected with
    `NOTIFICATIONS_ADAPTER=knock` (`KNOCK_API_KEY`, `KNOCK_FEED_CHANNEL_ID`,
    `KNOCK_SLACK_CHANNEL_ID`; see `config/runtime.exs`),
  * a migration (`*_add_slack.exs`), and tests for the facade, the Knock adapter and the page.

  It requires `<App>.Vault`, which `mix tinderbox.gen.mfa` creates: run that first in a
  project without two-factor authentication.

  `<App>.Notifications`, its `Adapter` and `Adapters.Local` change signatures together, so
  they are replaced together, and only while none of them was edited since they were
  generated. An edited one stops the task before anything is written; `--force` replaces
  them anyway (reapply your edits from git afterwards). The settings page is replaced when
  it is as generated; an edited one, or one that predates the UI kit, is left alone with a
  warning that says where the Slack card is, and its test is not generated.

  Run it in the project, after adding the tinderbox path dependency back (the install
  notice of `--stack saas` says how), then remove the dependency again:

  ```sh
  mix tinderbox.gen.slack
  mix ash.migrate
  ```

  It refuses a project that is not a `--stack saas` project, and one that has
  `<App>.Notifications.SlackWebhook` already.
  """

  use Igniter.Mix.Task

  @impl Igniter.Mix.Task
  def info(_argv, _source) do
    %Igniter.Mix.Task.Info{
      group: :tinderbox,
      example: "mix tinderbox.gen.slack",
      schema: [yes: :boolean, force: :boolean]
    }
  end

  @impl Igniter.Mix.Task
  def igniter(igniter) do
    Tinderbox.Gen.Saas.Notifications.upgrade(igniter, igniter.args.options)
  end
end
