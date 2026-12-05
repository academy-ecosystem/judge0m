# frozen_string_literal: true

require_relative "grid_fixed_admission"

module Academy
  # The stable service protocol is a separate operational contract.
  # Environment checks express operator intent, never certify isolation.
  # The shared host remains closed until target-specific review is complete.
  module ExecutionAdmission
    REVIEW_PATH = "/etc/rinzler-acceptance/execution-review.json"
    module_function

    # Grid 1.0 installation mode. This is explicit service configuration,
    # not an assertion that target-host acceptance or an isolation audit passed.
    # Keep the legacy submission API closed; only the bounded v1 payload runs.
    def installed_service_config?(env = ENV)
      required = {
        "RINZLER_DEPLOYMENT" => "grid-1.0",
        "RINZLER_EXECUTION_API" => "grid-v1",
        "RINZLER_USER_CODE_ENABLED" => "0",
        "JUDGE0_RUNTIME_CATALOG" => "academy",
        "JUDGE0_ENABLED_LANGUAGE_IDS" => "1401,1501,1502,1601,1602,1603,1701,1702,1703",
        "RINZLER_TOOLCHAIN_LAYOUT" => "vps-ubuntu24",
        "JUDGE0_BOX_COUNT" => "1",
        "MAX_QUEUE_SIZE" => "16",
        "POSTGRES_HOST" => "127.0.0.1",
        "POSTGRES_DB" => "rinzler_acceptance",
        "POSTGRES_USER" => "rinzler_acceptance",
        "PORT" => "2359",
        "AUTHN_HEADER" => "X-Auth-Token"
      }
      required.all? { |key, value| env[key] == value } &&
        env["AUTHN_TOKEN"].to_s.match?(/\A[0-9a-f]{64}\z/) &&
        %w[RINZLER_API_ONLY RINZLER_HOST_QA RINZLER_HOST_QA_GROUPS RINZLER_GRID_FIXED].all? { |key| env.fetch(key, "0") == "0" }
    end

    def service_config?(env = ENV)
      env["RINZLER_EXECUTION_API"] == "service-v1" &&
        GridFixedAdmission.enabled?(env) &&
        GridFixedAdmission.ids(env).length == 9 &&
        env["RUNNER_ENVIRONMENT"].to_s.empty? &&
        env["GITHUB_ACTIONS"].to_s.empty? &&
        env["AUTHN_HEADER"] == "X-Auth-Token" &&
        env["AUTHN_TOKEN"].to_s.split.length == 1 &&
        env["AUTHN_TOKEN"].to_s.bytesize >= 32
    end

    # A reviewed deployment has to bind its approval to the actual installed
    # source revision and host identity. Approval is an operator checkpoint;
    # neither its presence nor this check proves the sandbox secure.
    def reviewed_target?
      require "json"
      path = REVIEW_PATH
      stat = File.lstat(path)
      parent = File.stat(File.dirname(path))
      return false unless stat.file? && stat.uid.zero? && (stat.mode & 0o022).zero? &&
        stat.size.between?(1, 4096) && parent.uid.zero? && (parent.mode & 0o022).zero? &&
        File.realpath(path) == path
      review = JSON.parse(File.read(path, 4096))
      revision = ENV["RINZLER_EXECUTION_SOURCE_REVISION"].to_s
      return false unless revision.match?(/\A[0-9a-f]{40}\z/)
      review.is_a?(Hash) && review["protocol"] == "execution-v1" &&
        review["source_revision"] == revision &&
        review["machine_id"] == File.read("/etc/machine-id").strip &&
        review["isolation_review"] == "accepted" &&
        review["service_authorization_review"] == "accepted"
    rescue SystemCallError, ArgumentError, JSON::ParserError
      false
    end
  end
end
