# frozen_string_literal: true

require "json"

# Loadable on its own (`require "jxc_rails/deploy_env"`): standard library only, no Rails, no other gem code.
module JxcRails
  class Error < StandardError; end
  class ConfigurationError < Error; end

  # Which of production, staging or preview this process is, a /version page, and a start-up guard that keeps a test
  # environment off production data (and production off test settings). Opt-in: nothing calls these for you.
  module DeployEnv
    ENVIRONMENTS = %w[production staging preview].freeze
    TEST_ENVIRONMENTS = %w[staging preview].freeze

    # Rack app for GET/HEAD /version: {"sha":"<GIT_SHA>","env":"<DEPLOY_ENV>"}. Never raises.
    class VersionApp
      SHA = /\A[0-9a-f]{40}\z/

      def self.call(rack_env) = new.call(rack_env)

      def initialize(env = ENV)
        @env = env
      end

      def call(rack_env)
        method = rack_env["REQUEST_METHOD"]
        return [405, { "allow" => "GET, HEAD", "content-type" => "text/plain" }, []] unless %w[GET HEAD].include?(method)

        body = JSON.generate(sha: sha, env: environment)
        [200, { "content-type" => "application/json", "cache-control" => "no-store" }, method == "HEAD" ? [] : [body]]
      end

      private

      def sha = SHA.match?(@env["GIT_SHA"].to_s) ? @env["GIT_SHA"] : "unknown"

      def environment
        DeployEnv.current(@env)
      rescue ConfigurationError
        "invalid"
      end
    end

    class << self
      def current(env = ENV)
        value = env["DEPLOY_ENV"].to_s
        return "production" if value.empty?
        return value if ENVIRONMENTS.include?(value)

        raise ConfigurationError, "[jxc_rails] DEPLOY_ENV is #{value.inspect}; allowed: #{ENVIRONMENTS.join(", ")}"
      end

      # Raises ConfigurationError listing every broken rule; returns the environment when none is broken.
      # Only database names, the host and the test_only descriptions are ever printed.
      def guard!(databases:, host:, test_only: {}, env: ENV)
        deploy_env = current(env)
        problems = deploy_env == "production" ? production_problems(databases, host, test_only) : test_problems(deploy_env, databases, host)
        return deploy_env if problems.empty?

        raise ConfigurationError, "[jxc_rails] DeployEnv guard failed in #{deploy_env}:\n#{problems.map { |p| "- #{p}" }.join("\n")}"
      end

      # Database names for every configuration of the current Rails environment (replicas included).
      # Reads the configuration only; opens no connection.
      def rails_databases
        ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, include_hidden: true).map(&:database)
      end

      private

      def test_problems(deploy_env, databases, host)
        problems = []
        problems << "no database names given" if databases.empty?
        databases.each do |name|
          problems << "database #{name.to_s.inspect} does not carry #{deploy_env}" unless carried(name).include?(deploy_env)
        end
        problems << "host #{host.to_s.inspect} first label must be #{deploy_env}" unless first_label(host) == deploy_env
        problems
      end

      def production_problems(databases, host, test_only)
        problems = databases.select { |name| carried(name).any? }.map do |name|
          "database #{name.to_s.inspect} carries #{carried(name).join(" and ")}"
        end
        problems << "host #{host.to_s.inspect} starts with a test environment name" if TEST_ENVIRONMENTS.include?(first_label(host))
        test_only.each { |description, value| problems << "#{description} must be false in production" unless value == false }
        problems
      end

      # Test environments a database name carries: its parts, split on underscores and hyphens.
      def carried(name) = name.to_s.downcase.split(/[_-]/) & TEST_ENVIRONMENTS

      def first_label(host) = host.to_s.downcase.split(".").first.to_s
    end
  end
end
