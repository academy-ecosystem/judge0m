# frozen_string_literal: true

module Academy
  module SandboxLayout
    JAVA_CONFIG = {1501 => '/etc/java-21-openjdk', 1502 => '/etc/java-25-openjdk'}.freeze
    module_function

    # Only the JVM's fixed configuration directory is added to Isolate's
    # default mount set. Submission input never supplies a mount path.
    def java_etc_option(language_id)
      path = JAVA_CONFIG[language_id]
      return '' unless path && File.directory?(path)
      "-d #{path}:noexec"
    end
  end
end
