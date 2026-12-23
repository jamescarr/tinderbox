defmodule Tinderbox.Gen.Saas.Handover do
  @moduledoc """
  A deploy that is not felt: the jobs a stopping machine could not finish are handed to
  the machines that stay, instead of waiting for Lifeline to rescue them two hours later.

  * `ObanHandover` (`jamescarr/oban_handover`) is a child of the application, listed
    right after the repo and so before `Oban`: children stop in reverse order, so it stops
    after Oban and writes what Oban's stop hands it, the jobs that were still running
    when the grace period ran out.
  * `Oban` moves to after the endpoint. A stopping machine stops fetching jobs, waits for
    the running ones while its pages are still connected and hear what finishes, hands the
    rest over, and only then drains its sockets.
  * `fly.toml` gets `kill_timeout = 60` under `kill_signal`: Fly's default is 5 seconds,
    shorter than Oban's 15-second grace, so the shutdown the handover listens for would
    never happen.

  The cost of the new order: for the moment between the endpoint and Oban starting at boot,
  a request that enqueues a job raises.

  Every edit is guarded, so applying twice changes nothing; an anchor a customized file
  lacks is reported as a warning that says what to do by hand.
  `mix tinderbox.gen.handover` brings a project generated before this to the same state
  (`upgrade/2`).
  """

  alias Tinderbox.Gen
  alias Tinderbox.Gen.Saas.Edits
  alias Tinderbox.Gen.Saas.FileDrop

  @handover_comment "# Before Oban, so it stops after Oban and writes what Oban's stop hands it."

  @oban_comment [
    "# Children stop in reverse order, so a stopping machine stops fetching jobs,",
    "# waits 15 seconds for the running ones while its pages are still connected",
    "# and hear what finishes, hands the rest over, and only then drains its",
    "# sockets: the pages reconnect to the new release and read the current state."
  ]

  @kill_timeout_block """
  # A stopping machine gives Oban 15 seconds for its running jobs, then drains its
  # sockets and requests. Fly's default of 5 seconds would kill it before that.
  kill_timeout = 60
  """

  @doc "The packages the generated code uses."
  @spec deps() :: [{atom(), keyword()}]
  def deps, do: [{:oban_handover, [github: "jamescarr/oban_handover", tag: "v0.1.1"]}]

  @doc """
  Starts `ObanHandover` before `Oban` and `Oban` after the endpoint. Every step is
  idempotent; it is what a new project runs, and what `upgrade/2` ends with.
  """
  @spec apply(Igniter.t(), Tinderbox.Gen.Saas.assigns()) :: Igniter.t()
  def apply(igniter, assigns) do
    application = Module.concat(assigns[:prefix], "Application")

    igniter
    |> Edits.add_child_after(application, ObanHandover, "ObanHandover", assigns[:repo])
    |> Edits.move_child_after(application, Oban, assigns[:endpoint])
    |> Gen.rewrite_module(application, &comment/1)
  end

  @doc """
  Brings a project generated with `--stack saas` before the job handover to this
  generation: what `mix tinderbox.gen.handover` runs. Raises when the project is not a
  SaaS project, or already starts `ObanHandover`.
  """
  @spec upgrade(Igniter.t(), keyword()) :: Igniter.t()
  def upgrade(igniter, opts) do
    {igniter, assigns} = Tinderbox.Gen.Saas.assigns(igniter, opts)
    application = Module.concat(assigns[:prefix], "Application")

    igniter =
      FileDrop.require_saas!(
        igniter,
        assigns,
        "mix tinderbox.gen.handover adds the job handover"
      )

    {igniter, handover?} = Edits.source_contains?(igniter, application, "ObanHandover")

    if handover? do
      Mix.raise(
        "#{inspect(application)} already starts ObanHandover: this project hands its jobs over."
      )
    end

    deps()
    |> Enum.reduce(igniter, &Igniter.Project.Deps.add_dep(&2, &1, on_exists: :skip))
    |> __MODULE__.apply(assigns)
    |> add_kill_timeout()
    |> Igniter.add_notice(notice())
  end

  @doc false
  @spec notice() :: String.t()
  def notice do
    "Jobs a stopping machine could not finish are handed to the machines that stay " <>
      "(ObanHandover), Oban now stops before the endpoint, and fly.toml gives a stopping " <>
      "machine 60 seconds. Run `mix deps.get`. A project that deploys elsewhere needs the " <>
      "same 60 seconds from its platform. Nothing to migrate."
  end

  @doc false
  # `fly.toml` as `Deploy` writes it, for a project that has it: the line goes under
  # `kill_signal`, which is a top-level key and so above the first table.
  @spec add_kill_timeout(Igniter.t()) :: Igniter.t()
  def add_kill_timeout(igniter) do
    if Igniter.exists?(igniter, "fly.toml") do
      Gen.update_file(igniter, "fly.toml", fn content ->
        kill_signal = ~r/^kill_signal = .*\n/m

        cond do
          Regex.match?(~r/^kill_timeout\s*=/m, content) ->
            {:ok, content}

          Regex.match?(kill_signal, content) ->
            {:ok,
             Regex.replace(kill_signal, content, "\\0" <> @kill_timeout_block, global: false)}

          true ->
            {:warning,
             "fly.toml has no `kill_signal` line; add `kill_timeout = 60` above its first " <>
               "table by hand, so a stopping machine has Oban's 15 seconds."}
        end
      end)
    else
      igniter
    end
  end

  # A text edit: Sourceror places the comment of an inserted node by line number, which
  # put it above the repo's line. Missing anchors were warned about by the edits before.
  defp comment(content) do
    if String.contains?(content, @handover_comment) do
      {:ok, content}
    else
      with with_handover when is_binary(with_handover) <-
             Edits.insert_line(content, "ObanHandover,", @handover_comment, :before),
           with_oban when is_binary(with_oban) <- insert_oban_comment(with_handover) do
        {:ok, with_oban}
      else
        nil -> {:ok, content}
      end
    end
  end

  defp insert_oban_comment(content) do
    Enum.reduce_while(@oban_comment, content, fn line, content ->
      case Edits.insert_line(content, "{Oban,", line, :before) do
        nil -> {:halt, nil}
        updated -> {:cont, updated}
      end
    end)
  end
end
