# frozen_string_literal: true

require "active_support"
require "active_support/core_ext/integer/time"
require "active_support/core_ext/numeric/time"
require "active_support/core_ext/object/blank"

require_relative "jxc_rails/version"
require_relative "jxc_rails/configuration"

module JxcRails
  class Error < StandardError; end
  class ConfigurationError < Error; end

  class << self
    def configuration
      @configuration ||= Configuration.new
    end

    alias config configuration

    def configure
      yield configuration
    end

    def reset_configuration!
      @configuration = Configuration.new
    end
  end

  autoload :DeviseThrottle,  "jxc_rails/devise_throttle"
  autoload :FeatureFlags,    "jxc_rails/feature_flags"
  autoload :HotwireNative,   "jxc_rails/hotwire_native"
  autoload :PersistentLogin,       "jxc_rails/persistent_login"
  autoload :Posthog,               "jxc_rails/posthog"
  autoload :Push,                  "jxc_rails/push"
  autoload :R2Storage,             "jxc_rails/r2_storage"
  autoload :ShortCode,             "jxc_rails/short_code"
  autoload :SystemSpecs,           "jxc_rails/system_specs"
  autoload :TimeZone,              "jxc_rails/time_zone"
  autoload :VariantProcessorCheck, "jxc_rails/variant_processor_check"
end

require_relative "jxc_rails/railtie" if defined?(Rails::Railtie)
