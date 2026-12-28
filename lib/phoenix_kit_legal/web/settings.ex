defmodule PhoenixKitWeb.Live.Modules.Legal.Settings do
  @moduledoc """
  LiveView for Legal module settings and page generation.

  Route: {prefix}/admin/settings/legal

  Sections:
  1. Module enable/disable (with the Publishing dependency check)
  2. Compliance framework selection
  3. Company information form
  4. DPO contact form
  5. Page generation controls
  6. Generated pages list
  """
  use PhoenixKitWeb, :live_view
  use Gettext, backend: PhoenixKit.Modules.Legal.Gettext

  require Logger

  alias PhoenixKit.Modules.Legal
  alias PhoenixKit.Modules.Legal.Consent
  alias PhoenixKit.Modules.Legal.DataCollection
  alias PhoenixKit.Modules.Legal.PageStore
  alias PhoenixKit.Settings
  alias PhoenixKit.Utils.Routes

  @impl true
  def mount(_params, _session, socket) do
    config = Legal.get_config()
    widget_config = Legal.get_consent_widget_config()

    # Get data for preview and import functionality
    company_info = config.company_info
    site_url = Settings.get_setting("site_url", "")
    from_email = Settings.get_setting("from_email", "")
    company_country_name = get_country_name(company_info["country"])
    company_address_formatted = format_company_address_oneline(company_info)

    socket =
      socket
      |> assign(:project_title, Settings.get_project_title())
      |> assign(:page_title, gettext("Legal"))
      |> assign(:page_section, gettext("Settings"))
      |> assign(
        :page_section_path,
        Routes.path("/admin/settings", locale: socket.assigns[:current_locale_base])
      )
      |> assign(
        :current_path,
        Routes.path("/admin/settings/legal", locale: socket.assigns[:current_locale_base])
      )
      |> assign(:publishing_enabled, config.publishing_enabled)
      |> assign(:publishing_installed, config.publishing_installed)
      |> assign(:legal_enabled, config.enabled)
      |> assign(:available_frameworks, Legal.available_frameworks())
      |> assign(:available_page_types, Legal.available_page_types())
      |> assign(:selected_frameworks, config.frameworks)
      |> assign(:company_info, company_info)
      |> assign(:company_country_name, company_country_name)
      |> assign(:site_url, site_url)
      |> assign(:from_email, from_email)
      |> assign(:company_address_formatted, company_address_formatted)
      |> assign(:dpo_contact, config.dpo_contact)
      |> assign(:generated_pages, config.generated_pages)
      |> assign(:generating, false)
      # Consent widget assigns (Phase 2)
      |> assign(:consent_widget_enabled, widget_config.enabled)
      |> assign(:consent_mode, widget_config.consent_mode)
      |> assign(:hide_for_authenticated, Legal.hide_for_authenticated?())
      |> assign(:icon_position, widget_config.icon_position)
      |> assign(:policy_version, widget_config.policy_version)
      |> assign(:google_consent_mode, widget_config.google_consent_mode)
      |> assign(:show_consent_icon, widget_config.show_icon)
      |> assign(:unpublished_pages, Legal.get_unpublished_required_pages())
      |> assign(:enabled_languages, publishing_module_languages())
      |> assign(:selected_generation_language, default_language())
      |> assign(:legal_diagnosis, Legal.diagnose_legal_pages())
      |> assign_consent_record()
      |> assign_collection()

    {:ok, socket}
  end

  @impl true
  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  @impl true
  def handle_event("toggle_framework", %{"id" => framework_id}, socket) do
    # From the setting itself, not the mount-time assign or this node's cache:
    # another admin may have changed the list since this page opened.
    current = Legal.get_selected_frameworks(fresh: true)

    updated =
      if framework_id in current do
        List.delete(current, framework_id)
      else
        [framework_id | current]
      end

    case Legal.set_frameworks(updated, actor_opts(socket)) do
      {:ok, _} ->
        # The consent mode defaults from the frameworks when none is stored,
        # and the icon and required pages follow them too: read them back, or
        # the next Save stores the mode the page opened with.
        {:noreply,
         socket
         |> assign(:selected_frameworks, updated)
         |> assign(:consent_mode, Legal.get_consent_mode())
         |> assign(:show_consent_icon, Legal.should_show_consent_icon?())
         |> assign(:unpublished_pages, Legal.get_unpublished_required_pages())}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to save frameworks"))}
    end
  end

  @impl true
  def handle_event("import_dpo_email", _params, socket) do
    from_email = socket.assigns.from_email
    dpo_contact = Map.put(socket.assigns.dpo_contact, "email", from_email)

    case Legal.update_dpo_contact(dpo_contact, actor_opts(socket)) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:dpo_contact, dpo_contact)
         |> put_flash(:info, gettext("Email imported from General Settings"))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to import email"))}
    end
  end

  @impl true
  def handle_event("import_dpo_address", _params, socket) do
    company_address = socket.assigns.company_address_formatted
    dpo_contact = Map.put(socket.assigns.dpo_contact, "address", company_address)

    case Legal.update_dpo_contact(dpo_contact, actor_opts(socket)) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:dpo_contact, dpo_contact)
         |> put_flash(:info, gettext("Address imported from Organization"))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to import address"))}
    end
  end

  @impl true
  def handle_event("save_dpo_contact", params, socket) do
    dpo_contact = %{
      "name" => params["dpo_name"] || "",
      "email" => params["dpo_email"] || "",
      "phone" => params["dpo_phone"] || "",
      "address" => params["dpo_address"] || ""
    }

    case Legal.update_dpo_contact(dpo_contact, actor_opts(socket)) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:dpo_contact, dpo_contact)
         |> put_flash(:info, gettext("DPO contact saved"))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to save DPO contact"))}
    end
  end

  @impl true
  def handle_event("generate_page", %{"page_type" => page_type} = params, socket) do
    language = params["language"] || socket.assigns.selected_generation_language
    socket = assign(socket, :generating, true)

    case Legal.generate_page(page_type,
           language: language,
           scope: socket.assigns[:phoenix_kit_current_scope]
         ) do
      {:ok, _post} ->
        {:noreply,
         socket
         |> assign(:generating, false)
         |> assign(:generated_pages, Legal.list_generated_pages())
         |> assign(:unpublished_pages, Legal.get_unpublished_required_pages())
         |> assign(:legal_diagnosis, Legal.diagnose_legal_pages())
         |> assign_collection()
         |> put_flash(:info, gettext("Page generated successfully"))}

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:generating, false)
         |> put_flash(
           :error,
           gettext("Failed to generate page: %{reason}", reason: error_text(reason))
         )}
    end
  end

  @impl true
  def handle_event("publish_page", %{"page_slug" => page_slug}, socket) do
    case Legal.publish_page(page_slug, scope: socket.assigns[:phoenix_kit_current_scope]) do
      {:ok, _post} ->
        {:noreply,
         socket
         |> assign(:generated_pages, Legal.list_generated_pages())
         |> assign(:unpublished_pages, Legal.get_unpublished_required_pages())
         |> put_flash(:info, gettext("Page published successfully"))}

      {:error, reason} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Failed to publish page: %{reason}", reason: error_text(reason))
         )}
    end
  end

  @impl true
  def handle_event("generate_all_pages", params, socket) do
    language = params["language"] || socket.assigns.selected_generation_language
    socket = assign(socket, :generating, true)

    {:ok, results} =
      Legal.generate_all_pages(
        language: language,
        scope: socket.assigns[:phoenix_kit_current_scope]
      )

    {succeeded, failed} = Enum.split_with(results, fn {_, result} -> match?({:ok, _}, result) end)

    socket =
      socket
      |> assign(:generating, false)
      |> assign(:generated_pages, Legal.list_generated_pages())
      |> assign(:unpublished_pages, Legal.get_unpublished_required_pages())
      |> assign(:legal_diagnosis, Legal.diagnose_legal_pages())
      |> assign_collection()

    {:noreply,
     put_flash(socket, generate_all_flash_kind(failed), generate_all_flash(succeeded, failed))}
  end

  @impl true
  def handle_event("select_generation_language", %{"language" => language}, socket) do
    {:noreply, assign(socket, :selected_generation_language, language)}
  end

  @impl true
  def handle_event("reset_legal_pages", _params, socket) do
    case Legal.reset_legal_pages() do
      {:ok, :reset_complete} ->
        Legal.ensure_legal_blog()

        {:noreply,
         socket
         |> assign(:generated_pages, [])
         |> assign(:unpublished_pages, Legal.get_unpublished_required_pages())
         |> assign(:legal_diagnosis, Legal.diagnose_legal_pages())
         |> put_flash(
           :info,
           gettext("Legal pages reset successfully. You can now regenerate them.")
         )}

      {:error, :no_issues_detected} ->
        {:noreply, put_flash(socket, :warning, gettext("No issues detected — reset not needed"))}

      {:error, reason} ->
        {:noreply,
         put_flash(socket, :error, gettext("Reset failed: %{reason}", reason: error_text(reason)))}
    end
  end

  # ===================================
  # CONSENT WIDGET EVENTS (Phase 2)
  # ===================================

  @impl true
  def handle_event("toggle_consent_widget", _params, socket) do
    if socket.assigns.consent_widget_enabled do
      case Legal.disable_consent_widget(actor_opts(socket)) do
        {:ok, _} ->
          {:noreply,
           socket
           |> assign(:consent_widget_enabled, false)
           |> assign(:show_consent_icon, false)
           |> assign_collection()
           |> put_flash(:info, gettext("Cookie consent widget disabled"))}

        {:error, _} ->
          {:noreply, put_flash(socket, :error, gettext("Failed to update setting"))}
      end
    else
      case Legal.enable_consent_widget(actor_opts(socket)) do
        {:ok, _} ->
          show_icon = Legal.has_opt_in_framework?()

          {:noreply,
           socket
           |> assign(:consent_widget_enabled, true)
           |> assign(:show_consent_icon, show_icon)
           |> assign_collection()
           |> put_flash(:info, gettext("Cookie consent widget enabled"))}

        {:error, _} ->
          {:noreply, put_flash(socket, :error, gettext("Failed to update setting"))}
      end
    end
  end

  @impl true
  def handle_event("save_consent_settings", params, socket) do
    consent_mode = params["consent_mode"] || "strict"
    # The checkbox is rendered in notice mode only; a form without it keeps
    # the stored value rather than reading the absence as "false".
    hide_for_auth =
      case Map.fetch(params, "hide_for_authenticated") do
        {:ok, value} -> value == "true"
        :error -> socket.assigns.hide_for_authenticated
      end

    actor = actor_opts(socket)

    # The record's settings go first: they are the only ones checked before
    # anything is written, so a refused number of days leaves all as it was.
    with :ok <- Consent.update_settings(consent_record_params(params), actor),
         {:ok, _} <- Legal.update_consent_mode(consent_mode, actor),
         {:ok, _} <- Legal.update_hide_for_authenticated(hide_for_auth, actor),
         {:ok, _} <-
           Legal.update_icon_position(params["icon_position"] || "bottom-right", actor),
         {:ok, _} <- update_google_consent_mode(params["google_consent_mode"], actor) do
      # Recalculate show_icon based on new settings
      show_icon = Legal.should_show_consent_icon?()

      {:noreply,
       socket
       |> assign(:consent_mode, consent_mode)
       |> assign(:hide_for_authenticated, hide_for_auth)
       |> assign(:icon_position, params["icon_position"] || "bottom-right")
       |> assign(:google_consent_mode, params["google_consent_mode"] == "true")
       |> assign(:show_consent_icon, show_icon)
       |> assign_consent_record(consent_record_params(params))
       |> assign_collection()
       |> put_flash(:info, gettext("Consent widget settings saved"))}
    else
      {:error, :invalid_days} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Enter a whole number of days from 1 to %{max}. Nothing was saved.",
             max: Consent.day_bounds().max
           )
         )}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to save settings"))}
    end
  end

  # ===================================
  # WHAT THE SITE COLLECTS
  # ===================================

  @impl true
  def handle_event("toggle_collection", %{"key" => key}, socket) do
    cond do
      key in socket.assigns.hidden_collection ->
        toggle_collection(socket, DataCollection.show(key, actor_opts(socket)))

      # Only what is listed on the page can be hidden: the event carries a
      # key of the client's choosing, and the list is stored.
      Enum.any?(socket.assigns.collection, &(&1.key == key)) ->
        toggle_collection(socket, DataCollection.hide(key, actor_opts(socket)))

      true ->
        {:noreply, socket}
    end
  end

  defp generate_all_flash_kind([]), do: :info
  defp generate_all_flash_kind(_failed), do: :error

  defp generate_all_flash(succeeded, []) do
    count = length(succeeded)
    ngettext("Generated %{count} page", "Generated %{count} pages", count, count: count)
  end

  defp generate_all_flash(succeeded, failed) do
    count = length(succeeded)

    failures =
      Enum.map_join(failed, "; ", fn {page_slug, {:error, reason}} ->
        "#{page_slug}: #{error_text(reason)}"
      end)

    ngettext(
      "Generated %{count} page; failed: %{failures}",
      "Generated %{count} pages; failed: %{failures}",
      count,
      count: count,
      failures: failures
    )
  end

  defp toggle_collection(socket, {:ok, hidden}),
    do: {:noreply, assign_collection(socket, hidden)}

  defp toggle_collection(socket, {:error, _}),
    do: {:noreply, put_flash(socket, :error, gettext("Failed to update setting"))}

  defp assign_consent_record(socket) do
    assign(socket, :consent_record, %{
      log: Consent.log_enabled?(),
      log_ip: Consent.log_ip?(),
      log_user_agent: Consent.log_user_agent?(),
      reload_on_withdrawal: Consent.reload_on_withdrawal?(),
      cookie_days: Consent.cookie_days(),
      max_days: Consent.day_bounds().max
    })
  end

  # After a save: what was just saved, rather than a read through a cache
  # that has not caught up with the write yet.
  defp assign_consent_record(socket, saved) do
    assign(socket, :consent_record, %{
      log: saved.log,
      log_ip: saved.log_ip,
      log_user_agent: saved.log_user_agent,
      reload_on_withdrawal: saved.reload_on_withdrawal,
      cookie_days: saved.cookie_days |> to_string() |> String.trim() |> String.to_integer(),
      max_days: Consent.day_bounds().max
    })
  end

  # `hidden` is passed by whoever has just changed it; otherwise it is read
  # from the setting itself, not through the cache, which trails a write.
  defp assign_collection(socket, hidden \\ DataCollection.hidden_keys(fresh: true)) do
    widget? = socket.assigns[:consent_widget_enabled] == true

    entries =
      Enum.map(DataCollection.declared(), fn entry ->
        Map.put(
          entry,
          :warnings,
          DataCollection.warnings(entry, hidden: hidden, widget_enabled: widget?)
        )
      end)

    socket
    |> assign(:collection, entries)
    |> assign(:hidden_collection, hidden)
    |> assign(:policy_outdated, DataCollection.policy_outdated?(hidden: hidden, fresh: true))
  end

  defp consent_record_params(params) do
    %{
      log: params["consent_log"] == "true",
      log_ip: params["consent_log_ip"] == "true",
      log_user_agent: params["consent_log_user_agent"] == "true",
      reload_on_withdrawal: params["consent_reload_on_withdrawal"] == "true",
      cookie_days: params["consent_cookie_days"]
    }
  end

  defp category_label("necessary"), do: gettext("Essential")
  defp category_label("analytics"), do: gettext("Analytics")
  defp category_label("marketing"), do: gettext("Marketing")
  defp category_label("preferences"), do: gettext("Preferences")
  defp category_label(other), do: other

  defp update_google_consent_mode("true", actor), do: Legal.enable_google_consent_mode(actor)
  defp update_google_consent_mode(_, actor), do: Legal.disable_google_consent_mode(actor)

  # Who is changing a setting, for the settings history: every write on this
  # page carries it. Core's `PhoenixKitWeb.Actor` is the one place that knows
  # how to read the acting user off a socket.
  defp actor_opts(socket) do
    socket
    |> PhoenixKitWeb.Actor.opts()
    |> Keyword.put(:source, "settings")
  end

  defp publishing_module_languages do
    mod = PageStore.adapter()

    if mod.enabled?() do
      mod.enabled_language_codes()
    else
      ["en"]
    end
  rescue
    _ -> ["en"]
  end

  defp default_language do
    mod = PageStore.adapter()

    if mod.enabled?() do
      mod.get_primary_language()
    else
      "en"
    end
  rescue
    _ -> "en"
  end

  # Helper to get edit URL for a legal page
  defp get_edit_url(page_slug, generated_pages) do
    case Enum.find(generated_pages, fn p -> p.slug == page_slug end) do
      nil ->
        Routes.path("/admin/publishing/legal")

      page ->
        Routes.path("/admin/publishing/legal/#{page.uuid}/edit")
    end
  end

  # Helper to check if a page is generated
  defp page_generated?(page_slug, generated_pages) do
    Enum.any?(generated_pages, fn p -> p.slug == page_slug end)
  end

  # Whether generating would replace text: the page has this language already.
  defp language_generated?(page_slug, language, generated_pages) do
    Enum.any?(generated_pages, fn page ->
      page.slug == page_slug and is_map_key(page[:language_statuses] || %{}, language)
    end)
  end

  # A draft waiting beside the page's live version.
  defp draft_waiting?(page_slug, generated_pages) do
    Enum.any?(generated_pages, &(&1.slug == page_slug and &1[:draft_version] != nil))
  end

  # Helper to get page status
  defp get_page_status(page_slug, generated_pages) do
    case Enum.find(generated_pages, fn p -> p.slug == page_slug end) do
      nil -> nil
      page -> page.status
    end
  end

  # Helper to get per-language statuses for a page (sorted, excluding primary status duplicate)
  defp get_language_statuses(page_slug, generated_pages) do
    case Enum.find(generated_pages, fn p -> p.slug == page_slug end) do
      nil ->
        []

      page ->
        (page[:language_statuses] || %{})
        |> Enum.sort_by(fn {lang, _} -> lang end)
    end
  end

  # Helper to get country name from code
  defp get_country_name(nil), do: ""
  defp get_country_name(""), do: ""

  defp get_country_name(country_code) do
    case BeamLabCountries.get(country_code) do
      nil -> country_code
      country -> country.name
    end
  end

  # Helper to format company address as one line (for DPO import)
  defp format_company_address_oneline(company) do
    parts =
      [
        company["address_line1"],
        company["address_line2"],
        company["city"],
        company["state"],
        company["postal_code"],
        get_country_name(company["country"])
      ]
      |> Enum.reject(&(&1 == "" or is_nil(&1)))

    Enum.join(parts, ", ")
  end

  # What an admin reads for a failed generate, publish or reset. A reason
  # with no sentence of its own is logged, not shown as an Elixir term.
  # Public for its test.
  @doc false
  def error_text(:publishing_unavailable),
    do: gettext("The Publishing module is not installed, so legal pages cannot be stored.")

  def error_text(:translation_unavailable),
    do:
      gettext(
        "The page could not be stored in that language. Check that the language is enabled in Publishing."
      )

  def error_text(:page_not_found),
    do: gettext("The page no longer exists. Generate it again.")

  # Publishing answers `:not_found` for a missing page, language version or
  # group alike, and on a generate or a reset as well: "generate it again"
  # would be wrong there.
  def error_text(:not_found),
    do: gettext("Publishing could not find the page, its language version or its group.")

  def error_text(:title_required),
    do:
      gettext(
        "The page has no title in its primary language. Add one in Publishing, then publish again."
      )

  def error_text(:post_trashed),
    do: gettext("The page is in the trash. Restore it in Publishing, or generate it again.")

  def error_text(:unknown_page_type), do: gettext("Unknown page type.")

  def error_text({kind, reason}) when kind in [:syntax_error, :render_error] do
    # The renderer's own message, which the operator needs to fix their
    # template. The page's values in it are the company's published details.
    Logger.warning("Legal: page template failed (#{kind}): #{template_error_text(reason)}")

    gettext(
      "The page template could not be rendered. If the site overrides it, check that file; the server log has the details."
    )
  end

  def error_text(:template_not_found),
    do: gettext("The page template could not be found.")

  def error_text({:data_collection, reason}) do
    Logger.warning("Legal: data collection failed: #{log_text(reason)}")

    gettext(
      "What the site's modules collect could not be gathered, so the page was not written. Try again; the server log has the details."
    )
  end

  def error_text(%Ecto.Changeset{errors: errors} = changeset) when is_list(errors) do
    case changeset |> Ecto.Changeset.traverse_errors(&fill_message/1) |> changeset_lines() do
      [] -> error_text({:changeset, :no_readable_errors})
      lines -> Enum.join(lines, "; ")
    end
  rescue
    # A changeset built by hand may lack what traverse_errors/2 reads.
    _ -> error_text({:changeset, :unreadable})
  end

  def error_text(reason) do
    Logger.warning("Legal: page action failed: #{log_text(reason)}")
    gettext("Something went wrong; the server log has the details.")
  end

  # "field: message" for each error; an embed's errors come back as maps (one
  # per entry, for embeds_many), read as "field.inner: message".
  defp changeset_lines(errors, path \\ []) do
    Enum.flat_map(errors, fn
      {field, messages} when is_list(messages) ->
        Enum.flat_map(messages, &message_lines(&1, path ++ [field]))

      {field, %{} = nested} ->
        changeset_lines(nested, path ++ [field])
    end)
  end

  defp message_lines(message, path) when is_binary(message),
    do: ["#{Enum.join(path, ".")}: #{message}"]

  defp message_lines(%{} = nested, path), do: changeset_lines(nested, path)
  defp message_lines(_other, _path), do: []

  # The flash sends the admin to the log, so the log has to say what failed:
  # an exception keeps the start of its message (the constraint, the missing
  # key) and a changeset its failing fields. Any other struct is logged as its
  # kind and free text as its length, since either can carry the page's text.
  defp log_text(reason), do: reason |> redact() |> inspect(limit: 10)

  @exception_message_limit 200

  defp redact(%{__struct__: module, __exception__: true} = exception),
    do: {module, exception |> Exception.message() |> String.slice(0, @exception_message_limit)}

  defp redact(%Ecto.Changeset{errors: errors}) when is_list(errors),
    do: {Ecto.Changeset, for({field, _error} <- errors, do: field)}

  defp redact(%{__struct__: module}), do: module
  defp redact(text) when is_binary(text), do: "<#{byte_size(text)} bytes>"

  defp redact(tuple) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> Enum.map(&redact/1) |> List.to_tuple()

  defp redact([]), do: []

  defp redact(list) when is_list(list) do
    cond do
      List.improper?(list) -> :improper_list
      # A charlist is text too, and `inspect/2` would print it as such.
      List.ascii_printable?(list) -> "<#{length(list)} chars>"
      true -> Enum.map(list, &redact/1)
    end
  end

  defp redact(%{} = map), do: Map.new(map, fn {key, value} -> {key, redact(value)} end)
  defp redact(other), do: other

  defp template_error_text(message) when is_binary(message), do: String.slice(message, 0, 500)
  defp template_error_text(other), do: log_text(other)

  defp fill_message({message, opts}) do
    Enum.reduce(opts, message, fn {key, value}, acc ->
      String.replace(acc, "%{#{key}}", fn _ -> option_text(value) end)
    end)
  end

  # A validation option is not always text: a cast error carries its type.
  defp option_text(value) when is_binary(value) or is_atom(value) or is_number(value),
    do: to_string(value)

  defp option_text(value), do: inspect(value)
end
