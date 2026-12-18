# frozen_string_literal: true

module JxcRails
  module Posthog
    module Config
      def self.build_client(api_key: ENV.fetch("POSTHOG_API_KEY", nil), # rubocop:disable Metrics/ParameterLists
                            host: JxcRails::Posthog.api_host,
                            personal_api_key: ENV.fetch("POSTHOG_FEATURE_FLAGS_KEY", nil),
                            feature_flags_polling_interval: 600,
                            on_error: nil,
                            geoip_disable: true,
                            before_send: nil)
        return nil if api_key.nil? || api_key.empty?

        require "posthog" unless defined?(::PostHog::Client)
        ::PostHog::Client.new(
          api_key: api_key,
          host: host,
          personal_api_key: personal_api_key,
          feature_flags_polling_interval: feature_flags_polling_interval,
          on_error: on_error || default_on_error,
          before_send: before_send_hook(geoip_disable, before_send)
        )
      end

      # Runs the caller's hook(s) first (nil from one drops the event, per posthog-ruby), then stamps
      # $geoip_disable on event[:properties] only (never $set / $set_once) so a caller can't undo it.
      def self.before_send_hook(geoip_disable, caller_hook)
        lambda do |event|
          Array(caller_hook).each do |hook|
            event = hook.call(event)
            return nil if event.nil?
          end
          return event unless geoip_disable

          props = (event[:properties] || {}).reject { |k, _| k.to_s == "$geoip_disable" }
          event.merge(properties: props.merge("$geoip_disable" => true))
        end
      end

      def self.default_on_error
        lambda do |status, msg|
          if defined?(::Rails) && ::Rails.respond_to?(:logger) && ::Rails.logger
            ::Rails.logger.warn("[posthog] #{status}: #{msg}")
          else
            warn("[posthog] #{status}: #{msg}")
          end
        end
      end
    end
  end
end
