# frozen_string_literal: true

require "base64"
require "json"

module Academy
  # Versioned payload contract for a future student-code adapter. Pure parser:
  # no admission flag, database access or execution side effects.
  module StudentSubmission
    SOURCE_LIMIT = 100_000
    STDIN_LIMIT = 100_000
    PROFILES = [1401, 1501, 1502, 1601, 1602, 1603, 1701, 1702, 1703].freeze
    KEYS = %w[language_id source_code stdin].freeze
    class Invalid < ArgumentError; end

    # Reject duplicate keys before interpretation of the execution payload.
    class UniqueObject < Hash
      def []=(key, value)
        raise Invalid, "duplicate JSON key" if key?(key)
        super
      end
    end

    module_function

    def parse_json(raw, active_ids:)
      parse(JSON.parse(raw, object_class: UniqueObject), active_ids: active_ids)
    rescue JSON::ParserError
      raise Invalid, "invalid JSON"
    end

    def parse(body, active_ids:)
      raise Invalid, "invalid submission object" unless body.is_a?(Hash) && (body.keys - KEYS).empty?
      id = body["language_id"]
      unless id.is_a?(Integer) && PROFILES.include?(id) && active_ids.include?(id)
        raise Invalid, "inactive or unknown language"
      end
      source = decode(body["source_code"], SOURCE_LIMIT)
      input = decode(body.fetch("stdin", ""), STDIN_LIMIT)
      raise Invalid, "empty source" if source.strip.empty?
      {
        language_id: id, source_code: source, stdin: input,
        cpu_time_limit: 3, wall_time_limit: 8, memory_limit: 393216,
        max_processes_and_or_threads: 48, max_file_size: 2048,
        number_of_runs: 1, enable_network: false,
        enable_per_process_and_thread_time_limit: false,
        enable_per_process_and_thread_memory_limit: false
      }
    end

    def decode(value, limit)
      unless value.is_a?(String) && value.bytesize <= 4 * ((limit + 2) / 3)
        raise Invalid, "invalid or oversized encoded field"
      end
      bytes = Base64.strict_decode64(value)
      raise Invalid, "oversized decoded field" if bytes.bytesize > limit
      text = bytes.force_encoding(Encoding::UTF_8)
      raise Invalid, "invalid UTF-8 or NUL" unless text.valid_encoding? && !text.include?("\0")
      text
    rescue ArgumentError
      raise Invalid, "invalid encoded text"
    end
  end
end
