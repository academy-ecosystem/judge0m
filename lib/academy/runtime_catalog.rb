# frozen_string_literal: true

require "json"

module Academy
  module RuntimeCatalog
    module_function

    PATH = File.expand_path("../../config/academy/runtime_profiles.json", __dir__)
    PROFILE_IDS = (1300..1999).freeze

    def load_profiles(path: PATH)
      document = JSON.parse(File.read(path))
      raise ArgumentError, "unsupported runtime catalog schema" unless document.fetch("schema_version") == 1
      profiles = document.fetch("profiles")
      raise ArgumentError, "runtime catalog must be a nonempty array" unless profiles.is_a?(Array) && !profiles.empty?
      ids = profiles.map { |profile| profile.fetch("id") }
      raise ArgumentError, "invalid or duplicate runtime IDs" unless ids.all? { |id| id.is_a?(Integer) && PROFILE_IDS.cover?(id) } && ids.uniq == ids
      profiles.each do |profile|
        version = profile.fetch("version")
        raise ArgumentError, "invalid Python version" unless profile.fetch("family") == "python" && version.match?(/\A3\.(13|14)\.\d+\z/)
        minor = version.split(".").first(2).join(".")
        expected = "/usr/local/judge0m/python/#{version}/bin/python#{minor} -E -s -B -u script.py"
        unless profile.fetch("source_file") == "script.py" && profile.fetch("compile_cmd").nil? && profile.fetch("run_cmd") == expected && profile.fetch("source_sha256").match?(/\A[0-9a-f]{64}\z/)
          raise ArgumentError, "invalid Python runtime profile #{profile.fetch('id')}"
        end
      end
      profiles
    end

    def enabled_ids(profiles, mode:, selection:)
      return [] if mode == "legacy" && selection.to_s.empty?
      raise ArgumentError, "unsupported runtime catalog mode" unless mode == "academy"
      values = selection.to_s.split(",", -1)
      raise ArgumentError, "explicit runtime IDs required" if values.empty? || values.any? { |value| !value.match?(/\A[1-9][0-9]*\z/) }
      ids = values.map(&:to_i)
      known = profiles.map { |profile| profile.fetch("id") }
      raise ArgumentError, "unknown or duplicate runtime IDs" unless ids.uniq == ids && (ids - known).empty?
      ids
    end

    def seed_rows(profiles, enabled)
      profiles.map do |profile|
        profile.slice("id", "name", "source_file", "compile_cmd", "run_cmd").transform_keys(&:to_sym).merge(is_archived: !enabled.include?(profile.fetch("id")))
      end
    end
  end
end
