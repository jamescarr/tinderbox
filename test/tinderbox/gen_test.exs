defmodule Tinderbox.GenTest do
  use ExUnit.Case, async: true

  import Igniter.Test

  alias Tinderbox.Gen

  describe "ignore/2" do
    test "appends the lines a .gitignore is missing" do
      gitignore = test_project() |> Gen.ignore([".env", ".mise.local.toml"]) |> gitignore()

      assert gitignore =~ ~r/^\.env$/m
      assert gitignore =~ ~r/^\.mise\.local\.toml$/m
    end

    test "keeps what was already there" do
      original = "/_build/\n/deps/\n*.ez\n"

      gitignore =
        test_project(files: %{".gitignore" => original}) |> Gen.ignore([".env"]) |> gitignore()

      assert String.starts_with?(gitignore, original)
    end

    test "is safe to re-run: no line is added twice" do
      gitignore =
        test_project()
        |> Gen.ignore([".env", ".mise.local.toml"])
        |> Gen.ignore([".env", ".mise.local.toml"])
        |> gitignore()

      assert count(gitignore, ~r/^\.env$/m) == 1
      assert count(gitignore, ~r/^\.mise\.local\.toml$/m) == 1
    end

    test "starts a new line when the file does not end with one" do
      gitignore =
        test_project(files: %{".gitignore" => "/_build/"})
        |> Gen.ignore([".env"])
        |> gitignore()

      assert gitignore == "/_build/\n.env\n"
    end
  end

  describe "same_code?/2" do
    test "formatting does not matter" do
      assert Gen.same_code?("foo(a, [b: 1])\n", "foo a,\n  b: 1\n")
    end

    test "whitespace inside a ~H template does not matter" do
      spread =
        "def render(assigns) do\n  ~H\"\"\"\n  <div class=\"a\">\n    {@x}\n  </div>\n  \"\"\"\nend\n"

      tight = "def render(assigns) do\n  ~H\"\"\"\n  <div class=\"a\">{@x}</div>\n  \"\"\"\nend\n"

      assert Gen.same_code?(spread, tight)
    end

    test "comments do not count" do
      assert Gen.same_code?("def a, do: 1", "# note\ndef a do\n  1\nend")
    end

    test "different code is different" do
      refute Gen.same_code?("def a, do: 1", "def a, do: 2")
    end

    test "source that does not parse is never the same" do
      refute Gen.same_code?("def a do", "def a do")
    end
  end

  describe "unchanged?/3" do
    setup do
      files = %{"lib/test/thing.ex" => "defmodule Test.Thing do\n  def a, do: 1\nend\n"}
      {:ok, igniter: test_project(files: files)}
    end

    test "is true while the module is still the body", %{igniter: igniter} do
      assert {_igniter, true} = Gen.unchanged?(igniter, Test.Thing, "def a do\n  1\nend")
    end

    test "is false once it differs", %{igniter: igniter} do
      assert {_igniter, false} = Gen.unchanged?(igniter, Test.Thing, "def a, do: 2")
    end

    test "is :missing for a module the project does not have", %{igniter: igniter} do
      assert {_igniter, :missing} = Gen.unchanged?(igniter, Test.Other, "def a, do: 1")
    end
  end

  describe "next_steps/3" do
    test "points at mise by default, and names what it runs" do
      assert Gen.next_steps(:api, []) =~ "mise trust && mise run dev"
      assert Gen.next_steps(:api, []) =~ "mix phx.server"
      assert Gen.next_steps(:worker, []) =~ "mix run --no-halt"
      assert Gen.next_steps(:worker, []) =~ "mise run health"
    end

    test "falls back to compose, then to nothing, as the generated tooling shrinks" do
      assert Gen.next_steps(:api, mise: false) =~
               "docker compose up -d --wait && cp .env.example .env && . ./.env && mix ash.setup && mix phx.server"

      assert Gen.next_steps(:api, mise: false, compose: false) ==
               "Next: mix ash.setup && mix phx.server"
    end

    test "does not promise services when compose was skipped" do
      assert Gen.next_steps(:api, compose: false) =~ "sets up the database"
      refute Gen.next_steps(:api, compose: false) =~ "starts the services"
    end

    test "the SaaS stack's next step after the services is the concept" do
      assert Gen.next_steps(:saas, [], :acme) =~
               "then edit concept.exs and run `mise exec -- mix acme.gen.concept`; `mise tasks`"

      assert Gen.next_steps(:saas, [mise: false], :acme) =~ "run `mix acme.gen.concept`"
      refute Gen.next_steps(:api, [], :acme) =~ "concept"
    end
  end

  defp gitignore(igniter) do
    igniter.rewrite
    |> Rewrite.source!(".gitignore")
    |> Rewrite.Source.get(:content)
  end

  defp count(string, regex), do: regex |> Regex.scan(string) |> length()
end
