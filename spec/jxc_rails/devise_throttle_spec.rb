# frozen_string_literal: true

ENV["RAILS_ENV"] ||= "test"

require "spec_helper"
require "support/sqlite_memory"
require "rails"
require "action_controller/railtie"
require "action_view/railtie"
require "action_mailer/railtie"
require "devise"
require "devise/orm/active_record"
require "rack/test"

Devise.setup do |c|
  c.mailer_sender = "app@example.com"
  c.stretches = 1
  c.navigational_formats = ["*/*", :html, :turbo_stream]
end

ActiveRecord::Schema.define do
  create_table(:throttle_users) do |t|
    t.string :email, null: false, default: ""
    t.string :encrypted_password, null: false, default: ""
    t.string :reset_password_token
    t.datetime :reset_password_sent_at
    t.timestamps
  end
end

class ThrottleUser < ActiveRecord::Base
  devise :database_authenticatable, :recoverable, :registerable, :validatable
end

# A dummy app with Devise sign-in, password reset and sign-up, each controller including the concern.
class ThrottleDummyApp < Rails::Application
  config.root = File.expand_path("../..", __dir__)
  config.eager_load = false
  config.secret_key_base = "0" * 64
  config.logger = Logger.new(nil)
  config.cache_store = :null_store # as in the apps' test env: never counts, so specs set a store
  config.action_controller.allow_forgery_protection = false
  config.action_dispatch.show_exceptions = :none
  config.action_mailer.delivery_method = :test
  config.action_mailer.default_url_options = { host: "example.org" }

  # Prepended routes survive the reload inside initialize!, so Devise sees its mapping when it sets up
  # Warden and its URL helpers on the first finalize.
  routes.prepend do
    devise_for :users, class_name: "ThrottleUser",
                       controllers: { sessions: "users/sessions", passwords: "users/passwords",
                                      registrations: "users/registrations" }
  end
end

ThrottleDummyApp.initialize! unless ThrottleDummyApp.initialized?

class ApplicationController < ActionController::Base; end

module Users
  class SessionsController < Devise::SessionsController
    include JxcRails::DeviseThrottle
  end

  class PasswordsController < Devise::PasswordsController
    include JxcRails::DeviseThrottle
  end

  class RegistrationsController < Devise::RegistrationsController
    include JxcRails::DeviseThrottle
  end
end

# Records every key rate_limit counts, so a spec can tell which limit tripped and what the key holds
# on any Rails version (8.0's rate_limit notification carries neither the name nor the key).
class RecordingStore
  attr_reader :keys

  def initialize
    @store = ActiveSupport::Cache::MemoryStore.new
    @keys = []
  end

  def increment(key, amount, **)
    @keys << key
    @store.increment(key, amount, **)
  end

  # Names of the limits whose count went past the configured limit ("jxc-ip", "jxc-email").
  def tripped
    limit = JxcRails.config.devise_throttle.limit
    @keys.tally.select { |_, n| n > limit }.keys.map { |key| key.split(":")[2] }
  end
end

