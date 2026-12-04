# frozen_string_literal: true

# Compatibility with the existing Grid fixed-fixture client. This mode never
# opens the general submission gate and never accepts request-supplied limits.
module Academy
  module GridFixedAdmission
    SELECTIONS = {
      "1401,1501,1701" => [1401, 1501, 1701].freeze,
      "1401,1501,1502,1701,1702,1703" => [1401, 1501, 1502, 1701, 1702, 1703].freeze,
      "1401,1501,1502,1601,1602,1603,1701,1702,1703" => [1401, 1501, 1502, 1601, 1602, 1603, 1701, 1702, 1703].freeze
    }.freeze
    REQUIRED = {
      "RINZLER_GRID_FIXED" => "1",
      "RINZLER_VM_TEST_ONLY" => "1",
      "RINZLER_USER_CODE_ENABLED" => "0",
      "JUDGE0_RUNTIME_CATALOG" => "academy",
      "POSTGRES_HOST" => "127.0.0.1",
      "POSTGRES_DB" => "rinzler_acceptance",
      "POSTGRES_USER" => "rinzler_acceptance",
      "PORT" => "2359",
      "MAX_QUEUE_SIZE" => "16",
      "JUDGE0_BOX_COUNT" => "1"
    }.freeze

    def self.ids(env = ENV)
      SELECTIONS.fetch(env["JUDGE0_ENABLED_LANGUAGE_IDS"], [])
    end

    def self.enabled?(env = ENV)
      selection = ids(env)
      layout = env.fetch("RINZLER_TOOLCHAIN_LAYOUT", "system")
      !selection.empty? && layout == (selection.length == 9 ? "vps-ubuntu24" : "system") &&
        REQUIRED.all? { |key, value| env[key] == value } &&
        %w[RINZLER_API_ONLY RINZLER_HOST_QA RINZLER_HOST_QA_GROUPS].all? { |key| env.fetch(key, "0") == "0" }
    end
  end
end
