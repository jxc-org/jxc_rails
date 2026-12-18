# frozen_string_literal: true

require "spec_helper"
require "jxc_rails/posthog/config"

RSpec.describe JxcRails::Posthog::Config do
  describe ".build_client" do
    it "returns nil when api_key is blank" do
      expect(described_class.build_client(api_key: nil)).to be_nil
      expect(described_class.build_client(api_key: "")).to be_nil
    end

    it "constructs a PostHog::Client with the proxy host by default" do
      stub_const("PostHog", Module.new)
      client_class = Class.new do
        attr_reader :options

        def initialize(**options) = @options = options
      end
      stub_const("PostHog::Client", client_class)

      client = described_class.build_client(api_key: "phc_test")

      expect(client).to be_a(client_class)
      expect(client.options[:api_key]).to eq("phc_test")
      expect(client.options[:host]).to eq("https://abc.ideamaxing.com")
      expect(client.options[:feature_flags_polling_interval]).to eq(600)
      expect(client.options[:on_error]).to be_a(Proc)
    end

    it "honors POSTHOG_API_HOST env override" do
      stub_const("PostHog", Module.new)
      client_class = Class.new do
        attr_reader :options

        def initialize(**options) = @options = options
      end
      stub_const("PostHog::Client", client_class)

      original = ENV.fetch("POSTHOG_API_HOST", nil)
      begin
        ENV["POSTHOG_API_HOST"] = "https://other.example.com"
        client = described_class.build_client(api_key: "phc_test")
        expect(client.options[:host]).to eq("https://other.example.com")
      ensure
        ENV["POSTHOG_API_HOST"] = original
      end
    end

    it "passes through caller-supplied host" do
      stub_const("PostHog", Module.new)
      client_class = Class.new do
        attr_reader :options

        def initialize(**options) = @options = options
      end
      stub_const("PostHog::Client", client_class)

      client = described_class.build_client(api_key: "phc_test", host: "https://custom.example.com")
      expect(client.options[:host]).to eq("https://custom.example.com")
    end

    describe "before_send" do
      let(:client_class) do
        Class.new do
          attr_reader :options

          def initialize(**options) = @options = options
        end
      end

      before do
        stub_const("PostHog", Module.new)
        stub_const("PostHog::Client", client_class)
      end

      def hook(**opts) = described_class.build_client(api_key: "phc_test", **opts).options[:before_send]

      it "stamps $geoip_disable on properties by default and keeps existing ones" do
        event = { event: "x", properties: { "a" => 1 } }

        expect(hook).to respond_to(:call)
        expect(hook.call(event)[:properties]).to eq("a" => 1, "$geoip_disable" => true)
        expect(event[:properties]).to eq("a" => 1)
      end

      it "never writes the flag into $set or $set_once" do
        event = { event: "$identify", properties: { "$set" => { "name" => "Taylor" }, "$set_once" => { "a" => 1 } } }

        result = hook.call(event)

        expect(result[:properties]["$set"]).to eq("name" => "Taylor")
        expect(result[:properties]["$set_once"]).to eq("a" => 1)
        expect(result[:properties]["$geoip_disable"]).to be(true)
      end

      it "creates properties when nil" do
        expect(hook.call({ event: "x", properties: nil })[:properties]).to eq("$geoip_disable" => true)
      end

      it "overrides a caller-set value, without a duplicate symbol key" do
        result = hook.call({ event: "x", properties: { "$geoip_disable": false } })

        expect(result[:properties]).to eq("$geoip_disable" => true)
      end

      it "leaves the event unchanged with geoip_disable: false and no caller hook" do
        event = { event: "x", properties: nil }

        expect(hook(geoip_disable: false).call(event)).to eq(event)
      end

      it "runs the caller's hook, keeps its changes and still stamps" do
        caller_hook = ->(e) { e.merge(properties: (e[:properties] || {}).merge("b" => 2)) }

        result = hook(before_send: caller_hook).call({ event: "x", properties: { "a" => 1 } })

        expect(result[:properties]).to eq("a" => 1, "b" => 2, "$geoip_disable" => true)
      end

      it "drops the event when the caller's hook returns nil" do
        expect(hook(before_send: ->(_e) {}).call({ event: "x", properties: {} })).to be_nil
        expect(hook(before_send: ->(_e) {}, geoip_disable: false).call({ event: "x" })).to be_nil
      end

      it "runs the caller's hook even with geoip_disable: false" do
        caller_hook = ->(e) { e.merge(event: "renamed") }

        expect(hook(before_send: caller_hook, geoip_disable: false).call({ event: "x" })).to eq(event: "renamed")
      end
    end
  end
end