RSpec.describe JxcRails::DeviseThrottle do
  include Rack::Test::Methods

  def app = ThrottleDummyApp

  let(:throttled) { [] }
  let(:subscriber) do
    ActiveSupport::Notifications.subscribe("rate_limit.action_controller") { |*, payload| throttled << payload }
  end

  let(:store) { RecordingStore.new }

  around do |example|
    JxcRails.config.devise_throttle.store = store
    subscriber
    example.run
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
    JxcRails.config.devise_throttle.store = nil
  end

  def sign_in_post(email:, ip:, format: nil)
    path = format == :json ? "/users/sign_in.json" : "/users/sign_in"
    post path, { user: { email: email, password: "wrong-password-123" } }, { "REMOTE_ADDR" => ip }
    last_response
  end

  def flash_alert = last_request.env["action_dispatch.request.flash_hash"]&.[](:alert)

  def throttle_message = JxcRails::DeviseThrottle::DEFAULT_MESSAGE

  describe "sign-in" do
    it "lets 10 POSTs from one IP through and throttles the 11th inside 3 minutes" do
      10.times { sign_in_post(email: "parent@example.com", ip: "203.0.113.5") }
      expect(throttled).to be_empty

      response = sign_in_post(email: "other@example.com", ip: "203.0.113.5")
      expect(throttled.size).to eq(1)
      expect(response.status).to eq(303)
      expect(response.location).to end_with("/users/sign_in")
      expect(flash_alert).to eq(throttle_message)
    end

    it "does not throttle a different IP" do
      11.times { sign_in_post(email: "parent@example.com", ip: "203.0.113.5") }
      throttled.clear

      sign_in_post(email: "someone@example.com", ip: "198.51.100.7")
      expect(throttled).to be_empty
    end

    it "holds a different email from the same IP to the IP limit" do
      10.times { |i| sign_in_post(email: "parent#{i}@example.com", ip: "203.0.113.5") }
      expect(throttled).to be_empty

      sign_in_post(email: "brand-new@example.com", ip: "203.0.113.5")
      expect(store.tripped).to eq(["jxc-ip"])
    end

    it "throttles one email guessed at from many IPs, ignoring case and spaces" do
      10.times { |i| sign_in_post(email: "Parent@Example.com ", ip: "203.0.113.#{i + 1}") }
      expect(throttled).to be_empty

      sign_in_post(email: "parent@example.com", ip: "198.51.100.7")
      expect(store.tripped).to eq(["jxc-email"])
    end

    it "keys the email limit on a digest, never the address itself" do
      11.times { |i| sign_in_post(email: "parent@example.com", ip: "203.0.113.#{i + 1}") }

      email_keys = store.keys.grep(/:jxc-email:/).uniq
      expect(email_keys).to eq(["rate-limit:users/sessions:jxc-email:#{Digest::SHA256.hexdigest("parent@example.com")}"])
      expect(store.keys.join).not_to include("parent@example.com")
    end

    it "does not count a blank email against any email" do
      10.times { |i| sign_in_post(email: "", ip: "203.0.113.#{i + 1}") }
      sign_in_post(email: " ", ip: "198.51.100.7")
      expect(throttled).to be_empty
    end

    it "answers JSON with a 429" do
      10.times { sign_in_post(email: "parent@example.com", ip: "203.0.113.5", format: :json) }
      response = sign_in_post(email: "parent@example.com", ip: "203.0.113.5", format: :json)

      expect(response.status).to eq(429)
      expect(JSON.parse(response.body)).to eq("error" => throttle_message)
    end

    it "redirects back to the referring page when there is one" do
      10.times { sign_in_post(email: "parent@example.com", ip: "203.0.113.5") }
      post "/users/sign_in", { user: { email: "parent@example.com", password: "x" } },
           { "REMOTE_ADDR" => "203.0.113.5", "HTTP_REFERER" => "http://example.org/users/sign_in?from=app" }

      expect(last_response.location).to eq("http://example.org/users/sign_in?from=app")
    end

    it "leaves the sign-in page itself unthrottled" do
      11.times { sign_in_post(email: "parent@example.com", ip: "203.0.113.5") }
      get "/users/sign_in", {}, { "REMOTE_ADDR" => "203.0.113.5" }

      expect(last_response.status).to eq(200)
    end
  end

  describe "password reset request" do
    def reset_post(ip:)
      post "/users/password", { user: { email: "parent@example.com" } }, { "REMOTE_ADDR" => ip }
      last_response
    end

    it "throttles the 11th POST from one IP and sends it back to the reset page" do
      10.times { reset_post(ip: "203.0.113.5") }
      expect(throttled).to be_empty

      response = reset_post(ip: "203.0.113.5")
      expect(throttled).not_to be_empty
      expect(response.location).to end_with("/users/password/new")
      expect(flash_alert).to eq(throttle_message)
    end
  end

  describe "sign-up" do
    it "throttles the 11th POST from one IP" do
      11.times do |i|
        clear_cookies # a sign-up signs in, and Devise turns a signed-in POST away before any limit
        post "/users", { user: { email: "new#{i}@example.com", password: "a-long-password-1",
                                 password_confirmation: "a-long-password-1" } },
             { "REMOTE_ADDR" => "203.0.113.5" }
      end

      expect(store.tripped).to eq(["jxc-ip"])
      expect(last_response.location).to end_with("/users/sign_up")
      expect(ThrottleUser.count).to eq(10)
    ensure
      ThrottleUser.delete_all
    end
  end

  describe "store" do
    it "falls back to the controller's cache_store, which never counts when it is a null store" do
      JxcRails.config.devise_throttle.store = nil
      11.times { sign_in_post(email: "parent@example.com", ip: "203.0.113.5") }

      expect(throttled).to be_empty
    end
  end

  # Rails 8.0 runs `by:` and `with:` as `instance_exec(&proc)`, where a Symbol raises "no receiver
  # given" (8.1 also accepts Symbols, so the dummy app above passes either way on 8.1). Capture what
  # the concern hands rate_limit and run it the 8.0 way.
  describe "rate_limit arguments under Rails 8.0's calling convention" do
    let(:captured) { [] }
    let(:controller_class) do
      calls = captured
      Class.new do
        define_singleton_method(:rate_limit) { |**kwargs| calls << kwargs }
        include JxcRails::DeviseThrottle

        def params = { user: { email: "Parent@Example.com" } }
        def flash = @flash ||= {}
        def request = Struct.new(:format).new(Struct.new(:json?).new(false))
        def redirect_back_or_to(*) = (@redirected = true)
        attr_reader :redirected
      end
    end

    it "passes callables that run with instance_exec and no receiver" do
      controller = controller_class.new
      captured.each do |kwargs|
        %i[by with].each do |key|
          next unless kwargs.key?(key)

          expect(kwargs[key]).to be_a(Proc), "#{kwargs[:name]} #{key}: is #{kwargs[key].inspect}"
          expect { controller.instance_exec(&kwargs[key]) }.not_to raise_error
        end
      end

      email = captured.find { |kwargs| kwargs[:name] == "jxc-email" }
      expect(controller.instance_exec(&email[:by])).to eq(Digest::SHA256.hexdigest("parent@example.com"))
      expect(controller.redirected).to be(true)
      expect(captured.map { |kwargs| kwargs[:name] }).to eq(%w[jxc-ip jxc-email])
    end
  end

  describe "configuration" do
    it "defaults to 10 per 3 minutes" do
      expect(JxcRails::Configuration.new.devise_throttle.limit).to eq(10)
      expect(JxcRails::Configuration.new.devise_throttle.period).to eq(3.minutes)
    end
  end
end
