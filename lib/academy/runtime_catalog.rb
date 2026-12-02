# frozen_string_literal: true

require "json"

module Academy
  module RuntimeCatalog
    module_function

    PATH = File.expand_path("../../config/academy/runtime_profiles.json", __dir__)
    PROFILE_IDS = (1300..1999).freeze

    # Layout is operator-selected and never comes from a submission. Each
    # choice resolves to fixed reviewed paths; arbitrary command overrides
    # are not permitted.
    def load_profiles(path: PATH, layout: ENV.fetch("RINZLER_TOOLCHAIN_LAYOUT", "system"))
      raise ArgumentError, "unsupported runtime toolchain layout" unless %w[system vps-ubuntu24].include?(layout)
      document = JSON.parse(File.read(path))
      raise ArgumentError, "unsupported runtime catalog schema" unless document.fetch("schema_version") == 1
      profiles = document.fetch("profiles")
      raise ArgumentError, "runtime catalog must be a nonempty array" unless profiles.is_a?(Array) && !profiles.empty?
      ids = profiles.map { |profile| profile.fetch("id") }
      raise ArgumentError, "invalid or duplicate runtime IDs" unless ids.all? { |id| id.is_a?(Integer) && PROFILE_IDS.cover?(id) } && ids.uniq == ids
      profiles.each do |profile|
        case profile.fetch("family")
        when "python" then validate_python!(profile)
        when "java" then validate_java!(profile)
        when "cpp" then validate_cpp!(profile)
        else raise ArgumentError, "unsupported runtime family"
        end
      end
      if layout == "vps-ubuntu24"
        profiles.each do |profile|
          next unless profile.fetch("family") == "cpp" && profile.fetch("version") == "15"
          standard = profile.fetch("standard")
          profile["compile_cmd"] = "/usr/local/judge0m/gcc/15.3.0/bin/g++ -B/usr/bin/ -std=#{standard} -O2 -Wall -Wextra -pedantic-errors -finput-charset=UTF-8 -fexec-charset=UTF-8 -static-libstdc++ -static-libgcc %s main.cpp -o main"
        end
      end
      profiles
    end

    def validate_python!(profile)
      version = profile.fetch("version")
      raise ArgumentError, "invalid Python version" unless version.match?(/\A3\.(13|14)\.\d+\z/)
      minor = version.split(".").first(2).join(".")
      expected = "/usr/local/judge0m/python/#{version}/bin/python#{minor} -E -s -B -u script.py"
      unless profile.fetch("source_file") == "script.py" && profile.fetch("compile_cmd").nil? && profile.fetch("run_cmd") == expected && profile.fetch("source_sha256").match?(/\A[0-9a-f]{64}\z/)
        raise ArgumentError, "invalid Python runtime profile #{profile.fetch('id')}"
      end
    end

    def validate_java!(profile)
      version = profile.fetch("version")
      ids = {"21" => 1501, "25" => 1502}
      raise ArgumentError, "invalid Java version or ID" unless ids[version] == profile.fetch("id")
      root = "/usr/lib/jvm/java-#{version}-openjdk-amd64/bin"
      compile = "#{root}/javac -J-Xmx128m -J-XX:+UseSerialGC -J-XX:ActiveProcessorCount=1 -encoding UTF-8 -proc:none --release #{version} %s Main.java"
      run = "#{root}/java -Xms8m -Xmx64m -XX:+UseSerialGC -XX:ActiveProcessorCount=1 -XX:MaxMetaspaceSize=48m -XX:ReservedCodeCacheSize=32m -Dfile.encoding=UTF-8 -Djava.awt.headless=true -cp . Main"
      unless profile.fetch("source_file") == "Main.java" && profile.fetch("compile_cmd") == compile &&
             profile.fetch("run_cmd") == run && profile.fetch("package") == "openjdk-#{version}-jdk-headless" &&
             profile.fetch("min_memory_kib") == 262144 && profile.fetch("min_processes") == 32
        raise ArgumentError, "invalid Java runtime profile #{profile.fetch('id')}"
      end
    end

    def validate_cpp!(profile)
      version = profile.fetch("version")
      standard = profile.fetch("standard")
      base = {"15" => 1600, "13" => 1700}[version]
      offset = {"c++17" => 1, "c++20" => 2, "c++23" => 3}[standard]
      raise ArgumentError, "invalid C++ compiler, standard or ID" unless base && offset && profile.fetch("id") == base + offset

      compile = "/usr/bin/g++-#{version} -std=#{standard} -O2 -Wall -Wextra -pedantic-errors -finput-charset=UTF-8 -fexec-charset=UTF-8 %s main.cpp -o main"
      unless profile.fetch("source_file") == "main.cpp" && profile.fetch("compile_cmd") == compile &&
             profile.fetch("run_cmd") == "./main" && profile.fetch("package") == "g++-#{version}" &&
             profile.fetch("min_memory_kib") == 65536 && profile.fetch("min_processes") == 8
        raise ArgumentError, "invalid C++ runtime profile #{profile.fetch('id')}"
      end
    end

    def resource_requirements(profile)
      { memory_limit: profile.fetch("min_memory_kib", 0), max_processes_and_or_threads: profile.fetch("min_processes", 0) }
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
