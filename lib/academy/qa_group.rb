# frozen_string_literal: true

module Academy
  module QaGroup
    MARKER = 'rinzler-fixed-pair-v1'.freeze
    COMPILED_IDS = [1501, 1502, 1601, 1602, 1603, 1701, 1702, 1703].freeze
    module_function

    def enabled?
      ENV['RINZLER_API_ONLY'] == '1' && ENV['RINZLER_HOST_QA'] == '1' &&
        ENV['RINZLER_HOST_QA_JAVA'] == '1' && ENV['RINZLER_HOST_QA_CPP'] == '1' &&
        ENV['RINZLER_HOST_QA_GROUPS'] == '1' && ENV['POSTGRES_DB'] == 'rinzler_qa' &&
        ENV['JUDGE0_RUNTIME_CATALOG'] == 'academy'
    end

    def group?(row)
      COMPILED_IDS.include?(row.language_id) && row.stdin == MARKER && row.expected_output == MARKER
    end
  end
end
