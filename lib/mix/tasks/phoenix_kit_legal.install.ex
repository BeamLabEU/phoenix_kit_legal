defmodule Mix.Tasks.PhoenixKitLegal.Install do
  @moduledoc """
  Installs PhoenixKitLegal into a Phoenix application.

  Automatically patches three files in the host application:

  1. `lib/**/endpoint.ex` — adds `Plug.Static` to serve consent JS assets
  2. `assets/css/app.css` — adds Tailwind `@source` for legal component classes
  3. `assets/js/app.js` — adds consent JS import (side-effect IIFE)

  Routes are wired automatically via `phoenix_kit_routes()`.
  Migrations run via `mix phoenix_kit.update`.

  ## Usage

      mix phoenix_kit_legal.install

  This task is idempotent — safe to run multiple times.
  """

  use Mix.Task

  @shortdoc "Install PhoenixKitLegal into a Phoenix application"

  @css_source_directive ~s(@source "../../deps/phoenix_kit_legal";)
  @css_source_pattern ~r/@source\s+["'][^"']*phoenix_kit_legal["']/

  @app_js_import ~s(import "../../deps/phoenix_kit_legal/priv/static/assets/phoenix_kit_consent.js")
  @app_js_pattern ~r/phoenix_kit_legal\/priv\/static\/assets\/phoenix_kit_consent/

  @static_plug_snippet """
    plug Plug.Static,
      at: "/phoenix_kit_legal",
      from: {:phoenix_kit_legal, "priv/static"},
      gzip: false
  """

  @impl Mix.Task
  def run(_argv) do
    Mix.shell().info("Installing PhoenixKitLegal...")

    patch_endpoint()
    patch_css()
    patch_app_js()
    print_next_steps()

    Mix.shell().info("\nPhoenixKitLegal installed successfully!")
  end

  @doc false
  def patch_endpoint do
    case find_endpoint_files() do
      [] ->
        Mix.shell().info("  [skip] No endpoint.ex files found.")

      files ->
        Enum.each(files, &insert_plug_static/1)
    end
  end

  @doc false
  def insert_plug_static(path) do
    content = File.read!(path)

    if String.contains?(content, "phoenix_kit_legal") do
      # Already patched — idempotent
      Mix.shell().info("  [skip] #{path} already has Plug.Static for phoenix_kit_legal.")
    else
      case find_insertion_point(content) do
        {:ok, patched} ->
          File.write!(path, patched)
          Mix.shell().info("  [ok]   Patched #{path} with Plug.Static for /phoenix_kit_legal.")

        :error ->
          Mix.shell().info(
            "  [warn] Could not find insertion point in #{path}. Please add manually:\n" <>
              @static_plug_snippet
          )
      end
    end
  end

  # Insert after the last `plug Plug.Static` block in the file.
  # If no Plug.Static exists, insert before `plug :router` or end of `def endpoint` block.
  defp find_insertion_point(content) do
    # Try to find the last occurrence of `plug Plug.Static`
    case last_plug_static_position(content) do
      {:ok, pos} ->
        patched =
          binary_part(content, 0, pos) <>
            @static_plug_snippet <> binary_part(content, pos, byte_size(content) - pos)

        {:ok, patched}

      :none ->
        # Fall back: insert before `plug :router`
        case find_router_plug_position(content) do
          {:ok, pos} ->
            patched =
              binary_part(content, 0, pos) <>
                @static_plug_snippet <> binary_part(content, pos, byte_size(content) - pos)

            {:ok, patched}

          :none ->
            :error
        end
    end
  end

  # Returns the byte position AFTER the last `plug Plug.Static` block ends.
  # Scans forward from the plug line while lines are indented continuation lines
  # (not starting a new `plug` or `end` keyword).
  defp last_plug_static_position(content) do
    lines = String.split(content, "\n", trim: false)

    lines
    |> Enum.with_index()
    |> Enum.filter(fn {line, _i} -> String.match?(line, ~r/^\s*plug\s+Plug\.Static/) end)
    |> case do
      [] ->
        :none

      matches ->
        {_line, last_idx} = List.last(matches)
        end_idx = find_block_end(lines, last_idx)
        # Position after the last line of the block (after its newline)
        pos = line_start_position(content, end_idx + 1)
        {:ok, pos}
    end
  end

  # Scans forward from start_idx while lines look like continuation lines
  # (indented and not starting a new top-level keyword).
  defp find_block_end(lines, start_idx) do
    total = length(lines)
    start_line = Enum.at(lines, start_idx)
    base_indent = leading_spaces(start_line)

    Enum.reduce_while((start_idx + 1)..(total - 1), start_idx, fn i, last ->
      line = Enum.at(lines, i)

      cond do
        # blank line — block ended
        String.trim(line) == "" -> {:halt, last}
        # less or equal indentation — new statement at same/outer level
        leading_spaces(line) <= base_indent -> {:halt, last}
        # continuation line
        true -> {:cont, i}
      end
    end)
  end

  defp leading_spaces(line) do
    line
    |> String.graphemes()
    |> Enum.take_while(&(&1 == " "))
    |> length()
  end

  # Returns byte position of the `plug :router` line
  defp find_router_plug_position(content) do
    lines = String.split(content, "\n", trim: false)

    lines
    |> Enum.with_index()
    |> Enum.find(fn {line, _i} -> String.match?(line, ~r/^\s*plug\s+:router/) end)
    |> case do
      nil -> :none
      {_line, idx} -> {:ok, line_start_position(content, idx)}
    end
  end

  # Returns the byte offset of the start of the Nth line (0-indexed)
  defp line_start_position(content, line_index) do
    content
    |> String.split("\n", trim: false)
    |> Enum.take(line_index)
    |> Enum.map(&(byte_size(&1) + 1))
    |> Enum.sum()
  end

  defp find_endpoint_files do
    Path.wildcard("lib/**/endpoint.ex")
  end

  @doc false
  def insert_css_source(content) do
    if String.match?(content, @css_source_pattern) do
      content
    else
      insert_after_last_source(content)
    end
  end

  defp insert_after_last_source(content) do
    lines = String.split(content, "\n")

    last_source =
      lines
      |> Enum.with_index()
      |> Enum.reverse()
      |> Enum.find(fn {line, _i} -> String.match?(line, ~r/^@source\s+/) end)

    case last_source do
      {_line, idx} ->
        {before, rest} = Enum.split(lines, idx + 1)
        Enum.join(before ++ [@css_source_directive] ++ rest, "\n")

      nil ->
        last_import =
          lines
          |> Enum.with_index()
          |> Enum.reverse()
          |> Enum.find(fn {line, _i} -> String.match?(line, ~r/^@import\s+/) end)

        case last_import do
          {_line, idx} ->
            {before, rest} = Enum.split(lines, idx + 1)
            Enum.join(before ++ [@css_source_directive] ++ rest, "\n")

          nil ->
            @css_source_directive <> "\n" <> content
        end
    end
  end

  defp patch_css do
    if File.exists?("assets/tailwind.config.js") do
      Mix.shell().info("  ⚠  Tailwind v3 detected (tailwind.config.js found).")
      Mix.shell().info("     Add manually to tailwind.config.js content array:")
      Mix.shell().info(~s(     "../deps/phoenix_kit_legal/**/*.ex"))
    else
      css_paths = ["assets/css/app.css", "priv/static/assets/app.css", "assets/app.css"]

      case Enum.find(css_paths, &File.exists?/1) do
        nil -> Mix.shell().info("  ⚠  Could not find app.css — add @source manually.")
        path -> patch_css_file(path)
      end
    end
  end

  defp patch_css_file(path) do
    content = File.read!(path)
    updated = insert_css_source(content)

    if updated == content do
      Mix.shell().info("  ✓ app.css already has @source for phoenix_kit_legal")
    else
      File.write!(path, updated)
      Mix.shell().info("  ✓ Added @source directive to #{path}")
    end
  end

  @doc false
  def insert_app_js_import(content) do
    if String.match?(content, @app_js_pattern) do
      content
    else
      insert_after_phoenix_kit_import(content)
    end
  end

  defp insert_after_phoenix_kit_import(content) do
    lines = String.split(content, "\n")

    pk_import_index =
      lines
      |> Enum.with_index()
      |> Enum.find(fn {line, _i} ->
        String.contains?(line, "phoenix_kit/priv/static/assets/phoenix_kit.js")
      end)

    case pk_import_index do
      {_line, idx} ->
        {before, rest} = Enum.split(lines, idx + 1)
        Enum.join(before ++ [@app_js_import] ++ rest, "\n")

      nil ->
        last_import =
          lines
          |> Enum.with_index()
          |> Enum.reverse()
          |> Enum.find(fn {line, _i} -> String.match?(line, ~r/^import\s+/) end)

        case last_import do
          {_line, idx} ->
            {before, rest} = Enum.split(lines, idx + 1)
            Enum.join(before ++ [@app_js_import] ++ rest, "\n")

          nil ->
            content <> "\n" <> @app_js_import
        end
    end
  end

  defp patch_app_js do
    js_paths = ["assets/js/app.js", "assets/js/app.ts"]

    case Enum.find(js_paths, &File.exists?/1) do
      nil ->
        Mix.shell().info("  ⚠  Could not find assets/js/app.js — add import manually.")

      path ->
        content = File.read!(path)
        updated = insert_app_js_import(content)

        if updated == content do
          Mix.shell().info("  ✓ app.js already imports phoenix_kit_consent")
        else
          File.write!(path, updated)
          Mix.shell().info("  ✓ Added phoenix_kit_consent import to #{path}")
        end
    end
  end

  defp print_next_steps do
    Mix.shell().info("""

    ── Next steps ────────────────────────────────────────────────────────────────

    1. Apply the consent_logs migration:

         mix phoenix_kit.update

    2. Merge PhoenixKitHooks into your LiveSocket hooks map in assets/js/app.js:

         let liveSocket = new LiveSocket("/live", Socket, {
           hooks: { ...Hooks, ...window.PhoenixKitHooks },
           // ...
         })

       This wires the CookieConsent LiveView hook so the widget initializes on
       mount instead of falling back to DOMContentLoaded.

    3. Add the CookieConsent component to your root layout (only for layouts
       not rendered through PhoenixKit's own layouts, which include it):

         <%= if PhoenixKit.Modules.Legal.consent_widget_enabled?() do %>
           <% config = PhoenixKit.Modules.Legal.get_consent_widget_config() %>
           <PhoenixKit.Modules.Legal.CookieConsent.cookie_consent
             frameworks={config.frameworks}
             consent_mode={config.consent_mode}
             icon_position={config.icon_position}
             policy_version={config.policy_version}
             google_consent_mode={config.google_consent_mode}
             legal_links={config.legal_links}
             legal_index_url={config.legal_index_url}
             phoenix_kit_current_scope={@phoenix_kit_current_scope}
           />
         <% end %>

       The `phoenix_kit_current_scope` attribute is recommended (not required).
       Omitting it is safe — the widget will render for all visitors — but
       without it the "Hide for authenticated users" setting in Admin → Legal
       has no effect, since the widget has no way to know who the user is.

    4. Enable the Legal module in Admin → Modules.
       Routes and admin settings are wired automatically via phoenix_kit_routes().

    ──────────────────────────────────────────────────────────────────────────────
    """)
  end
end
