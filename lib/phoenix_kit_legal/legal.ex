defmodule PhoenixKit.Modules.Legal do
  @moduledoc """
  Legal module for PhoenixKit - GDPR/CCPA compliant legal pages and consent management.

  ## Phase 1: Legal Pages Generation
  - Compliance framework selection (GDPR, CCPA, etc.)
  - Company information management
  - Legal page generation (Privacy Policy, Terms, Cookie Policy)
  - Page storage through `PhoenixKit.Modules.Legal.PageStore`: Publishing
    (`phoenix_kit_publishing`, a required dependency) when loaded, a
    host-configured store, or none (then `render_page/2` hands the host the
    rendered Markdown to serve itself)

  ## Phase 2: Cookie Consent Widget (prepared infrastructure)
  - Cookie consent banner
  - Consent logging to phoenix_kit_consent_logs table
  - Google Consent Mode v2 integration

  ## Dependencies
  - Publishing (`phoenix_kit_publishing`) is a required dependency and must
    be enabled before this module can be. The code reaches it only through
    `PageStore`, so a host that overrides deps to leave it out, or configures
    its own `:page_store`, still gets the consent widget, the consent log and
    `render_page/2` (page storage then off or the host's).

  ## Usage

      # Enable the module (requires Publishing to be enabled)
      PhoenixKit.Modules.Legal.enable_system()

      # Check if enabled
      PhoenixKit.Modules.Legal.enabled?()

      # Get configuration
      PhoenixKit.Modules.Legal.get_config()

      # Generate legal pages
      PhoenixKit.Modules.Legal.generate_all_pages()
  """

  use PhoenixKit.Module
  use Gettext, backend: PhoenixKit.Modules.Legal.Gettext

  alias PhoenixKit.Dashboard.Tab
  alias PhoenixKit.Modules.Legal.Consent
  alias PhoenixKit.Modules.Legal.ConsentLog
  alias PhoenixKit.Modules.Legal.CookieConsent
  alias PhoenixKit.Modules.Legal.DataCollection
  alias PhoenixKit.Modules.Legal.LegalFramework
  alias PhoenixKit.Modules.Legal.PageStore
  alias PhoenixKit.Modules.Legal.PageType
  alias PhoenixKit.Modules.Legal.TemplateGenerator
  alias PhoenixKit.Settings
  alias PhoenixKit.Utils.Routes

  @enabled_key "legal_enabled"
  @module_name "legal"
  @legal_blog_slug "legal"

  # Compliance frameworks with required and optional pages
  @frameworks %{
    "gdpr" => %{
      id: "gdpr",
      name: "GDPR (European Union)",
      description: "General Data Protection Regulation - strictest requirements, opt-in consent",
      regions: ["EU", "EEA"],
      consent_model: :opt_in,
      required_pages: ["privacy-policy", "cookie-policy"],
      optional_pages: ["terms-of-service", "data-retention-policy", "acceptable-use"]
    },
    "uk_gdpr" => %{
      id: "uk_gdpr",
      name: "UK GDPR (United Kingdom)",
      description: "Post-Brexit UK version, similar to EU GDPR",
      regions: ["UK"],
      consent_model: :opt_in,
      required_pages: ["privacy-policy", "cookie-policy"],
      optional_pages: ["terms-of-service", "acceptable-use"]
    },
    "ccpa" => %{
      id: "ccpa",
      name: "CCPA/CPRA (California)",
      description: "California Consumer Privacy Act - opt-out model, 'Do Not Sell' requirement",
      regions: ["US-CA"],
      consent_model: :opt_out,
      required_pages: ["privacy-policy", "do-not-sell"],
      optional_pages: ["terms-of-service", "ccpa-notice", "acceptable-use"]
    },
    "us_states" => %{
      id: "us_states",
      name: "US State Privacy Laws",
      description: "Virginia, Colorado, Connecticut, Utah + 15 more states",
      regions: ["US"],
      consent_model: :opt_out,
      required_pages: ["privacy-policy"],
      optional_pages: ["terms-of-service", "do-not-sell", "acceptable-use"]
    },
    "lgpd" => %{
      id: "lgpd",
      name: "LGPD (Brazil)",
      description: "Brazilian General Data Protection Law - opt-in consent",
      regions: ["BR"],
      consent_model: :opt_in,
      required_pages: ["privacy-policy"],
      optional_pages: ["terms-of-service", "cookie-policy", "acceptable-use"]
    },
    "pipeda" => %{
      id: "pipeda",
      name: "PIPEDA (Canada)",
      description: "Personal Information Protection and Electronic Documents Act",
      regions: ["CA"],
      consent_model: :opt_in,
      required_pages: ["privacy-policy"],
      optional_pages: ["terms-of-service", "cookie-policy", "acceptable-use"]
    },
    "generic" => %{
      id: "generic",
      name: "Generic (Basic)",
      description: "Basic privacy policy for other regions",
      regions: ["*"],
      consent_model: :notice,
      required_pages: ["privacy-policy"],
      optional_pages: ["terms-of-service", "cookie-policy", "acceptable-use"]
    }
  }

  # Standard pages that can be generated
  @page_types %{
    "privacy-policy" => %{
      slug: "privacy-policy",
      title: "Privacy Policy",
      template: "privacy_policy.eex",
      description: "Information about data collection, usage, and user rights"
    },
    "cookie-policy" => %{
      slug: "cookie-policy",
      title: "Cookie Policy",
      template: "cookie_policy.eex",
      description: "Details about cookies and tracking technologies"
    },
    "terms-of-service" => %{
      slug: "terms-of-service",
      title: "Terms of Service",
      template: "terms_of_service.eex",
      description: "Terms and conditions for using the service"
    },
    "do-not-sell" => %{
      slug: "do-not-sell",
      title: "Do Not Sell My Personal Information",
      template: "do_not_sell.eex",
      description: "CCPA opt-out page for California residents"
    },
    "data-retention-policy" => %{
      slug: "data-retention-policy",
      title: "Data Retention Policy",
      template: "data_retention_policy.eex",
      description: "GDPR data retention periods"
    },
    "ccpa-notice" => %{
      slug: "ccpa-notice",
      title: "CCPA Notice at Collection",
      template: "ccpa_notice.eex",
      description: "California notice at point of data collection"
    },
    "acceptable-use" => %{
      slug: "acceptable-use",
      title: "Acceptable Use Policy",
      template: "acceptable_use.eex",
      description: "Rules for acceptable use of the service"
    }
  }

  # ===================================
  # SYSTEM MANAGEMENT
  # ===================================

  @impl PhoenixKit.Module
  @doc """
  Check if Legal module is enabled.
  """
  @spec enabled?() :: boolean()
  def enabled? do
    Settings.get_boolean_setting(@enabled_key, false)
  end

  @impl PhoenixKit.Module
  @doc """
  Enable the Legal module.

  With Publishing installed (or a host page store configured), the store
  must be enabled first, and the "legal" publishing group is created if it
  doesn't exist — the behaviour hosts have always had. Without any page
  store (`PageStore.None`) the module enables on its own: the consent
  widget and log work, page generation answers
  `{:error, :publishing_unavailable}`.

  ## Returns
  - `{:ok, :enabled}` - Successfully enabled
  - `{:error, :publishing_required}` - Publishing is installed but not enabled
  """
  @spec enable_system() :: {:ok, :enabled} | {:error, :publishing_required | term()}
  def enable_system do
    cond do
      not PageStore.available?() ->
        put_enabled()

      publishing_enabled?() ->
        with {:ok, :enabled} <- put_enabled() do
          # Ensure legal blog exists
          ensure_legal_blog()
          {:ok, :enabled}
        end

      true ->
        {:error, :publishing_required}
    end
  end

  defp put_enabled do
    case Settings.update_boolean_setting_with_module(@enabled_key, true, @module_name) do
      {:ok, _} -> {:ok, :enabled}
      error -> error
    end
  end

  @impl PhoenixKit.Module
  @doc """
  Disable the Legal module.
  """
  @spec disable_system() :: {:ok, term()} | {:error, term()}
  def disable_system do
    Settings.update_boolean_setting_with_module(@enabled_key, false, @module_name)
  end

  # ===================================
  # CONFIGURATION
  # ===================================

  @impl PhoenixKit.Module
  @doc """
  Get the full configuration of the Legal module.

  Returns a map with:
  - enabled: boolean
  - frameworks: list of selected framework IDs
  - company_info: map with company details
  - dpo_contact: map with DPO contact info
  - generated_pages: list of generated page slugs
  - consent_widget_enabled: boolean (Phase 2)
  """
  @spec get_config() :: map()
  def get_config do
    %{
      enabled: enabled?(),
      publishing_enabled: publishing_enabled?(),
      publishing_installed: PageStore.available?(),
      frameworks: get_selected_frameworks(),
      company_info: get_company_info(),
      dpo_contact: get_dpo_contact(),
      generated_pages: list_generated_pages(),
      consent_widget_enabled: consent_widget_enabled?(),
      cookie_banner_position: get_cookie_banner_position()
    }
  end

  @doc """
  Get available compliance frameworks.
  """
  @spec available_frameworks() :: %{String.t() => LegalFramework.t()}
  def available_frameworks do
    Map.new(@frameworks, fn {id, map} -> {id, LegalFramework.from_map(map)} end)
  end

  @doc """
  Get available page types.
  """
  @spec available_page_types() :: %{String.t() => PageType.t()}
  def available_page_types do
    Map.new(@page_types, fn {slug, map} -> {slug, PageType.from_map(map)} end)
  end

  @doc """
  Get selected compliance frameworks.
  """
  @spec get_selected_frameworks(keyword()) :: list(String.t())
  def get_selected_frameworks(opts \\ []) do
    case read_json_setting("legal_frameworks", %{"items" => []}, opts) do
      %{"items" => items} when is_list(items) -> items
      _ -> []
    end
  end

  @doc """
  Set compliance frameworks.

  ## Parameters
  - framework_ids: List of framework IDs to enable

  ## Returns
  - `{:ok, setting}` on success
  - `{:error, reason}` on failure

  Like every settings writer here, takes `opts` for the settings history:
  `:actor_uuid` (who made the change) and `:source` (`"settings"` from the
  admin page).
  """
  @spec set_frameworks(list(String.t()), keyword()) :: {:ok, term()} | {:error, term()}
  def set_frameworks(framework_ids, opts \\ []) when is_list(framework_ids) do
    valid_ids = Enum.filter(framework_ids, &Map.has_key?(@frameworks, &1))

    put_setting(:json, "legal_frameworks", %{"items" => valid_ids}, opts)
  end

  @default_company_info %{
    "name" => "",
    "address_line1" => "",
    "address_line2" => "",
    "city" => "",
    "state" => "",
    "postal_code" => "",
    "country" => "",
    "registration_number" => "",
    "vat_number" => ""
  }

  @doc """
  Get company information.

  Reads from consolidated `company_info` key with fallback to legacy `legal_company_info`.
  """
  @spec get_company_info(keyword()) :: map()
  def get_company_info(opts \\ []) do
    case read_json_setting("company_info", nil, opts) do
      nil ->
        # Fallback to legacy legal_company_info key. Core seeds it as `{}`,
        # so merge the defaults or every field reads as nil.
        case read_json_setting("legal_company_info", nil, opts) do
          info when is_map(info) -> Map.merge(@default_company_info, info)
          _ -> @default_company_info
        end

      info when is_map(info) ->
        Map.merge(@default_company_info, info)

      _ ->
        @default_company_info
    end
  end

  @doc """
  Update the legacy company information (`legal_company_info`).

  **Deprecated:** company details live in core's Organization settings
  (the `company_info` key), which `get_company_info/0` reads first. Once that
  key exists, what this writes is never read: the call still answers
  `{:ok, _}` and logs a warning. Edit the company in Organization settings
  instead. This function goes in the next major release.
  """
  @doc deprecated: "Edit the company in core's Organization settings (company_info)"
  @spec update_company_info(map(), keyword()) :: {:ok, term()} | {:error, term()}
  def update_company_info(params, opts \\ []) when is_map(params) do
    current = get_company_info(fresh: true)
    merged = Map.merge(current, stringify_keys(params))

    with {:ok, _} = ok <- put_setting(:json, "legal_company_info", merged, opts) do
      warn_if_shadowed()
      ok
    end
  end

  # The company details themselves are never logged, only that the write
  # will not be read.
  defp warn_if_shadowed do
    if is_map(Settings.get_json_setting_cached("company_info", nil)) do
      require Logger

      Logger.warning(
        "[Legal] update_company_info/2 wrote legal_company_info, but core's company_info " <>
          "setting exists and is what Legal reads; edit the company in Organization settings"
      )
    end

    :ok
  end

  @doc """
  Get Data Protection Officer contact.
  """
  @spec get_dpo_contact() :: map()
  def get_dpo_contact do
    default = %{
      "name" => "",
      "email" => "",
      "phone" => "",
      "address" => ""
    }

    Settings.get_json_setting("legal_dpo_contact", default)
  end

  @doc """
  Update DPO contact information.
  """
  @spec update_dpo_contact(map(), keyword()) :: {:ok, term()} | {:error, term()}
  def update_dpo_contact(params, opts \\ []) when is_map(params) do
    current = get_dpo_contact()
    merged = Map.merge(current, stringify_keys(params))
    put_setting(:json, "legal_dpo_contact", merged, opts)
  end

  # ===================================
  # CONSENT WIDGET (Phase 2)
  # ===================================

  @opt_in_frameworks ~w(gdpr uk_gdpr lgpd pipeda)
  @icon_positions ~w(bottom-left bottom-right top-left top-right)

  @setting_writers %{
    string: :update_setting_with_module,
    boolean: :update_boolean_setting_with_module,
    json: :update_json_setting_with_module
  }

  @doc """
  Check if consent widget is enabled (Phase 2 feature).

  False while the Legal module itself is disabled: layouts gate the banner on
  this, and the consent endpoint answers 404 when the module is off.
  """
  @spec consent_widget_enabled?() :: boolean()
  def consent_widget_enabled? do
    enabled?() and Settings.get_boolean_setting("legal_consent_widget_enabled", false)
  end

  @doc """
  Enable consent widget.
  """
  @spec enable_consent_widget(keyword()) :: {:ok, term()} | {:error, term()}
  def enable_consent_widget(opts \\ []) do
    put_setting(:boolean, "legal_consent_widget_enabled", true, opts)
  end

  @doc """
  Disable consent widget.
  """
  @spec disable_consent_widget(keyword()) :: {:ok, term()} | {:error, term()}
  def disable_consent_widget(opts \\ []) do
    put_setting(:boolean, "legal_consent_widget_enabled", false, opts)
  end

  @doc """
  Check if consent icon should be shown.

  Returns true only if:
  - Legal module is enabled
  - Consent widget is enabled
  - Consent mode is "strict"
  - At least one opt-in framework is selected (GDPR, UK GDPR, LGPD, PIPEDA)
  """
  @spec should_show_consent_icon?() :: boolean()
  def should_show_consent_icon? do
    enabled?() and
      consent_widget_enabled?() and
      get_consent_mode() == "strict" and
      has_opt_in_framework?()
  end

  @doc """
  Check if any opt-in framework is selected.
  """
  @spec has_opt_in_framework?() :: boolean()
  def has_opt_in_framework? do
    get_selected_frameworks()
    |> Enum.any?(&(&1 in @opt_in_frameworks))
  end

  @doc """
  Get cookie banner/icon position.
  Options: "bottom-left", "bottom-right", "top-left", "top-right"
  """
  @spec get_cookie_banner_position() :: String.t()
  def get_cookie_banner_position do
    # Core seeds the key as "bottom", which update_icon_position/2 refuses;
    # any value outside the four corners reads as the default.
    case Settings.get_setting_cached("legal_cookie_banner_position", "bottom-right") do
      position when position in @icon_positions -> position
      _ -> "bottom-right"
    end
  end

  @doc """
  Alias for get_cookie_banner_position/0.
  """
  @spec get_icon_position() :: String.t()
  def get_icon_position, do: get_cookie_banner_position()

  @doc """
  Update cookie banner/icon position.
  """
  @spec update_icon_position(String.t(), keyword()) :: {:ok, term()} | {:error, term()}
  def update_icon_position(position, opts \\ [])

  def update_icon_position(position, opts)
      when position in @icon_positions do
    put_setting(:string, "legal_cookie_banner_position", position, opts)
  end

  def update_icon_position(_position, _opts), do: {:error, :invalid_position}

  @doc """
  Get policy version for consent tracking.
  Changing this version will prompt users to re-consent.
  """
  @spec get_policy_version() :: String.t()
  def get_policy_version do
    Settings.get_setting("legal_policy_version", "1.0")
  end

  @doc """
  Update policy version.

  Rejects a version longer than core's width for
  `phoenix_kit_consent_logs.consent_version`, which this value can reach:
  `get_consent_widget_config/0` publishes the active version to the widget as
  `policy_version`, and the consent a visitor gives is logged with it as
  `consent_version`.

  This setting is the active version only while no cookie-policy or
  privacy-policy page is published — `get_auto_policy_version/0` otherwise derives
  the version from the latest page's `updated_at` and returns a 10-character date,
  which cannot overflow the column. So the window is narrower than "always", and
  in it an over-long value stored here is accepted and then rejects every consent
  write in `ConsentLog.changeset/2`: an audit-trail outage whose cause is a
  setting changed somewhere else entirely.

  The width is read from `ConsentLog.column_widths/0` rather than restated, so it
  cannot drift from the validation that enforces it.

  ## Returns

  - `{:ok, setting}` on success
  - `{:error, :version_too_long}` when the string exceeds the column width
  """
  @spec update_policy_version(String.t(), keyword()) :: {:ok, term()} | {:error, term()}
  def update_policy_version(version, opts \\ []) when is_binary(version) do
    # Code points, not `String.length/1`'s graphemes — that is the unit Postgres
    # counts for `varchar(n)`, and the two differ on combining marks and ZWJ
    # sequences. See the note on `ConsentLog.column_widths/0`.
    if length(String.codepoints(version)) > ConsentLog.column_widths().consent_version do
      {:error, :version_too_long}
    else
      put_setting(:string, "legal_policy_version", version, opts)
    end
  end

  @doc """
  Check if Google Consent Mode v2 is enabled.
  """
  @spec google_consent_mode_enabled?() :: boolean()
  def google_consent_mode_enabled? do
    Settings.get_boolean_setting("legal_google_consent_mode", false)
  end

  @doc """
  Enable Google Consent Mode v2.
  """
  @spec enable_google_consent_mode(keyword()) :: {:ok, term()} | {:error, term()}
  def enable_google_consent_mode(opts \\ []) do
    put_setting(:boolean, "legal_google_consent_mode", true, opts)
  end

  @doc """
  Disable Google Consent Mode v2.
  """
  @spec disable_google_consent_mode(keyword()) :: {:ok, term()} | {:error, term()}
  def disable_google_consent_mode(opts \\ []) do
    put_setting(:boolean, "legal_google_consent_mode", false, opts)
  end

  # ===================================
  # CONSENT MODE SETTINGS
  # ===================================

  @consent_modes ~w(strict notice)

  @doc """
  Get consent mode.

  Modes:
  - "strict" - Full compliance: icon, script blocking, re-consent on policy change
  - "notice" - Simple notice: banner once, no blocking, no icon

  Default: "strict" for opt-in frameworks, "notice" otherwise.
  """
  @spec get_consent_mode() :: String.t()
  def get_consent_mode do
    stored = Settings.get_setting_cached("legal_consent_mode", nil)

    case stored do
      mode when mode in @consent_modes -> mode
      _ -> if has_opt_in_framework?(), do: "strict", else: "notice"
    end
  end

  @doc """
  Update consent mode.
  """
  @spec update_consent_mode(String.t(), keyword()) :: {:ok, term()} | {:error, term()}
  def update_consent_mode(mode, opts \\ [])

  def update_consent_mode(mode, opts) when mode in @consent_modes do
    put_setting(:string, "legal_consent_mode", mode, opts)
  end

  def update_consent_mode(_mode, _opts), do: {:error, :invalid_mode}

  @doc """
  Returns true if the cookie consent widget should be hidden for authenticated users.

  When true, the `cookie_consent/1` component shows nothing to authenticated users
  (both strict and notice modes); a decision they already made still applies. Requires `phoenix_kit_current_scope` to be passed
  to the component — without it, this setting has no effect.

  Default: `true`.
  """
  @spec hide_for_authenticated?() :: boolean()
  def hide_for_authenticated? do
    Settings.get_boolean_setting("legal_hide_for_authenticated", true)
  end

  @doc """
  Update hide for authenticated setting.
  """
  @spec update_hide_for_authenticated(boolean(), keyword()) :: {:ok, term()} | {:error, term()}
  def update_hide_for_authenticated(value, opts \\ []) when is_boolean(value) do
    put_setting(:boolean, "legal_hide_for_authenticated", value, opts)
  end

  # The one place this module writes a setting: `kind` is `:string`,
  # `:boolean` or `:json`, and `opts` (`:actor_uuid`, `:source`) reach the
  # settings history.
  @doc false
  @spec put_setting(:string | :boolean | :json, String.t(), term(), keyword()) ::
          {:ok, term()} | {:error, term()}
  def put_setting(kind, key, value, opts \\ []) when is_binary(key) and is_list(opts) do
    writer = settings_writer()
    function = Map.fetch!(@setting_writers, kind)

    apply(writer, function, [key, value, @module_name, opts])
  end

  # A setting read from the setting itself rather than through the cache,
  # which trails a write — for code that has just written what it reads.
  @doc false
  @spec fresh_setting(String.t(), term()) :: term()
  def fresh_setting(key, default) when is_binary(key),
    do: settings_writer().get_setting(key, default)

  # The same for a JSON setting — for code about to change what it reads.
  @doc false
  @spec fresh_json_setting(String.t(), term()) :: term()
  def fresh_json_setting(key, default) when is_binary(key),
    do: settings_writer().get_json_setting(key, default)

  # Through the cache, or from the setting itself with `fresh: true`: the cache
  # is per node, so another node's write is not in it until the entry expires.
  # Rendering can live with that; changing the value, or writing a policy
  # from it, cannot.
  defp read_json_setting(key, default, opts) do
    if Keyword.get(opts, :fresh, false),
      do: fresh_json_setting(key, default),
      else: Settings.get_json_setting_cached(key, default)
  end

  # `PhoenixKit.Settings`, always, outside this package's own tests: they
  # have no database behind the settings, and name a module that records
  # what would have been written.
  defp settings_writer, do: Application.get_env(:phoenix_kit_legal, :settings_writer, Settings)

  @doc """
  Get full consent widget configuration for the component.

  Returns a map with all settings needed by the cookie_consent component:
  - enabled: boolean
  - consent_mode: "strict" | "notice"
  - show_icon: boolean
  - icon_position: string
  - policy_version: string
  - google_consent_mode: boolean
  - frameworks: list of framework IDs
  - cookie_policy_url: string (backward compat, derived from published pages)
  - privacy_policy_url: string (backward compat, derived from published pages)
  - legal_links: list of %{title: string, url: string} for all published legal pages
  - legal_index_url: string
  """
  @spec get_consent_widget_config() :: map()
  def get_consent_widget_config do
    # Rendered on every page that shows the widget: list the legal group once
    # and derive both the links and the policy version from it.
    pages = list_generated_pages()
    legal_links = get_published_legal_links(pages)

    cookie_policy_url =
      case Enum.find(legal_links, &String.ends_with?(&1.url, "/cookie-policy")) do
        %{url: url} -> url
        nil -> Routes.path("/legal/cookie-policy", locale: :none)
      end

    privacy_policy_url =
      case Enum.find(legal_links, &String.ends_with?(&1.url, "/privacy-policy")) do
        %{url: url} -> url
        nil -> Routes.path("/legal/privacy-policy", locale: :none)
      end

    %{
      enabled: consent_widget_enabled?(),
      consent_mode: get_consent_mode(),
      show_icon: should_show_consent_icon?(),
      icon_position: get_icon_position(),
      policy_version: get_auto_policy_version(pages),
      google_consent_mode: google_consent_mode_enabled?(),
      frameworks: get_selected_frameworks(),
      cookie_policy_url: cookie_policy_url,
      privacy_policy_url: privacy_policy_url,
      legal_links: legal_links,
      legal_index_url: Routes.path("/legal", locale: :none),
      translations: %{
        covers: gettext("Covers:"),
        banner_title: gettext("We value your privacy"),
        banner_message:
          gettext("We use cookies to enhance your browsing experience and analyze our traffic."),
        banner_aria_label: gettext("Cookie consent"),
        customize: gettext("Customize"),
        reject: gettext("Reject"),
        accept_all: gettext("Accept All"),
        modal_title: gettext("Privacy Preferences"),
        modal_subtitle: gettext("Manage your cookie settings"),
        modal_close_aria: gettext("Close"),
        reject_all: gettext("Reject All"),
        save_preferences: gettext("Save Preferences"),
        required: gettext("Required"),
        privacy_policy_label: gettext("Privacy Policy"),
        cookie_policy_label: gettext("Cookie Policy"),
        icon_aria_label: gettext("Cookie preferences"),
        gpc_notice: CookieConsent.gpc_notice(),
        categories: %{
          necessary: %{
            name: gettext("Essential"),
            description: gettext("Required for core functionality. These cannot be disabled.")
          },
          analytics: %{
            name: gettext("Analytics"),
            description:
              gettext("Help us understand how you use our site to improve your experience.")
          },
          marketing: %{
            name: gettext("Marketing"),
            description:
              gettext("Used for personalized advertising and measuring ad effectiveness.")
          },
          preferences: %{
            name: gettext("Preferences"),
            description: gettext("Remember your settings like language and region preferences.")
          }
        }
      }
    }
    |> Map.merge(consent_record_config())
  end

  @doc """
  What the banner script needs to report a decision to the server and to
  say what each category covers — the part of `get_consent_widget_config/0`
  that reads no legal page, so nothing here queries the database.
  """
  @spec consent_record_config() :: %{
          consent_endpoint: String.t(),
          cookie_name: String.t(),
          cookie_days: pos_integer(),
          reload_on_withdrawal: boolean(),
          purposes: %{String.t() => [String.t()]}
        }
  def consent_record_config do
    %{
      consent_endpoint: consent_endpoint(),
      cookie_name: Consent.cookie_name(),
      cookie_days: Consent.cookie_days(),
      reload_on_withdrawal: Consent.reload_on_withdrawal?(),
      purposes: consent_purposes()
    }
  end

  @doc """
  The path of the consent endpoint (`PhoenixKit.Modules.Legal.Routes`), under
  PhoenixKit's URL prefix and without a locale: it is an API, not a page.
  """
  @spec consent_endpoint() :: String.t()
  def consent_endpoint, do: Routes.path("/api/consent", locale: :none)

  @doc """
  What each consent category covers on this site, as the modules declare it:
  a map of category to the titles of what is collected under it. Shown under
  each toggle of the preferences dialog.
  """
  @spec consent_purposes() :: %{String.t() => [String.t()]}
  def consent_purposes do
    DataCollection.by_category()
    |> Map.new(fn {category, entries} -> {category, Enum.map(entries, & &1.title)} end)
  rescue
    _ -> %{}
  catch
    # The module registry or the settings cache not answering: the dialog
    # still opens, it just says nothing about what a category covers.
    :exit, _ -> %{}
  end

  @doc """
  Returns a list of all published legal pages as link maps.

  Each map has `:title` and `:url` keys. Used by the cookie consent widget
  to render dynamic links to all published legal pages.
  """
  @spec get_published_legal_links([map()]) :: list(%{title: String.t(), url: String.t()})
  def get_published_legal_links(pages \\ list_generated_pages()) do
    pages
    |> Enum.filter(&(&1.status == "published"))
    |> Enum.map(&%{title: &1.title, url: Routes.path("/legal/#{&1.slug}", locale: :none)})
  end

  @doc """
  Check if there are unpublished legal pages that are required.

  Returns a list of unpublished page slugs (e.g., ["cookie-policy", "privacy-policy"]).

  The required pages are those of the selected frameworks (a CCPA-only site
  needs no Cookie Policy), or the Privacy Policy when none is selected.
  """
  @spec get_unpublished_required_pages([map()]) :: list(String.t())
  def get_unpublished_required_pages(generated \\ list_generated_pages()) do
    required_pages =
      case get_required_pages_for_frameworks(get_selected_frameworks()) do
        [] -> ["privacy-policy"]
        pages -> pages
      end

    Enum.filter(required_pages, fn slug ->
      case Enum.find(generated, &(&1.slug == slug)) do
        nil -> true
        %{status: "published"} -> false
        _ -> true
      end
    end)
  end

  @doc """
  Check if all required legal pages are published.
  """
  @spec all_required_pages_published?() :: boolean()
  def all_required_pages_published? do
    get_unpublished_required_pages() == []
  end

  @doc """
  Get auto-calculated policy version based on legal page updates.

  Uses the latest updated_at from cookie-policy or privacy-policy pages.
  Falls back to manual version if no pages exist.
  """
  @spec get_auto_policy_version([map()]) :: String.t()
  def get_auto_policy_version(pages \\ list_generated_pages()) do
    # Compared as DateTimes: a bare `Enum.max/1` orders DateTime structs by
    # their map keys (day before month before year), not chronologically.
    latest =
      pages
      |> Enum.filter(&(&1.slug in ["cookie-policy", "privacy-policy"]))
      |> Enum.map(&to_utc_datetime(&1.updated_at))
      |> Enum.reject(&is_nil/1)
      |> Enum.max(DateTime, fn -> nil end)

    case latest do
      # A value that does not parse is dropped rather than returned: this
      # output becomes `consent_version`, core's `varchar(20)`, so it stays a
      # date or the width-guarded manual setting.
      nil -> get_policy_version()
      datetime -> Calendar.strftime(datetime, "%Y-%m-%d")
    end
  end

  defp to_utc_datetime(%DateTime{} = datetime), do: datetime

  defp to_utc_datetime(%NaiveDateTime{} = datetime),
    do: DateTime.from_naive!(datetime, "Etc/UTC")

  defp to_utc_datetime(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, datetime, _offset} ->
        datetime

      _ ->
        case NaiveDateTime.from_iso8601(value) do
          {:ok, naive} -> DateTime.from_naive!(naive, "Etc/UTC")
          _ -> nil
        end
    end
  end

  defp to_utc_datetime(_), do: nil

  # ============================================================================
  # Module Behaviour Callbacks
  # ============================================================================

  @impl PhoenixKit.Module
  def module_key, do: "legal"

  @impl PhoenixKit.Module
  def module_name, do: "Legal"

  @impl PhoenixKit.Module
  def version, do: PhoenixKitLegal.version()

  @impl PhoenixKit.Module
  def permission_metadata do
    %{
      key: "legal",
      label: "Legal",
      icon: "hero-scale",
      description: "Legal pages, terms of service, and privacy policies"
    }
  end

  @impl PhoenixKit.Module
  def settings_tabs do
    [
      Tab.new!(
        id: :admin_settings_legal,
        label: "Legal",
        icon: "hero-scale",
        path: "legal",
        priority: 929,
        level: :admin,
        parent: :admin_settings,
        permission: "legal",
        live_view: {PhoenixKitWeb.Live.Modules.Legal.Settings, :index},
        gettext_backend: PhoenixKit.Modules.Legal.Gettext,
        gettext_domain: "default"
      )
    ]
  end

  # Compile-time absolute path to this library's source root. Returned alongside
  # the OTP-app atom from `css_sources/0` so parent apps using
  # `{:phoenix_kit_legal, path: "..."}` (or any non-standard layout) get a
  # @source directive that resolves regardless of how the dep is declared.
  @source_root Path.expand(Path.join(__DIR__, "../.."))

  @impl PhoenixKit.Module
  def css_sources, do: css_sources(@source_root, File.cwd!())

  @doc """
  `css_sources/0` with the source root and host project root injected, for tests.

  Returns the absolute source root only when it is not already covered by the
  `:phoenix_kit_legal` atom entry.

  A previous revision returned `[:phoenix_kit_legal, @source_root]`
  unconditionally, on the assumption that the two collapse into one directive on
  Hex installs. They don't. `Mix.Tasks.Compile.PhoenixKitCssSources` calls
  `Enum.uniq/1` on the raw callback results — where the entries are the atom
  `:phoenix_kit_legal` and a path string, which are never equal — and only then
  maps them through its formatter. So `assets/css/_phoenix_kit_sources.css` came
  out with the same directory listed twice:

      @source "../../deps/phoenix_kit_legal";
      @source "/abs/path/to/app/deps/phoenix_kit_legal";

  The absolute line is baked in at the time *this dep* is compiled, so it names
  whichever machine or container built it. It is regenerated per build and so
  self-corrects, but it makes the generated file host-specific — churn if it is
  ever committed, and a path that scans nothing if `_build` is carried across a
  relocation (a multi-stage Docker build that compiles under one prefix and runs
  under another).

  The check compares against exactly what the atom entry resolves to —
  `<project_root>/deps/phoenix_kit_legal`, since the compiler emits
  `@source "../../deps/phoenix_kit_legal";` relative to
  `assets/css/_phoenix_kit_sources.css`. Anything else (path deps, umbrellas,
  vendored checkouts) still gets the absolute fallback it needs.
  """
  def css_sources(source_root, project_root) do
    if source_root == Path.expand("deps/phoenix_kit_legal", project_root) do
      [:phoenix_kit_legal]
    else
      [:phoenix_kit_legal, source_root]
    end
  end

  @impl PhoenixKit.Module
  # Module-owned migration chain (the decentralization protocol; projects
  # is the reference impl, document_creator the same shape over
  # core-created tables). Core's V135 baseline still CREATES
  # phoenix_kit_consent_logs on every install — this chain ADOPTS it (V1
  # stamps the `pkl_schema:` marker without changing shape) and owns its
  # future evolution. 0.3.0/0.3.1 briefly pinned the table as core-owned
  # while killing two drifted in-package DDL copies; this chain is the
  # deliberate extraction that followed, with the drift class solved at
  # the root — the DDL widths are read from `ConsentLog.column_widths/0`,
  # never restated. History and the V2+ shape-change protocol:
  # dev_docs/reports/2026-08-10-module-migration-versioning.md and
  # dev_docs/reports/2026-08-10-consent-logs-extraction.md.
  def migration_module, do: PhoenixKit.Modules.Legal.Migrations

  @doc """
  The manifest of this module's tables, for `mix phoenix_kit.repair` and
  `mix phoenix_kit.doctor`; see `PhoenixKit.Modules.Legal.ExpectedSchema`.
  """
  @impl PhoenixKit.Module
  def expected_schema, do: PhoenixKit.Modules.Legal.ExpectedSchema

  @impl PhoenixKit.Module
  @doc """
  The consent manager, folded into the host's `phoenix_kit_modules.js`.

  Core's own bundle carries an older copy of this script, which loads first
  on any host that has not imported this package's file by hand, and which
  does not report decisions to the server. Shipping the current one through
  the bundle compiler is what puts it on every host; it retires the older
  copy when it finds one (see the top of the script).
  """
  def js_sources do
    [
      %{
        app: :phoenix_kit_legal,
        file: "static/assets/phoenix_kit_consent.js",
        global: "PhoenixKitLegalHooks"
      }
    ]
  end

  @impl PhoenixKit.Module
  # The consent endpoint only. Legal pages are Publishing's to serve — see
  # the note on `reserved_route_prefixes/0` below.
  def route_module, do: PhoenixKit.Modules.Legal.Routes

  @doc """
  What this module itself puts on a visitor's device and keeps about them —
  its entry in `PhoenixKit.Modules.Legal.DataCollection`.
  """
  @spec data_collection() :: [map()]
  def data_collection do
    days = Consent.cookie_days()

    [
      %{
        key: "legal.consent",
        title: gettext("Your privacy choices"),
        description:
          gettext(
            "Remembers what you agreed to and what you refused, so we do not ask on every page and can show that we asked."
          ),
        category: "necessary",
        mode: :always,
        active: consent_widget_enabled?(),
        data: consent_record_data(),
        retention: nil,
        storage: [
          %{
            name: Consent.cookie_name(),
            kind: "cookie",
            duration: ngettext("%{count} day", "%{count} days", days, count: days),
            purpose: gettext("Stores your privacy choices")
          },
          %{
            name: "pk_consent",
            kind: "localStorage",
            duration: gettext("Until cleared"),
            purpose: gettext("Stores your privacy choices for this browser")
          },
          %{
            name: "pk_consent_version",
            kind: "localStorage",
            duration: gettext("Until cleared"),
            purpose:
              gettext("Remembers which version of our policies you made your choices under")
          },
          %{
            name: "pk_consent_revoke_pending",
            kind: "localStorage",
            duration: gettext("Until your withdrawal reaches our server"),
            purpose: gettext("Makes sure a withdrawn consent is also withdrawn on our server")
          },
          %{
            name: "pk_consent_synced",
            kind: "sessionStorage",
            duration: gettext("Until you close the browser"),
            purpose:
              gettext(
                "Remembers that your choices were already compared with our server, and whether your browser sent Global Privacy Control"
              )
          },
          %{
            name: "pk_consent_account",
            kind: "sessionStorage",
            duration: gettext("Until you close the browser"),
            purpose:
              gettext(
                "Notices when another account signs in on this browser, so the choices in force are recorded for that account"
              )
          },
          # Written only by a browser that has no sessionStorage.
          %{
            name: "pk_consent_synced_at",
            kind: "localStorage",
            duration: gettext("Until cleared"),
            purpose: gettext("Remembers that your choices were already compared with our server")
          }
        ]
      }
    ]
  end

  defp consent_record_data do
    [
      Consent.log_enabled?() &&
        gettext("The choices you made, when, and under which policy version"),
      Consent.log_enabled?() &&
        gettext("Your language, the policy language, and policy template versions"),
      Consent.log_enabled?() && gettext("Your account, when you are signed in"),
      Consent.log_enabled?() && Consent.log_ip?() && gettext("Your IP address"),
      Consent.log_enabled?() && Consent.log_user_agent?() &&
        gettext("A hash of your browser's User-Agent")
    ]
    |> Enum.filter(&is_binary/1)
  end

  # NOTE: Legal deliberately does NOT implement
  # `PhoenixKit.Module.reserved_route_prefixes/0`.
  #
  # Generated pages are stored as Publishing posts in the group slugged
  # @legal_blog_slug ("legal"), and Publishing's `/:language/:group/*path`
  # catch-all serves them directly at `/legal` and `/legal/:slug` — with
  # language prefixes, translations, and in-place editing handled by
  # Publishing like any other group. That is the intended division of
  # labour: Legal generates content, Publishing renders it.
  #
  # 0.1.6 briefly reserved "legal" here so a host-app LiveView could own
  # the route instead. The motivation was an SEO defect — publishing-served
  # pages canonicalized to "/" because the public controller never assigned
  # `:url_path`, and Google dropped them as duplicates. That defect was
  # fixed at its source in phoenix_kit_publishing 0.2.3 (the `assign_url_path`
  # plug in `Web.Controller`), which shipped the same day. The reservation
  # then only removed `/legal` from Publishing's dispatch while nothing
  # replaced it — no LiveView ships with this module — so every host app
  # that hadn't hand-written one started 404ing. Reverted in 0.1.7.

  # ===================================
  # PAGE GENERATION
  # ===================================

  @doc """
  Generate a legal page from template.

  A new page is a draft. A language the page already has is rewritten in
  place, published or not. A language a published page lacks is written to a
  draft version beside the live one, which `publish_page/2` then publishes.

  ## Parameters
  - page_type: Page type slug (e.g., "privacy-policy")
  - opts: Keyword options
    - :language - Language code (default: "en")
    - :scope - User scope for audit trail

  ## Returns
  - `{:ok, post}` on success; the template's locale and version are
    recorded (`generated_page_templates/0`)
  - `{:error, :publishing_unavailable}` when no page store is installed
    (see `PageStore`; `render_page/2` still renders)
  - `{:error, {:data_collection, reason}}` when what the site's modules
    declare could not be gathered — the page is not written from a partial
    list, and the cookie policy's fingerprint is left as it was
  - `{:error, reason}` on failure
  """
  @spec generate_page(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def generate_page(page_type, opts \\ []) do
    default_language = publishing_module().get_primary_language()
    language = Keyword.get(opts, :language) || default_language
    scope = Keyword.get(opts, :scope, nil)

    with {:ok, _} <- ensure_legal_blog(),
         {:ok, page} <- render_page(page_type, language: language),
         {:ok, post} <- create_or_update_legal_post(page, scope) do
      remember_collection(page_type, scope)
      remember_template(page, scope)
      {:ok, post}
    end
  end

  @doc """
  Renders a legal page without storing it: the page's Markdown in
  `:language` (default `"en"`), from the locale-keyed template with English
  fallback (`TemplateGenerator.resolve/2`).

  For hosts that serve legal pages themselves — without Publishing, or in
  addition to it. Returns `{:ok, page}` where `page` has `:slug`, `:title`,
  `:content` (Markdown, headed by the title), `:language` (what was asked),
  `:locale` (what the text is in; `"en"` after a fallback) and
  `:template_version` (`TemplateGenerator.template_version/2`), or
  `{:error, :unknown_page_type | {:data_collection, _} | term()}`.
  """
  @spec render_page(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def render_page(page_type, opts \\ []) do
    language = Keyword.get(opts, :language) || "en"

    with {:ok, page_config} <- get_page_config(page_type),
         {_, locale} = resolved = TemplateGenerator.resolve(page_config.template, language),
         {:ok, context} <- build_template_context(locale),
         {:ok, content, version} <- TemplateGenerator.render_resolved(resolved, context) do
      title = translate_title(page_config.title, locale)

      {:ok,
       %{
         slug: page_config.slug,
         title: title,
         content: "# #{title}\n\n#{content}",
         language: language,
         locale: locale,
         template_version: version
       }}
    end
  end

  @page_templates_key "legal_page_templates"

  @doc """
  What each generated page was last written from, per language:
  `%{"privacy-policy" => %{"et" => %{"locale" => "et", "template_version" =>
  "sha256:…", "generated_at" => "…"}}}`. `"locale"` differs from the
  language key when the page fell back to English. Every inner key is a
  language code; the store's primary language that the consent record also
  keeps per page (`"_primary"`) is not part of this answer.
  """
  @spec generated_page_templates() :: map()
  def generated_page_templates do
    case Settings.get_json_setting(@page_templates_key, %{}) do
      %{} = map ->
        map
        |> Map.drop(["items"])
        |> Map.new(fn
          {slug, %{} = page} -> {slug, Map.delete(page, "_primary")}
          other -> other
        end)

      _ ->
        %{}
    end
  rescue
    _ -> %{}
  end

  # Best-effort, like `remember_collection/2`: losing it only loses the
  # hint, never the page.
  defp remember_template(page, scope) do
    entry = %{
      "locale" => page.locale,
      "template_version" => page.template_version,
      "generated_at" => DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
    }

    opts =
      case actor_uuid(scope) do
        uuid when is_binary(uuid) -> [actor_uuid: uuid]
        _ -> []
      end

    # Generations for different pages and languages update the same settings row.
    # The transaction lock also serializes the first write when the row is absent.
    repo = PhoenixKit.RepoHelper.repo()

    repo.transaction(fn ->
      repo.query!("SELECT pg_advisory_xact_lock(hashtext($1)::bigint)", [@page_templates_key])

      current =
        case fresh_json_setting(@page_templates_key, %{}) do
          %{} = map -> map
          _ -> %{}
        end

      put_setting(
        :json,
        @page_templates_key,
        put_page_record(current, page.slug, page.language, entry, &primary_store_language/0),
        opts
      )
    end)

    # Core's write invalidates the settings cache inside the transaction, so
    # a consent write in another process can refill it from the row as it was
    # before this commit, and `policy_record/1` would keep naming the previous
    # template until the entry expires. Invalidating again once it is
    # committed closes that window.
    PhoenixKit.Cache.invalidate_now(:settings, [@page_templates_key])
    :ok
  rescue
    _ -> :ok
  end

  @doc false
  # The recorded map with `entry` under `slug`/`language` and the store's
  # primary language under `slug`/`"_primary"` (when `primary` answers one).
  @spec put_page_record(map(), String.t(), String.t(), map(), (-> String.t() | nil)) :: map()
  def put_page_record(current, slug, language, entry, primary) do
    page =
      case Map.get(current, slug) do
        %{} = page -> page
        _ -> %{}
      end
      |> Map.put(language, entry)
      |> put_primary_language(primary)

    Map.put(current, slug, page)
  end

  @doc """
  Records the requested locale and template provenance for each required policy.
  A generated entry describes the most recent generation for the matching language
  or the store's primary language. Otherwise the template is resolved at decision
  time. The per-page `"template_sources"` field distinguishes these cases.

  Publishing can independently edit, publish or trash a generated page. These
  fingerprints identify template files and do not establish which published
  revision a visitor opened.
  """
  @spec policy_record(String.t() | nil) :: map()
  def policy_record(language) do
    language = clean_locale(language)

    # Cached readers only: this runs on every consent write.
    recorded =
      case cached_json(@page_templates_key, %{}) do
        %{} = map -> map
        _ -> %{}
      end

    frameworks =
      case cached_json("legal_frameworks", %{"items" => []}) do
        %{"items" => ids} when is_list(ids) -> Enum.filter(ids, &Map.has_key?(@frameworks, &1))
        _ -> []
      end

    pages =
      frameworks
      |> get_required_pages_for_frameworks()
      |> Enum.flat_map(fn slug ->
        case get_page_config(slug) do
          {:ok, config} -> [config]
          _ -> []
        end
      end)

    templates =
      Map.new(pages, fn config ->
        {config.slug, policy_template(config, language, recorded)}
      end)

    policy_locale =
      case templates["privacy-policy"] do
        nil -> TemplateGenerator.resolved_locale("privacy_policy.eex", language)
        template -> template.locale
      end

    %{
      "locale" => language,
      "policy_locale" => policy_locale,
      "template_versions" => Map.new(templates, fn {slug, entry} -> {slug, entry.version} end),
      "template_sources" => Map.new(templates, fn {slug, entry} -> {slug, entry.source} end)
    }
  rescue
    _ -> %{"locale" => clean_locale(language)}
  end

  defp cached_json(key, default) do
    case Settings.get_json_setting_cached(key, default) do
      value when is_binary(value) ->
        case JSON.decode(value) do
          {:ok, decoded} -> decoded
          _ -> default
        end

      value ->
        value
    end
  end

  defp put_primary_language(page, primary) do
    case primary.() do
      lang when is_binary(lang) and lang != "" -> Map.put(page, "_primary", lang)
      _ -> page
    end
  rescue
    _ -> page
  end

  defp primary_store_language do
    if PageStore.available?(), do: publishing_module().get_primary_language()
  end

  defp policy_template(config, language, recorded) do
    pages = recorded[config.slug]

    entry =
      if is_map(pages) and PageStore.available?() do
        recorded_translation(pages, language || "en")
      end

    case entry do
      %{"template_version" => version, "locale" => locale} ->
        %{version: version, locale: locale, source: "generated"}

      nil ->
        # One resolution for both: the version and the locale describe the
        # same file.
        {locale, version} = TemplateGenerator.resolved_template(config.template, language)
        %{version: version, locale: locale, source: "resolved"}
    end
  end

  defp recorded_translation(pages, language) do
    normalized =
      for {key, %{"template_version" => version, "locale" => locale} = entry} <- pages,
          is_binary(key) and is_binary(version) and is_binary(locale),
          into: %{},
          do: {normalize_language(key), entry}

    full = normalize_language(language)
    base = full |> String.split("-") |> hd()
    primary = pages["_primary"]

    normalized[full] || normalized[base] ||
      (is_binary(primary) && normalized[normalize_language(primary)]) || nil
  end

  defp normalize_language(language), do: language |> String.downcase() |> String.replace("_", "-")

  @doc false
  # A language code (`et`, `et-EE`, `zh_Hant`), at most 16 characters, or nil.
  # Template resolution accepts the same codes (`TemplateGenerator.clean_locale/1`).
  @spec clean_locale(term()) :: String.t() | nil
  defdelegate clean_locale(locale), to: TemplateGenerator

  @doc """
  Publish a legal page by slug.

  Publishing a page is what makes it publicly reachable: Publishing serves only
  posts with an `active_version_uuid`, so a generated-but-unpublished page 404s
  at `/legal/:slug` even though it exists and is visible in the admin.

  ## Parameters
  - page_slug: The slug of the page to publish (e.g., "cookie-policy")
  - opts: Keyword options
    - :scope - User scope for the audit trail
    - :version - Version number to publish (defaults to the draft waiting
      beside the live version, if any, else to the post's current version)

  ## Returns
  - `{:ok, post}` on success — the post re-read after publishing, so its
    `metadata.status` reflects the new state
  - `{:error, :page_not_found}` when no page exists for the slug
  - `{:error, reason}` on failure
  """
  @spec publish_page(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def publish_page(page_slug, opts \\ []) do
    scope = Keyword.get(opts, :scope, nil)

    case publishing_module().read_post(@legal_blog_slug, page_slug) do
      {:ok, post} ->
        # Publishing refuses to write status="published" through update_post/4:
        # `deferred_publish_status/1` drops the value, because status and
        # `active_version_uuid` must be set in a single transaction or a
        # rolled-back publish leaves a post reading "published" with no active
        # version. `publish_version/4` IS that transaction.
        #
        # Going through update_post/4 therefore returned {:ok, post} while
        # changing nothing — the version stayed "draft", `active_version_uuid`
        # stayed NULL, and the public URL 404'd, including from the admin
        # "Publish" button. Silent because update_post/4 still succeeds (#11).
        version =
          Keyword.get(opts, :version) || waiting_draft_version(post) || post[:version] || 1

        case publishing_module().publish_version(@legal_blog_slug, post.uuid, version,
               actor_uuid: actor_uuid(scope)
             ) do
          :ok -> publishing_module().read_post(@legal_blog_slug, page_slug)
          {:error, reason} -> {:error, reason}
        end

      {:error, :not_found} ->
        {:error, :page_not_found}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # `publish_version/4` audits by `:actor_uuid`; it does not read the `:scope`
  # that `update_post/4` accepts, so a scope passed straight through would be
  # silently dropped from the audit trail.
  defp actor_uuid(nil), do: nil
  defp actor_uuid(scope), do: get_in(scope, [Access.key(:user), Access.key(:uuid)])

  @doc """
  Generate all required pages for selected frameworks.

  ## Parameters
  - opts: Keyword options
    - :language - Language code (default: "en")
    - :scope - User scope for audit trail
    - :include_optional - Include optional pages (default: false)

  ## Returns
  - `{:ok, results}` - Map of page_type => result
  """
  @spec generate_all_pages(keyword()) :: {:ok, map()}
  def generate_all_pages(opts \\ []) do
    include_optional = Keyword.get(opts, :include_optional, false)
    frameworks = get_selected_frameworks(fresh: true)

    pages =
      if include_optional do
        get_all_pages_for_frameworks(frameworks)
      else
        get_required_pages_for_frameworks(frameworks)
      end

    results =
      pages
      |> Enum.map(fn page_type ->
        {page_type, generate_page(page_type, opts)}
      end)
      |> Map.new()

    {:ok, results}
  end

  @doc """
  List generated legal pages.
  """
  @spec list_generated_pages() :: list(map())
  def list_generated_pages do
    if publishing_enabled?() do
      posts = publishing_module().list_posts(@legal_blog_slug)

      Enum.map(posts, fn post ->
        %{
          uuid: post.uuid,
          slug: post.slug,
          title: get_in(post, [:metadata, :title]) || post.slug,
          status: get_in(post, [:metadata, :status]) || "draft",
          published_at: get_in(post, [:metadata, :published_at]),
          # Publishing puts the content timestamp at the TOP level of its post
          # map, as `:content_updated_at` — its `:metadata` map has no
          # `:updated_at` key at all (`DBStorage.Mapper.build_metadata/5`).
          # Reading only the metadata key made this field permanently `nil`, and
          # with it `get_auto_policy_version/0` permanently fell back to the
          # manual setting: editing a policy page never bumped the consent
          # version, so visitors were never re-prompted to consent. The metadata
          # read stays as a fallback for older Publishing releases.
          updated_at: live_updated_at(post),
          # A draft waiting beside the live version, or nil.
          draft_version: waiting_draft_version(post),
          language_statuses: post[:language_statuses] || %{},
          available_languages: post[:available_languages] || []
        }
      end)
    else
      []
    end
  rescue
    e ->
      require Logger
      Logger.error("Legal.list_generated_pages failed: #{inspect(e)}")
      []
  end

  # The list describes each post's newest version. With a draft beside the live
  # one that is the draft's timestamp, and the consent version derived from it
  # would ask every visitor again before the text they see has changed.
  defp live_updated_at(post) do
    live = live_version(post)

    with true <- live != nil and post[:version] != live,
         {:ok, %{content_updated_at: %{} = updated_at}} <-
           publishing_module().read_post(@legal_blog_slug, post.slug) do
      updated_at
    else
      _ -> post[:content_updated_at] || get_in(post, [:metadata, :updated_at])
    end
  end

  @doc """
  Diagnose problems with legal pages.

  Returns a map with:
  - :status — :ok | :needs_reset
  - :issues — list of detected problems (translated); only these lead to
    `:needs_reset`
  - :notes — informational lines (translated) that need no action
  - :trashed_count — number of trashed legal posts
  - :orphaned_slugs — trashed posts whose slug is a page type

  A trashed legal post is not a problem: generating that page restores the
  trashed post (`restore_post/2`) and writes the new text into it. So
  trashed posts are reported as a note and never make the status
  `:needs_reset`, whose Reset deletes the whole group, published pages
  included. `:needs_reset` is kept for a collision the store cannot restore;
  none is detected today.
  """
  @spec diagnose_legal_pages() :: map()
  def diagnose_legal_pages do
    trashed =
      try do
        publishing_module().list_posts_by_status(@legal_blog_slug, "trashed")
      rescue
        _ -> []
      end

    trashed_slugs = MapSet.new(Enum.map(trashed, & &1[:slug]))
    orphaned = MapSet.intersection(trashed_slugs, MapSet.new(Map.keys(@page_types)))

    # Only a page type can be generated again: another post trashed in the
    # group is counted, but nothing here restores it.
    restorable = MapSet.size(orphaned)

    notes =
      if restorable > 0,
        do: [
          ngettext(
            "%{count} legal page is in the trash; generating it again restores it.",
            "%{count} legal pages are in the trash; generating them again restores them.",
            restorable
          )
        ],
        else: []

    issues = []

    %{
      status: if(issues == [], do: :ok, else: :needs_reset),
      issues: issues,
      notes: notes,
      trashed_count: length(trashed),
      orphaned_slugs: MapSet.to_list(orphaned)
    }
  end

  @doc """
  Reset legal pages by removing the "legal" group and all its posts.
  Only works when diagnose_legal_pages() returns :needs_reset.

  After reset, call ensure_legal_blog() + generate_all_pages() to recreate.
  """
  @spec reset_legal_pages() :: {:ok, :reset_complete} | {:error, term()}
  def reset_legal_pages do
    case diagnose_legal_pages() do
      %{status: :ok} ->
        {:error, :no_issues_detected}

      %{status: :needs_reset} ->
        case publishing_module().remove_group(@legal_blog_slug, force: true) do
          {:ok, _} -> {:ok, :reset_complete}
          {:error, reason} -> {:error, reason}
        end
    end
  end

  @doc """
  Get pages required for given frameworks.
  """
  @spec get_required_pages_for_frameworks(list(String.t())) :: list(String.t())
  def get_required_pages_for_frameworks(framework_ids) do
    framework_ids
    |> Enum.flat_map(fn id ->
      case Map.get(@frameworks, id) do
        nil -> []
        framework -> framework.required_pages
      end
    end)
    |> Enum.uniq()
  end

  @doc """
  Get all pages (required + optional) for given frameworks.
  """
  @spec get_all_pages_for_frameworks(list(String.t())) :: list(String.t())
  def get_all_pages_for_frameworks(framework_ids) do
    framework_ids
    |> Enum.flat_map(fn id ->
      case Map.get(@frameworks, id) do
        nil -> []
        framework -> framework.required_pages ++ framework.optional_pages
      end
    end)
    |> Enum.uniq()
  end

  # ===================================
  # PRIVATE HELPERS
  # ===================================

  # Dummy function to mark strings for `mix gettext.extract`. Never called —
  # extraction now targets this module's own catalogue under `priv/gettext/`
  # via `PhoenixKit.Modules.Legal.Gettext`. Runtime translation of page
  # titles happens via `translate_title/2`; tab labels resolve through the
  # `gettext_backend:` field on the `Tab` struct.
  @doc false
  def __extract_strings__ do
    [
      # Tab labels (rendered by host via Tab.localized_label/1)
      gettext("Legal"),
      # Page titles (resolved at runtime via translate_title/2)
      gettext("Privacy Policy"),
      gettext("Cookie Policy"),
      gettext("Terms of Service"),
      gettext("Do Not Sell My Personal Information"),
      gettext("Data Retention Policy"),
      gettext("CCPA Notice at Collection"),
      gettext("Acceptable Use Policy")
    ]
  end

  defp translate_title(title, language) do
    Gettext.with_locale(PhoenixKit.Modules.Legal.Gettext, language, fn ->
      Gettext.gettext(PhoenixKit.Modules.Legal.Gettext, title)
    end)
  end

  defp publishing_enabled? do
    publishing_module().enabled?()
  rescue
    _ -> false
  end

  # Every page-store call goes through the adapter (`PageStore.adapter/0`):
  # Publishing when installed, else a host store or `PageStore.None`.
  defp publishing_module, do: PageStore.adapter()

  @doc false
  def ensure_legal_blog do
    # First check if legal blog already exists
    case publishing_module().fetch_group(@legal_blog_slug) do
      {:ok, _existing_blog} ->
        {:ok, :exists}

      {:error, :publishing_unavailable} = unavailable ->
        unavailable

      {:error, :not_found} ->
        # Blog doesn't exist, create it
        case publishing_module().add_group("Legal",
               mode: "slug",
               slug: @legal_blog_slug,
               type: "legal"
             ) do
          {:ok, _blog} -> {:ok, :created}
          {:error, :already_exists} -> {:ok, :exists}
          {:error, reason} -> {:error, reason}
        end
    end
  rescue
    e -> {:error, e}
  end

  @doc false
  def get_page_config(page_type) do
    case Map.get(@page_types, page_type) do
      nil -> {:error, :unknown_page_type}
      map -> {:ok, PageType.from_map(map)}
    end
  end

  # The cookie policy is written from what the modules declare; remembering
  # that list is what lets the settings page say when the policy has fallen
  # behind it. A failed write only loses that hint.
  #
  # It is a settings write like any other, so it carries who generated the
  # page; without a scope (a script, a task) nobody is named.
  @doc false
  @spec remember_collection(String.t(), map() | nil) :: :ok
  def remember_collection("cookie-policy", scope) do
    opts =
      case actor_uuid(scope) do
        uuid when is_binary(uuid) -> [actor_uuid: uuid]
        _ -> []
      end

    DataCollection.remember_generated(opts)
    :ok
  rescue
    _ -> :ok
  end

  def remember_collection(_page_type, _scope), do: :ok

  defp build_template_context(language) do
    with {:ok, data_collection} <- template_collection(language) do
      company = get_company_info(fresh: true)
      dpo = get_dpo_contact()
      frameworks = get_selected_frameworks(fresh: true)

      # Format full address from individual fields
      company_address = format_company_address(company)

      # Use site_url from General Settings (consolidated location)
      website_url = Settings.get_setting("site_url", "")

      {:ok,
       %{
         company_name: company["name"] || "",
         company_address: company_address,
         company_country: get_country_name(company["country"]),
         company_website: website_url,
         registration_number: company["registration_number"] || "",
         vat_number: company["vat_number"] || "",
         dpo_name: dpo["name"] || "",
         dpo_email: dpo["email"] || "",
         dpo_phone: dpo["phone"] || "",
         dpo_address: dpo["address"] || "",
         frameworks: frameworks,
         effective_date: Date.utc_today() |> Date.to_string(),
         data_collection: data_collection
       }}
    end
  end

  # What the policy lists, by consent category, in the page's language. Each
  # entry gains the words for its legal ground, and every piece of declared
  # text is made safe for the Markdown it is printed into, so a template
  # needs no logic.
  #
  # The operator's hidden keys are read from the setting itself, like the
  # company details and the frameworks: another node's change to them is not in
  # this node's cache, and the policy would name what was hidden, or leave out
  # what was put back.
  #
  # A list that cannot be gathered is an error, not an empty list: a policy
  # generated from nothing would tell visitors the site collects nothing.
  @doc false
  @spec template_collection(String.t(), keyword()) ::
          {:ok, %{String.t() => [map()]}} | {:error, {:data_collection, term()}}
  def template_collection(language, opts \\ []) do
    case DataCollection.fetch_declared(language, opts) do
      {:ok, entries} ->
        {:ok,
         entries
         |> DataCollection.listed(hidden: DataCollection.hidden_keys(fresh: true))
         |> Enum.map(&Map.put(&1, :basis, basis_in(language, &1.mode)))
         |> Enum.map(&markdown_safe/1)
         |> DataCollection.by_category()}

      {:error, reason} ->
        {:error, {:data_collection, reason}}
    end
  end

  defp basis_in(language, mode) do
    Gettext.with_locale(PhoenixKit.Modules.Legal.Gettext, language, fn ->
      DataCollection.basis_label(mode)
    end)
  end

  # Declared text is another module's, and it is printed into table rows and
  # headings: a `|` would start a new cell and a line break would end the
  # row. A backslash-escaped pipe reads as a plain one anywhere in Markdown.
  defp markdown_safe(entry) do
    %{
      entry
      | title: markdown_text(entry.title),
        description: markdown_text(entry.description),
        basis: markdown_text(entry.basis),
        retention: entry.retention && markdown_text(entry.retention),
        data: Enum.map(entry.data, &markdown_text/1),
        storage:
          Enum.map(entry.storage, fn item ->
            Map.new(item, fn {field, text} -> {field, markdown_text(text)} end)
          end)
    }
  end

  defp markdown_text(text) when is_binary(text) do
    text
    |> String.replace(~r/\s*[\r\n]+\s*/, " ")
    |> String.replace("|", "\\|")
  end

  defp format_company_address(company) do
    [
      company["address_line1"],
      company["address_line2"],
      [company["city"], company["state"]]
      |> Enum.reject(&(&1 == "" or is_nil(&1)))
      |> Enum.join(", "),
      company["postal_code"],
      get_country_name(company["country"])
    ]
    |> Enum.reject(&(&1 == "" or is_nil(&1)))
    |> Enum.join("\n")
  end

  defp get_country_name(nil), do: ""
  defp get_country_name(""), do: ""

  defp get_country_name(country_code) do
    case BeamLabCountries.get(country_code) do
      nil -> country_code
      country -> country.name
    end
  end

  defp create_or_update_legal_post(page, scope) do
    case publishing_module().read_post(@legal_blog_slug, page.slug) do
      {:ok, existing_post} ->
        update_existing_legal_post(existing_post, page, scope)

      {:error, :not_found} ->
        create_or_restore_legal_post(page, scope)

      # Any other read failure (the store is unavailable, the database
      # refused) is passed on as it came, so the settings page can say what
      # it was instead of showing an inspected CaseClauseError.
      {:error, reason} ->
        {:error, reason}
    end
  rescue
    e -> {:error, e}
  end

  defp create_or_restore_legal_post(page, scope) do
    trashed = publishing_module().list_posts_by_status(@legal_blog_slug, "trashed")
    trashed_match = Enum.find(trashed, fn p -> p[:slug] == page.slug end)

    case trashed_match do
      nil ->
        create_new_legal_post(page, scope)

      trashed_post ->
        restore_and_update_legal_post(trashed_post, page, scope)
    end
  end

  defp restore_and_update_legal_post(trashed_post, page, scope) do
    with {:ok, _} <- publishing_module().restore_post(@legal_blog_slug, trashed_post[:uuid]),
         {:ok, restored_post} <- publishing_module().read_post(@legal_blog_slug, page.slug) do
      update_existing_legal_post(restored_post, page, scope)
    end
  end

  # Handles updating a legal post that already exists. A language the post has
  # is rewritten where it is, published or not (the settings page asks first).
  # A language the live version lacks goes to a draft beside it: status belongs
  # to the version, so adding it to the live one would publish it unreviewed.
  defp update_existing_legal_post(existing_post, page, scope) do
    cond do
      page.language in (existing_post[:available_languages] || []) ->
        rewrite_language(existing_post, page, scope)

      live_version(existing_post) ->
        with {:ok, draft} <- draft_beside_live(existing_post, page, scope) do
          write_language(draft, page, scope)
        end

      true ->
        write_language(existing_post, page, scope)
    end
  end

  # The draft waiting beside the live version, so that several languages
  # collect in one draft; a copy of the live version when there is none.
  defp draft_beside_live(post, page, scope) do
    store = publishing_module()

    case waiting_draft_version(post) do
      nil ->
        if function_exported?(store, :create_version_from, 4),
          do:
            store.create_version_from(@legal_blog_slug, post.uuid, live_version(post),
              scope: scope
            ),
          else: {:error, :draft_version_unsupported}

      version ->
        store.read_post(@legal_blog_slug, page.slug, post[:language], version)
    end
  end

  # A draft holds copies of the live texts. One nobody edited is rewritten
  # with the live text, or publishing the draft would bring the old text back.
  defp rewrite_language(post, page, scope) do
    draft = waiting_draft_version(post)

    with {:ok, slot} <- read_language(page.slug, page.language, post[:version] || 1),
         {:ok, updated} <- update_translation(slot, page, scope),
         :ok <- rewrite_draft_copy(draft, slot, page, scope) do
      {:ok, updated}
    end
  end

  defp rewrite_draft_copy(nil, _live_slot, _page, _scope), do: :ok

  defp rewrite_draft_copy(version, %{content: content, language: language}, page, scope) do
    case read_language(page.slug, language, version) do
      {:ok, %{content: ^content, language: ^language} = copy} ->
        with {:ok, _} <- update_translation(copy, page, scope), do: :ok

      # Edited, or without this language: the draft keeps what it has.
      {:ok, _} ->
        :ok

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Note: add_language_to_post must NOT be called for an already-existing language — it falls into
  # a code path in Publishing that uses read_back_post with db_post=nil, causing it to look up a
  # UUID as a slug and return {:error, :not_found}.
  defp write_language(post, page, scope) do
    if page.language in (post[:available_languages] || []) do
      with {:ok, slot} <- read_language(page.slug, page.language, post[:version] || 1) do
        update_translation(slot, page, scope)
      end
    else
      add_translation(post, page, scope)
    end
  end

  defp read_language(slug, language, version),
    do: publishing_module().read_post(@legal_blog_slug, slug, language, version)

  # The number of the version visitors are served, or nil.
  defp live_version(post) do
    Enum.find_value(post[:version_statuses] || %{}, fn {number, status} ->
      status == "published" && number
    end)
  end

  # The newest draft made after the live version, or nil. One scheduled to go
  # live by itself is left alone: text added to it would skip the review.
  defp waiting_draft_version(post) do
    live = live_version(post)
    scheduled = post[:version_schedules] || %{}

    drafts =
      for {number, "draft"} <- post[:version_statuses] || %{},
          live && number > live,
          not is_map_key(scheduled, number),
          do: number

    Enum.max(drafts, fn -> nil end)
  end

  defp update_translation(%{language: language} = post, %{language: language} = page, scope) do
    publishing_module().update_post(
      @legal_blog_slug,
      post,
      %{"content" => page.content, "title" => page.title},
      scope: scope
    )
  end

  defp update_translation(_post, _page, _scope),
    do: {:error, :translation_unavailable}

  # Handles creating a new legal post from scratch. The post's first slot is
  # the store's primary language, so that slot always gets the primary
  # language's page (the English template when there is none for it). When
  # another language was asked for, its slot is added after that: a failed
  # second write leaves a complete primary draft, and the next generation
  # finds the post and only adds the language.
  defp create_new_legal_post(page, scope) do
    primary_language = publishing_module().get_primary_language()

    with {:ok, primary_page} <- primary_page(page, primary_language),
         {:ok, post} <-
           publishing_module().create_post(@legal_blog_slug, %{
             title: primary_page.title,
             slug: page.slug,
             scope: scope
           }),
         {:ok, primary_post} <-
           publishing_module().update_post(
             @legal_blog_slug,
             post,
             %{"content" => primary_page.content, "status" => "draft"},
             scope: scope
           ) do
      if page.language == primary_language do
        {:ok, primary_post}
      else
        remember_template(primary_page, scope)
        add_translation(post, page, scope)
      end
    end
  end

  defp primary_page(%{language: language} = page, language), do: {:ok, page}

  defp primary_page(page, primary_language),
    do: render_page(page.slug, language: primary_language)

  defp add_translation(post, page, scope) do
    # Use with instead of = to avoid MatchError when Publishing's read_back_post
    # returns {:error, :not_found} (bug: tries to look up UUID as a slug)
    with {:ok, lang_post} <-
           publishing_module().add_language_to_post(
             @legal_blog_slug,
             post[:uuid],
             page.language,
             post[:version] || 1
           ) do
      update_translation(lang_post, page, scope)
    end
  end

  defp stringify_keys(map) when is_map(map) do
    Map.new(map, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end
end
