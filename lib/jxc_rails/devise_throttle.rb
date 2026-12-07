# frozen_string_literal: true

require "active_support/concern"
require "digest"

module JxcRails
  # Throttles Devise's create actions (sign-in, password-reset request, sign-up) with Rails 8 `rate_limit`.
  # Include it in each Devise controller the app has:
  #
  #   class Users::SessionsController < Devise::SessionsController
  #     include JxcRails::DeviseThrottle
  #   end
  #
  # Two limits apply to every POST to `create`, each `c.devise_throttle.limit` requests per
  # `c.devise_throttle.period` (default 10 per 3 minutes):
  #
  # - per client IP (`request.remote_ip`), so one address cannot guess at many accounts;
  # - per submitted email (`params[<scope>][:email]`, stripped and downcased), so many addresses cannot
  #   guess at one account. The email is stored in the cache key only as a SHA-256 digest. A blank email
  #   is not counted against any email.
  #
  # Past a limit, an HTML request is redirected back (or to the controller's `new` page) with a flash
  # alert, and a JSON request gets a 429 with `{"error": "..."}`. The message is the
  # `jxc_rails.devise_throttle.too_many_attempts` translation.
  #
  # The counts live in `c.devise_throttle.store` when set, else the controller's `cache_store`
  # (Rails.cache), looked up on each request. A `:null_store` never counts, so specs that exercise the
  # limit set a memory store for their duration; in production the store must be shared by every process
  # (Solid Cache, Redis), or each process counts on its own.
  module DeviseThrottle
    extend ActiveSupport::Concern

    DEFAULT_MESSAGE = "Too many attempts. Wait a few minutes and try again."

    # rate_limit captures its store when the controller class loads. This stands in for it and picks the
    # real store on each request, so a spec can set one after the app has booted.
    class Store
      def initialize(controller_class)
        @controller_class = controller_class
      end

      def increment(...)
        (JxcRails.config.devise_throttle.store || @controller_class.cache_store).increment(...)
      end
    end

    # `by:` and `with:` are lambdas, not Symbols: Rails 8.0 runs them with `instance_exec(&by)`, which
    # raises "no receiver given" for a Symbol (Symbols work only from 8.1), and the gem supports 8.0.
    included do
      settings = JxcRails.config.devise_throttle
      store = Store.new(self)

      rate_limit to: settings.limit, within: settings.period, only: :create, name: "jxc-ip",
                 store: store, with: -> { devise_throttled }
      rate_limit to: settings.limit, within: settings.period, only: :create, name: "jxc-email",
                 store: store, by: -> { devise_throttle_email_key }, with: -> { devise_throttled },
                 if: -> { devise_throttle_email.present? }
    end

    private

    def devise_throttle_email
      scope = respond_to?(:resource_name, true) ? resource_name : :user
      value = params[scope]
      value = value[:email] if value.respond_to?(:key?)
      value.is_a?(String) ? value.strip.downcase.presence : nil
    end

    def devise_throttle_email_key
      Digest::SHA256.hexdigest(devise_throttle_email)
    end

    def devise_throttled
      message = I18n.t("jxc_rails.devise_throttle.too_many_attempts", default: DEFAULT_MESSAGE)

      if request.format.json?
        render json: { error: message }, status: :too_many_requests
      else
        flash[:alert] = message
        redirect_back_or_to({ action: :new }, status: :see_other)
      end
    end
  end
end
