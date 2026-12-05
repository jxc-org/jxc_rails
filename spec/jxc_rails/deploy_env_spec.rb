# frozen_string_literal: true

require "spec_helper"
require "support/sqlite_memory"
require "open3"
require "rbconfig"

RSpec.describe JxcRails::DeployEnv do
  let(:sha) { "a" * 40 }

  describe ".current" do
    it "maps DEPLOY_ENV, treating unset and empty as production" do
      expect(described_class.current({})).to eq("production")
      expect(described_class.current("DEPLOY_ENV" => "")).to eq("production")
      %w[production staging preview].each do |name|
        expect(described_class.current("DEPLOY_ENV" => name)).to eq(name)
      end
    end

    %w[Staging prod test].each do |value|
      it "raises for #{value.inspect}, naming it and the allowed values" do
        expect { described_class.current("DEPLOY_ENV" => value) }
          .to raise_error(JxcRails::ConfigurationError, /"#{value}".*production, staging, preview/)
      end
    end
  end

  describe JxcRails::DeployEnv::VersionApp do
    def request(method, env = {}) = described_class.new(env).call("REQUEST_METHOD" => method)

    it "answers GET with the sha and env as JSON, uncached" do
      status, headers, body = request("GET", "GIT_SHA" => sha, "DEPLOY_ENV" => "staging")

      expect(status).to eq(200)
      expect(headers).to include("content-type" => "application/json", "cache-control" => "no-store")
      expect(body.join).to eq(%({"sha":"#{sha}","env":"staging"}))
    end

    it "works as a class too, reading the process environment" do
      stub_const("ENV", { "GIT_SHA" => sha })
      expect(described_class.call("REQUEST_METHOD" => "GET")[2].join).to eq(%({"sha":"#{sha}","env":"production"}))
    end

    ["", "abc123", "A" * 40, "a" * 41, "#{"a" * 39}\n"].each do |bad|
      it "reports unknown for GIT_SHA #{bad.inspect}" do
        expect(JSON.parse(request("GET", "GIT_SHA" => bad)[2].join)["sha"]).to eq("unknown")
      end
    end

    it "reports unknown when GIT_SHA is missing" do
      expect(JSON.parse(request("GET")[2].join)["sha"]).to eq("unknown")
    end

    it "answers HEAD with 200 and no body" do
      status, headers, body = request("HEAD", "GIT_SHA" => sha)

      expect([status, body, headers["cache-control"]]).to eq([200, [], "no-store"])
    end

    it "answers other methods with 405" do
      expect(request("POST", "GIT_SHA" => sha)[0]).to eq(405)
    end

    it "reports env invalid, still 200, for a bad DEPLOY_ENV" do
      status, _, body = request("GET", "DEPLOY_ENV" => "test")

      expect(status).to eq(200)
      expect(JSON.parse(body.join)["env"]).to eq("invalid")
    end
  end

  describe ".guard!" do
    def guard(env, databases:, host:, **rest) = described_class.guard!(databases:, host:, env: { "DEPLOY_ENV" => env }, **rest)

    def failure(env, **args)
      guard(env, **args)
      nil
    rescue JxcRails::ConfigurationError => e
      e
    end

    it "passes staging, preview and production configurations, returning the environment" do
      expect(guard("staging", databases: %w[example_staging example_staging_queue], host: "staging.example.home")).to eq("staging")
      expect(guard("preview", databases: %w[example_preview], host: "preview.example.home")).to eq("preview")
      expect(guard("production", databases: %w[example], host: "example.com", test_only: { "fake payments" => false })).to eq("production")
      expect(guard("production", databases: %w[example], host: "ledger.home")).to eq("production")
    end

    [
      ["staging on a production database name", "staging", { databases: %w[example], host: "staging.example.home" },
       'database "example" does not carry staging'],
      ["staging with host example.com", "staging", { databases: %w[example_staging], host: "example.com" },
       'host "example.com" first label must be staging'],
      ["staging with a preview host", "staging", { databases: %w[example_staging], host: "preview.example.home" },
       'host "preview.example.home" first label must be staging'],
      ["preview on a staging database", "preview", { databases: %w[example_staging], host: "preview.example.home" },
       'database "example_staging" does not carry preview'],
      ["production on a staging database", "production", { databases: %w[example_staging], host: "example.com" },
       'database "example_staging" carries staging'],
      ["production on a staging host", "production", { databases: %w[example], host: "staging.example.home" },
       'host "staging.example.home" starts with a test environment name'],
      ["production with a test-only setting on", "production",
       { databases: %w[example], host: "example.com", test_only: { "fake payments" => true } },
       "fake payments must be false in production"],
      ["staging with no databases", "staging", { databases: [], host: "staging.example.home" }, "no database names given"],
      ["staging with an empty host", "staging", { databases: %w[example_staging], host: "" }, 'host "" first label must be staging']
    ].each do |name, env, args, fragment|
      it "refuses #{name}" do
        error = failure(env, **args)

        expect(error).to be_a(JxcRails::ConfigurationError)
        expect(error.message).to include("failed in #{env}", fragment)
      end
    end

    it "lists one rule once and shows the bad name when one of two databases is wrong" do
      message = failure("staging", databases: %w[example_staging example], host: "staging.example.home").message

      expect(message.scan("does not carry").size).to eq(1)
      expect(message).to include('"example"').and(satisfy { |m| !m.include?('"example_staging" does not') })
    end

    it "lists all three broken rules in one message" do
      message = failure("production", databases: %w[example_staging], host: "preview.example.home",
                                      test_only: { "fake payments" => true }).message

      expect(message).to include("example_staging", "preview.example.home", "fake payments")
    end

    it "does not count near misses as carrying an environment" do
      %w[example_stagingx restaging examplepreview].each do |name|
        expect(guard("production", databases: [name], host: "example.com")).to eq("production")
      end
    end

    it "counts case and hyphens as carrying one" do
      %w[EXAMPLE_STAGING example-staging staging].each do |name|
        expect(failure("production", databases: [name], host: "example.com")).to be_a(JxcRails::ConfigurationError)
        expect(guard("staging", databases: [name], host: "staging.example.home")).to eq("staging")
      end
    end

    it "never prints other environment values" do
      env = { "DEPLOY_ENV" => "staging", "GIT_SHA" => "SECRET-MARKER-1", "DATABASE_PASSWORD" => "SECRET-MARKER-2" }
      error = begin
        described_class.guard!(databases: %w[example], host: "example.com", env:)
      rescue JxcRails::ConfigurationError => e
        e
      end

      expect(error.message).not_to include("SECRET-MARKER")
    end

    it "does not print the value of a bad DEPLOY_ENV beyond naming it" do
      expect { described_class.guard!(databases: [], host: "x", env: { "DEPLOY_ENV" => "nope" }) }
        .to raise_error(JxcRails::ConfigurationError, /"nope"/)
    end
  end

  describe ".rails_databases" do
    it "returns every database name for the current Rails environment without connecting" do
      configs = ActiveRecord::DatabaseConfigurations.new(
        "test" => { "primary" => { "adapter" => "sqlite3", "database" => "app_test" },
                    "queue" => { "adapter" => "sqlite3", "database" => "app_test_queue" } },
        "production" => { "adapter" => "sqlite3", "database" => "app" }
      )
      stub_const("Rails", Class.new { def self.env = "test" })
      allow(ActiveRecord::Base).to receive(:configurations).and_return(configs)
      expect(ActiveRecord::Base.connection_pool).not_to receive(:checkout)

      expect(described_class.rails_databases).to eq(%w[app_test app_test_queue])
    end
  end

  describe "loading" do
    def ruby(code)
      Open3.capture2e(RbConfig.ruby, "-I", File.expand_path("../../lib", __dir__), "-e", code)
    end

    it "loads alone, with nothing else from the gem or Rails" do
      output, status = ruby(<<~RUBY)
        require "jxc_rails/deploy_env"
        gone = !JxcRails.const_defined?(:Railtie) && !defined?(ActionPushNative) && !defined?(Rails)
        env = { "DEPLOY_ENV" => "staging", "GIT_SHA" => "a" * 40 }
        puts "alone=\#{gone}"
        puts "guard=\#{JxcRails::DeployEnv.guard!(databases: ["x_staging"], host: "staging.x.home", env: env)}"
        puts "page=\#{JxcRails::DeployEnv::VersionApp.new(env).call("REQUEST_METHOD" => "GET")[2].join}"
      RUBY

      expect(status).to be_success, output
      expect(output).to include("alone=true", "guard=staging", %(page={"sha":"#{sha}","env":"staging"}))
    end

    it "is not wired by the Railtie: loading the whole gem never calls the guard" do
      output, status = ruby(<<~RUBY)
        require "rails"
        require "jxc_rails/deploy_env"
        calls = []
        JxcRails::DeployEnv.singleton_class.prepend(Module.new { define_method(:guard!) { |**| calls << :guard! } })
        require "jxc_rails"
        puts "calls=\#{calls.inspect} railtie=\#{defined?(JxcRails::Railtie).inspect}"
      RUBY

      expect(status).to be_success, output
      expect(output).to include("calls=[]", "railtie=\"constant\"")
      expect(File.read(File.expand_path("../../lib/jxc_rails/railtie.rb", __dir__))).not_to include("DeployEnv")
    end
  end
end
