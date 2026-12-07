# frozen_string_literal: true

module JxcRails
  class Configuration
    attr_reader :devise_throttle, :hotwire_native, :persistent_login, :short_code, :system_specs, :time_zone, :variant_processor_check

    def initialize
      @devise_throttle         = DeviseThrottleConfig.new
      @hotwire_native          = HotwireNativeConfig.new
      @persistent_login        = PersistentLoginConfig.new
      @short_code              = ShortCodeConfig.new
      @system_specs            = SystemSpecsConfig.new
      @time_zone               = TimeZoneConfig.new
      @variant_processor_check = VariantProcessorCheckConfig.new
    end

    # Limits for JxcRails::DeviseThrottle. Read when a controller includes the concern, so set them in an
    # initializer.
    class DeviseThrottleConfig
      attr_accessor :limit, :period
      # Cache store for the counts; nil uses the controller's cache_store (Rails.cache). Looked up per
      # request, so a spec can set a MemoryStore here while the app's test cache stays :null_store.
      attr_accessor :store

      def initialize
        @limit  = 10
        @period = 3.minutes
        @store  = nil
      end
    end

    class HotwireNativeConfig
      attr_accessor :app_name, :min_app_version, :force_upgrade_path, :header_prefix
      attr_reader :theme

      def initialize
        @theme              = ThemeConfig.new
        @app_name           = nil
        @min_app_version    = nil
        @force_upgrade_path = "/app/must-upgrade"
        @header_prefix      = "X-App"
      end
    end

    # Native colors for the path configuration; see JxcRails::HotwireNative::Theme.
    class ThemeConfig
      # light is required (to enable the theme), dark optional: maps of
      # background/surface/border/text/accent to a CSS custom property name
      # ("--coral-strong") or a literal "#RRGGBB".
      attr_accessor :light, :dark
      # Stylesheet whose :root block defines the custom properties (relative to Rails.root).
      attr_accessor :css_path

      def initialize
        @light    = nil
        @dark     = nil
        @css_path = "app/assets/stylesheets/application.css"
      end
    end

    class PersistentLoginConfig
      attr_accessor :remember_for, :extend_remember_period

      def initialize
        @remember_for           = 1.year
        @extend_remember_period = true
      end
    end

    class ShortCodeConfig
      attr_accessor :default_alphabet, :default_length

      def initialize
        @default_alphabet = :crockford
        @default_length   = 8
      end
    end

    class SystemSpecsConfig
      # Named viewport every browser spec starts at unless it declares another.
      # Deliberately NOT "whatever the driver defaults to" — that default was
      # ~1257px, a width nothing in the fleet actually ships at.
      attr_accessor :default_viewport
      # Chrome args for drive_headless_chrome!. Note --window-size is absent on
      # purpose: it does not survive Capybara's driver setup. Viewports are set
      # with resize_to instead.
      attr_accessor :browser_args

      def initialize
        @default_viewport = :desktop
        @browser_args     = %w[--no-sandbox --disable-dev-shm-usage]
      end
    end

    class TimeZoneConfig
      # IANA id used when a user has no stored zone.
      attr_accessor :default

      def initialize
        @default = "America/New_York"
      end
    end

    class VariantProcessorCheckConfig
      # Whether the boot-time variant-processor assertion runs at all.
      attr_accessor :enabled
      # Rails environments in which a missing backing gem raises (and so fails
      # boot / assets:precompile / the deploy). Other environments warn only.
      attr_accessor :raise_environments

      def initialize
        @enabled            = true
        @raise_environments = %w[production]
      end
    end
  end
end
