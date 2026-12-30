defmodule PhoenixKit.Modules.Legal.CookieConsent do
  @moduledoc """
  Cookie consent widget component for GDPR/CCPA compliance.

  A refined glass-morphic consent interface with floating icon,
  preferences modal, and first-visit banner.

  ## Features

  - Floating cookie icon with position options (4 corners)
  - Glass-morphic preferences modal with category toggles
  - First-visit banner for opt-in frameworks
  - Google Consent Mode v2 integration
  - Cross-tab synchronization via localStorage
  - Dark mode support
  - Fully accessible (ARIA compliant)

  ## Examples

      <.cookie_consent
        frameworks={["gdpr"]}
        icon_position="bottom-right"
        policy_version="1.0"
        google_consent_mode={true}
      />
  """

  use Phoenix.Component
  use Gettext, backend: PhoenixKit.Modules.Legal.Gettext

  alias PhoenixKit.Modules.Legal
  alias PhoenixKit.Modules.Legal.Consent
  alias PhoenixKit.Modules.Legal.Web.CSP
  alias PhoenixKit.Users.Auth.Scope

  @opt_in_frameworks ~w(gdpr uk_gdpr lgpd pipeda)

  # Consent category names and descriptions are resolved at render time via
  # `translated_categories/0` so they follow the current Gettext locale.
  defp translated_categories do
    [
      %{
        id: "necessary",
        name: gettext("Essential"),
        icon: "🔒",
        description: gettext("Required for core functionality. These cannot be disabled."),
        always_enabled: true
      },
      %{
        id: "analytics",
        name: gettext("Analytics"),
        icon: "📊",
        description:
          gettext("Help us understand how you use our site to improve your experience.")
      },
      %{
        id: "marketing",
        name: gettext("Marketing"),
        icon: "📢",
        description: gettext("Used for personalized advertising and measuring ad effectiveness.")
      },
      %{
        id: "preferences",
        name: gettext("Preferences"),
        icon: "⚙️",
        description: gettext("Remember your settings like language and region preferences.")
      }
    ]
  end

  attr :frameworks, :list, default: [], doc: "Selected compliance frameworks"

  attr :consent_mode, :string,
    default: "strict",
    values: ~w(strict notice),
    doc: "Consent mode: strict (full compliance) or notice (simple notice)"

  attr :icon_position, :string,
    default: "bottom-right",
    values: ~w(bottom-left bottom-right top-left top-right),
    doc: "Position of floating icon"

  attr :policy_version, :string, default: "1.0", doc: "Policy version for consent tracking"

  attr :legal_index_url, :string, default: "/legal", doc: "URL to legal pages index"

  # Accepted for backward compatibility with PhoenixKit default layouts
  # (which pass these from Legal.get_consent_widget_config/0). The template
  # renders links via @legal_index_url only; these attrs are unused here but
  # are consumed by the JS-injected widget path via the config API.
  attr :cookie_policy_url, :string, default: nil
  attr :privacy_policy_url, :string, default: nil
  attr :legal_links, :list, default: []

  attr :google_consent_mode, :boolean, default: false, doc: "Enable Google Consent Mode v2"
  attr :class, :string, default: ""

  attr :phoenix_kit_current_scope, :any,
    default: nil,
    doc: "PhoenixKit scope for auth-based visibility check"

  # Core's layouts call this component with a fixed list of attributes, so
  # this one stays optional: left out, the modules are asked.
  attr :purposes, :map,
    default: nil,
    doc:
      "What each category covers, as category => titles. Default: what the site's modules declare"

  def cookie_consent(assigns) do
    assigns = assign_script_settings(assigns)

    if should_hide_for_user?(assigns[:phoenix_kit_current_scope]) do
      # Not nothing: the banner script injects a widget of its own on a page
      # that has neither element, which is how a hidden banner came back. From
      # this one it applies the decision already made, and shows no banner.
      ~H"""
      <div id="pk-consent-hidden" hidden {@script_settings}></div>
      """
    else
      render_cookie_consent(assigns)
    end
  end

  # What the banner script reads, on the widget and on its hidden stand-in.
  defp assign_script_settings(assigns) do
    # Icon only shown in strict mode with opt-in frameworks
    show_icon =
      assigns.consent_mode == "strict" and
        Enum.any?(assigns.frameworks, &(&1 in @opt_in_frameworks))

    assigns
    |> assign(:show_icon, show_icon)
    |> assign(:script_settings, %{
      "data-frameworks" => JSON.encode!(assigns.frameworks),
      "data-consent-mode" => assigns.consent_mode,
      "data-policy-version" => assigns.policy_version,
      "data-google-consent-mode" => to_string(assigns.google_consent_mode),
      "data-icon-position" => assigns.icon_position,
      "data-show-icon" => to_string(show_icon),
      "data-consent-endpoint" => Legal.consent_endpoint(),
      "data-cookie-name" => Consent.cookie_name(),
      "data-cookie-days" => Consent.cookie_days(),
      "data-reload-on-withdrawal" => to_string(Consent.reload_on_withdrawal?()),
      "data-account" => account_marker(assigns[:phoenix_kit_current_scope])
    })
  end

  defp should_hide_for_user?(%Scope{} = scope) do
    Scope.authenticated?(scope) and Legal.hide_for_authenticated?()
  end

  defp should_hide_for_user?(_), do: false

  @doc """
  The line the banner and the preferences show while the browser sends
  Global Privacy Control and marketing is off because of it.
  """
  @spec gpc_notice() :: String.t()
  def gpc_notice do
    gettext(
      "Your browser's Global Privacy Control is on, so we treat it as an opt-out of sale/sharing: Marketing is off."
    )
  end

  # Which account the page is for, as a short one-way marker, so the banner
  # script can compare its decision with the server again when another
  # account signs in on the same tab. Empty when the page is for nobody; left
  # out when the caller did not pass the scope (core 3.14.1 and older do not
  # in their own layouts), and then the comparison waits for the next browser
  # session.
  @doc false
  @spec account_marker(term()) :: String.t() | nil
  def account_marker(%Scope{} = scope) do
    case Scope.user_uuid(scope) do
      uuid when is_binary(uuid) ->
        :sha256
        |> :crypto.hash("phoenix_kit_legal consent account:" <> uuid)
        |> Base.encode16(case: :lower)
        |> binary_part(0, 12)

      _ ->
        ""
    end
  end

  def account_marker(_scope), do: nil

  defp render_cookie_consent(assigns) do
    assigns =
      assigns
      |> assign(:categories, translated_categories())
      |> assign(:purposes, assigns[:purposes] || Legal.consent_purposes())

    ~H"""
    <div
      id="pk-consent-root"
      phx-hook="CookieConsent"
      class={["pk-consent-widget", @class]}
      {@script_settings}
    >
      <%!-- Custom Styles using daisyUI CSS variables --%>
      <style nonce={CSP.nonce(:style)}>
        .pk-consent-widget {
          --pk-bg: var(--color-base-100);
          --pk-bg-alt: var(--color-base-200);
          --pk-border: var(--color-base-300);
          --pk-text: var(--color-base-content);
          --pk-text-muted: color-mix(in oklab, var(--color-base-content) 60%, transparent);
          --pk-primary: var(--color-primary);
          --pk-primary-content: var(--color-primary-content);
          --pk-primary-soft: color-mix(in oklab, var(--color-primary) 10%, transparent);
          --pk-primary-glow: color-mix(in oklab, var(--color-primary) 40%, transparent);
          --pk-shadow: 0 8px 32px color-mix(in oklab, var(--color-base-content) 12%, transparent);
        }

        @keyframes pk-breathe {
          0%, 100% {
            box-shadow: 0 0 0 0 var(--pk-primary-glow),
                        0 4px 12px color-mix(in oklab, var(--color-base-content) 15%, transparent);
          }
          50% {
            box-shadow: 0 0 0 8px transparent,
                        0 4px 16px color-mix(in oklab, var(--color-base-content) 20%, transparent);
          }
        }

        @keyframes pk-slide-up {
          from {
            opacity: 0;
            transform: translateY(20px);
          }
          to {
            opacity: 1;
            transform: translateY(0);
          }
        }

        @keyframes pk-fade-in {
          from { opacity: 0; }
          to { opacity: 1; }
        }

        .pk-floating-icon {
          animation: pk-breathe 3s ease-in-out infinite;
          transition: transform 0.2s cubic-bezier(0.34, 1.56, 0.64, 1),
                      box-shadow 0.2s ease;
        }

        .pk-floating-icon:hover {
          transform: scale(1.1);
          animation: none;
          box-shadow: 0 0 0 4px var(--pk-primary-glow),
                      0 8px 24px color-mix(in oklab, var(--color-base-content) 25%, transparent);
        }

        .pk-floating-icon:active {
          transform: scale(0.95);
        }

        .pk-banner {
          animation: pk-slide-up 0.4s cubic-bezier(0.16, 1, 0.3, 1) forwards;
        }

        .pk-modal-backdrop {
          animation: pk-fade-in 0.2s ease forwards;
        }

        .pk-modal-content {
          animation: pk-slide-up 0.3s cubic-bezier(0.16, 1, 0.3, 1) forwards;
        }

        .pk-glass {
          background: color-mix(in oklab, var(--color-base-100) 98%, transparent);
          backdrop-filter: blur(20px) saturate(180%);
          -webkit-backdrop-filter: blur(20px) saturate(180%);
          border: 1px solid var(--pk-border);
          box-shadow: var(--pk-shadow);
        }

        .pk-category-card {
          transition: all 0.2s ease;
          background: var(--pk-bg-alt);
          border: 1px solid var(--pk-border);
        }

        .pk-category-card:hover {
          transform: translateY(-2px);
          box-shadow: 0 4px 12px color-mix(in oklab, var(--color-base-content) 10%, transparent);
        }
      </style>

      <%!-- Floating Icon (only for opt-in frameworks) --%>
      <%= if @show_icon do %>
        <button
          id="pk-consent-icon"
          type="button"
          data-pkl-consent="openPreferences"
          class={[
            "pk-floating-icon pk-glass fixed z-50 w-12 h-12 rounded-full",
            "flex items-center justify-center cursor-pointer",
            "focus:outline-none focus:ring-2 focus:ring-primary focus:ring-offset-2",
            icon_position_class(@icon_position)
          ]}
          aria-label={gettext("Cookie preferences")}
          title={gettext("Cookie preferences")}
        >
          <svg class="w-6 h-6 text-primary" viewBox="0 0 24 24" fill="currentColor">
            <path d="M12 2C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zm-1 17.93c-3.95-.49-7-3.85-7-7.93 0-.62.08-1.21.21-1.79L9 15v1c0 1.1.9 2 2 2v1.93zm6.9-2.54c-.26-.81-1-1.39-1.9-1.39h-1v-3c0-.55-.45-1-1-1H8v-2h2c.55 0 1-.45 1-1V7h2c1.1 0 2-.9 2-2v-.41c2.93 1.19 5 4.06 5 7.41 0 2.08-.8 3.97-2.1 5.39z" />
          </svg>
        </button>
      <% end %>

      <%!-- First Visit Banner --%>
      <div
        id="pk-consent-banner"
        class="pk-banner pk-glass fixed bottom-0 left-0 right-0 z-50 hidden"
        role="dialog"
        aria-label={gettext("Cookie consent")}
        aria-hidden="true"
      >
        <div class="max-w-5xl mx-auto px-4 py-4 sm:px-6 sm:py-5">
          <div class="flex flex-col sm:flex-row items-start sm:items-center gap-4">
            <%!-- Cookie Icon & Text --%>
            <div class="flex-1 flex items-start gap-3">
              <div class="flex-shrink-0 w-10 h-10 rounded-full bg-primary/10 flex items-center justify-center">
                <svg class="w-5 h-5 text-primary" viewBox="0 0 24 24" fill="currentColor">
                  <path d="M12 2C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zm-1 17.93c-3.95-.49-7-3.85-7-7.93 0-.62.08-1.21.21-1.79L9 15v1c0 1.1.9 2 2 2v1.93zm6.9-2.54c-.26-.81-1-1.39-1.9-1.39h-1v-3c0-.55-.45-1-1-1H8v-2h2c.55 0 1-.45 1-1V7h2c1.1 0 2-.9 2-2v-.41c2.93 1.19 5 4.06 5 7.41 0 2.08-.8 3.97-2.1 5.39z" />
                </svg>
              </div>
              <div>
                <h3 class="font-semibold text-base-content text-sm sm:text-base">
                  {gettext("We value your privacy")}
                </h3>
                <p class="text-base-content/80 text-xs sm:text-sm mt-0.5 leading-relaxed max-w-xl">
                  {gettext(
                    "We use cookies to enhance your browsing experience and analyze our traffic."
                  )}
                  {" "}
                  <a
                    href={@legal_index_url}
                    class="link link-primary text-xs sm:text-sm"
                  >
                    {gettext("Legal")}
                  </a>
                </p>
                <p
                  id="pk-consent-gpc-banner"
                  class="text-base-content/80 text-xs sm:text-sm mt-1 leading-relaxed max-w-xl"
                  hidden
                >
                  {gpc_notice()}
                </p>
              </div>
            </div>

            <%!-- Action Buttons --%>
            <div class="flex items-center gap-2 w-full sm:w-auto">
              <button
                type="button"
                data-pkl-consent="openPreferences"
                class="btn btn-ghost btn-sm flex-1 sm:flex-none text-xs sm:text-sm"
              >
                {gettext("Customize")}
              </button>
              <button
                type="button"
                data-pkl-consent="rejectAll"
                class="btn btn-outline btn-sm flex-1 sm:flex-none text-xs sm:text-sm"
              >
                {gettext("Reject")}
              </button>
              <button
                type="button"
                data-pkl-consent="acceptAll"
                class="btn btn-primary btn-sm flex-1 sm:flex-none text-xs sm:text-sm"
              >
                {gettext("Accept All")}
              </button>
            </div>
          </div>
        </div>
      </div>

      <%!-- Preferences Modal --%>
      <div
        id="pk-consent-modal"
        class="fixed inset-0 z-[100] hidden"
        role="dialog"
        aria-modal="true"
        aria-label={gettext("Cookie preferences")}
      >
        <%!-- Backdrop --%>
        <div
          class="pk-modal-backdrop absolute inset-0 bg-base-100/70 backdrop-blur-sm"
          data-pkl-consent="closePreferences"
        >
        </div>

        <%!-- Modal Content --%>
        <div class="absolute inset-0 flex items-center justify-center p-4 pointer-events-none">
          <div class="pk-modal-content pk-glass rounded-2xl w-full max-w-lg max-h-[85vh] overflow-hidden pointer-events-auto">
            <%!-- Header --%>
            <div class="flex items-center justify-between px-6 py-4 border-b border-base-300/50">
              <div class="flex items-center gap-3">
                <div class="w-10 h-10 rounded-full bg-primary/10 flex items-center justify-center">
                  <svg class="w-5 h-5 text-primary" viewBox="0 0 24 24" fill="currentColor">
                    <path d="M12 1L3 5v6c0 5.55 3.84 10.74 9 12 5.16-1.26 9-6.45 9-12V5l-9-4zm0 10.99h7c-.53 4.12-3.28 7.79-7 8.94V12H5V6.3l7-3.11v8.8z" />
                  </svg>
                </div>
                <div>
                  <h2 class="font-semibold text-lg text-base-content">
                    {gettext("Privacy Preferences")}
                  </h2>
                  <p class="text-xs text-base-content/70">
                    {gettext("Manage your cookie settings")}
                  </p>
                </div>
              </div>
              <button
                type="button"
                data-pkl-consent="closePreferences"
                class="btn btn-ghost btn-sm btn-circle"
                aria-label={gettext("Close")}
              >
                <svg
                  class="w-5 h-5"
                  fill="none"
                  viewBox="0 0 24 24"
                  stroke="currentColor"
                  stroke-width="2"
                >
                  <path stroke-linecap="round" stroke-linejoin="round" d="M6 18L18 6M6 6l12 12" />
                </svg>
              </button>
            </div>

            <p
              id="pk-consent-gpc-modal"
              class="px-6 pt-4 text-xs text-base-content/80 leading-relaxed"
              hidden
            >
              {gpc_notice()}
            </p>

            <%!-- Categories --%>
            <div class="px-6 py-4 overflow-y-auto max-h-[50vh] space-y-3">
              <%= for category <- @categories do %>
                <div class={[
                  "pk-category-card rounded-xl p-4",
                  "bg-base-200/80 border border-base-300/30"
                ]}>
                  <div class="flex items-start justify-between gap-3">
                    <div class="flex items-start gap-3 flex-1 min-w-0">
                      <span class="text-xl flex-shrink-0" role="img" aria-hidden="true">
                        {category.icon}
                      </span>
                      <div class="min-w-0">
                        <div class="flex items-center gap-2">
                          <span class="font-medium text-base-content text-sm">
                            {category.name}
                          </span>
                          <%= if Map.get(category, :always_enabled) do %>
                            <span class="badge badge-xs badge-ghost text-[10px]">
                              {gettext("Required")}
                            </span>
                          <% end %>
                        </div>
                        <p class="text-xs text-base-content/70 mt-1 leading-relaxed">
                          {category.description}
                        </p>
                        <p
                          :if={Map.get(@purposes, category.id, []) != []}
                          class="text-xs text-base-content/70 mt-1 leading-relaxed"
                          data-covers={category.id}
                        >
                          <span class="font-medium">{gettext("Covers:")}</span>
                          {Enum.join(@purposes[category.id], ", ")}
                        </p>
                      </div>
                    </div>

                    <%!-- Toggle --%>
                    <input
                      type="checkbox"
                      id={"pk-consent-#{category.id}"}
                      class="toggle toggle-primary"
                      checked={Map.get(category, :always_enabled, false)}
                      disabled={Map.get(category, :always_enabled, false)}
                      data-category={category.id}
                    />
                  </div>
                </div>
              <% end %>
            </div>

            <%!-- Footer --%>
            <div class="px-6 py-4 border-t border-base-300/50 bg-base-200/30">
              <div class="flex flex-col sm:flex-row items-stretch sm:items-center gap-3">
                <%!-- Policy Links --%>
                <div class="flex items-center gap-3 text-xs text-base-content/70">
                  <a
                    href={@legal_index_url}
                    class="link hover:text-primary transition-colors"
                  >
                    {gettext("Legal")}
                  </a>
                </div>

                <%!-- Action Buttons --%>
                <div class="flex items-center gap-2 sm:ml-auto">
                  <button
                    type="button"
                    data-pkl-consent="rejectAll"
                    class="btn btn-ghost btn-sm flex-1 sm:flex-none text-xs"
                  >
                    {gettext("Reject All")}
                  </button>
                  <button
                    type="button"
                    data-pkl-consent="savePreferences"
                    class="btn btn-primary btn-sm flex-1 sm:flex-none text-xs"
                  >
                    {gettext("Save Preferences")}
                  </button>
                </div>
              </div>
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # Position classes for floating icon
  defp icon_position_class("bottom-left"), do: "bottom-4 left-4"
  defp icon_position_class("bottom-right"), do: "bottom-4 right-4"
  defp icon_position_class("top-left"), do: "top-4 left-4"
  defp icon_position_class("top-right"), do: "top-4 right-4"
  defp icon_position_class(_), do: "bottom-4 right-4"
end
