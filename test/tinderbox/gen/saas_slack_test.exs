defmodule Tinderbox.Gen.SaasSlackTest do
  # The Ash domain list is read from the application env, which is global.
  use ExUnit.Case, async: false

  import Igniter.Test
  import Tinderbox.Test.SaasFixtures
  import Tinderbox.Test.SourceHelpers

  alias Tinderbox.Gen.Saas

  @notifications "lib/test/notifications.ex"
  @local "lib/test/notifications/adapters/local.ex"
  @page "lib/test_web/notification_settings_live.ex"
  @accept "lib/test/accounts/changes/accept_invitation.ex"
  @sync "lib/test/billing/changes/sync_subscription.ex"
  @notify "lib/test/accounts/changes/notify_managers.ex"
  @live_test "test/test_web/live/notification_settings_live_test.exs"

  setup_all do
    Application.put_env(:test, :ash_domains, [Test.Accounts])
    on_exit(fn -> Application.delete_env(:test, :ash_domains) end)

    fresh = Saas.apply(saas_project(), [])
    {:ok, fresh: fresh, old: previous(fresh)}
  end

  test "previous/1 builds the older generation", %{old: old} do
    assert_has(source(old, @accept), "recipients: managers,")
    assert_has(source(old, @notify), "recipients: Accounts.managers(record.organization_id),")

    sync = source(old, @sync)
    assert_has(sync, "recipients: Test.Accounts.managers(organization.id),")

    assert [_first, _second] =
             Regex.scan(~r/recipients: Test\.Accounts\.managers\(organization\.id\),/, sync)

    refute_has(source(old, @accept), "[organization | managers]")
    refute_has(sync, "organization | Test.Accounts.managers(organization.id)")
    refute_has(source(old, @notify), "%{organization_id: record.organization_id}")
    refute_has(source(old, @notifications), "connect_slack")
  end

  describe "mix tinderbox.gen.slack" do
    test "refuses a project that is not a SaaS project" do
      assert_raise Mix.Error, ~r/--stack saas/, fn ->
        Igniter.compose_task(saas_project(), Mix.Tasks.Tinderbox.Gen.Slack, [])
      end
    end

    test "refuses a project that has it", %{fresh: fresh} do
      assert_raise Mix.Error, ~r/already exists: this project has Slack notifications/, fn ->
        Igniter.compose_task(fresh, Mix.Tasks.Tinderbox.Gen.Slack, [])
      end
    end

    test "refuses a project without the vault" do
      organization = "defmodule TestWeb.LiveOrganization do\nend\n"
      project = saas_project(files: [{"lib/test_web/live_organization.ex", organization}])

      assert_raise Mix.Error, ~r/Test.Vault is missing: run mix tinderbox.gen.mfa first/, fn ->
        Igniter.compose_task(project, Mix.Tasks.Tinderbox.Gen.Slack, [])
      end
    end

    test "upgrades the previous generation", %{fresh: fresh, old: old} do
      igniter = Igniter.compose_task(old, Mix.Tasks.Tinderbox.Gen.Slack, [])

      for path <- [
            @notifications,
            "lib/test/notifications/adapter.ex",
            @local,
            @page
          ] do
        assert Tinderbox.Gen.same_code?(source(igniter, path), source(fresh, path)),
               "#{path} is not what a new project has"
      end

      for path <- ~w(
            lib/test/notifications/recipients.ex
            lib/test/notifications/slack_webhook.ex
            lib/test/notifications/slack.ex
            lib/test/notifications/workers/send_slack.ex
            lib/test/notifications/adapters/knock.ex
            lib/test/notifications/workers/trigger_knock.ex
            test/test/notifications_test.exs
            test/test/notifications/knock_test.exs
          ) ++ [@live_test] do
        assert_creates(igniter, path)
      end

      assert_has(source(igniter, @accept), "[organization | managers]")

      assert_has(
        source(igniter, @sync),
        "organization | Test.Accounts.managers(organization.id)"
      )

      assert_has(
        source(igniter, @notify),
        "%{organization_id: record.organization_id} | Accounts.managers(record.organization_id)"
      )

      runtime = source(igniter, "config/runtime.exs")

      assert [_before, _after] =
               String.split(runtime, ~s[System.get_env("NOTIFICATIONS_ADAPTER", "local")])

      assert codegen?(igniter, "add_slack")

      codegen = Enum.find_index(igniter.tasks, &add_slack_codegen?/1)

      format =
        Enum.find_index(
          igniter.tasks,
          &match?({"format", ["priv/repo/migrations/*add_slack.exs"]}, &1)
        )

      assert codegen && format && format > codegen

      assert_has_notice(igniter, &(&1 =~ "Slack notifications added"))
      refute Enum.any?(igniter.warnings, &(&1 =~ ~r/left alone|Could not/))
    end

    test "an edited adapter stops it, --force replaces it", %{old: old} do
      edited = rewrite(old, @local, &String.replace(&1, "@feed_limit 50", "@feed_limit 51"))

      assert_raise Mix.Error,
                   ~r/edited since they were generated: Test.Notifications.Adapters.Local/,
                   fn -> Igniter.compose_task(edited, Mix.Tasks.Tinderbox.Gen.Slack, []) end

      igniter = Igniter.compose_task(edited, Mix.Tasks.Tinderbox.Gen.Slack, ["--force"])

      local = source(igniter, @local)
      assert_has(local, "def connect_slack(organization_id, url)")
      assert_has(local, "@feed_limit 50")
    end

    test "a settings page that is not the last generation is left alone", %{old: old} do
      edited = rewrite(old, @page, &String.replace(&1, "Notification settings", "Notifications"))

      igniter = Igniter.compose_task(edited, Mix.Tasks.Tinderbox.Gen.Slack, [])

      assert source(igniter, @page) == source(edited, @page)

      assert [_warning] =
               Enum.filter(igniter.warnings, &(&1 =~ ~r/left alone and has no Slack card/))

      refute_creates(igniter, @live_test)
      assert_creates(igniter, "test/test/notifications_test.exs")
      assert_creates(igniter, "test/test/notifications/knock_test.exs")

      forced = Igniter.compose_task(edited, Mix.Tasks.Tinderbox.Gen.Slack, ["--force"])

      assert_has(source(forced, @page), ~s(phx-submit="connect_slack"))
      assert_creates(forced, @live_test)
    end

    test "a call site it cannot find is reported", %{old: old} do
      edited =
        rewrite(
          old,
          @sync,
          &String.replace(
            &1,
            "recipients: Test.Accounts.managers(organization.id),",
            "recipients: managers(organization),"
          )
        )

      igniter = Igniter.compose_task(edited, Mix.Tasks.Tinderbox.Gen.Slack, [])

      assert [_warning] =
               Enum.filter(
                 igniter.warnings,
                 &(&1 =~
                     ~r/Could not add the organization to the recipients in Test.Billing.Changes.SyncSubscription/)
               )

      assert_has(source(igniter, @sync), "recipients: managers(organization),")
    end
  end

  # The project as the generation before Slack left it.
  defp previous(igniter) do
    {_igniter, assigns} = Saas.assigns(igniter, [])

    v1 = fn module, template ->
      "defmodule #{inspect(module)} do\n" <>
        Tinderbox.Gen.render_template("saas/notifications/v1/" <> template, assigns) <> "\nend\n"
    end

    managers =
      ~r/recipients: \[\s*%\{organization_id: record\.organization_id\} \| Accounts\.managers\(record\.organization_id\)\s*\],/

    igniter
    |> rewrite(@notifications, fn _ -> v1.(Test.Notifications, "notifications.ex.eex") end)
    |> rewrite("lib/test/notifications/adapter.ex", fn _ ->
      v1.(Test.Notifications.Adapter, "adapter.ex.eex")
    end)
    |> rewrite(@local, fn _ -> v1.(Test.Notifications.Adapters.Local, "local.ex.eex") end)
    |> rewrite(@page, fn _ ->
      v1.(TestWeb.NotificationSettingsLive, "notification_settings_live.ex.eex")
    end)
    |> rewrite(
      @accept,
      &String.replace(&1, "recipients: [organization | managers],", "recipients: managers,")
    )
    |> rewrite(
      @sync,
      &String.replace(
        &1,
        "recipients: [organization | Test.Accounts.managers(organization.id)],",
        "recipients: Test.Accounts.managers(organization.id),"
      )
    )
    |> rewrite(
      @notify,
      &Regex.replace(managers, &1, "recipients: Accounts.managers(record.organization_id),")
    )
    |> rewrite("config/runtime.exs", fn _ -> "import Config\n" end)
    |> then(fn igniter ->
      Enum.reduce(
        ~w(lib/test/notifications/recipients.ex
           lib/test/notifications/slack_webhook.ex
           lib/test/notifications/slack.ex
           lib/test/notifications/workers/send_slack.ex
           lib/test/notifications/adapters/knock.ex
           lib/test/notifications/workers/trigger_knock.ex
           test/test/notifications_test.exs
           test/test/notifications/knock_test.exs
           test/test_web/live/notification_settings_live_test.exs),
        igniter,
        &Igniter.rm(&2, &1)
      )
    end)
  end

  defp rewrite(igniter, path, fun) do
    igniter = Igniter.include_existing_file(igniter, path)

    Igniter.update_file(igniter, path, fn source ->
      Rewrite.Source.update(source, :content, fun.(Rewrite.Source.get(source, :content)))
    end)
  end

  defp codegen?(igniter, name), do: Enum.any?(igniter.tasks, &add_codegen?(&1, name))

  defp add_slack_codegen?(task), do: add_codegen?(task, "add_slack")

  defp add_codegen?({"ash.codegen", [codegen | _]}, name), do: codegen =~ name
  defp add_codegen?(_task, _name), do: false
end
