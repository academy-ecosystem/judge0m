# frozen_string_literal: true

module Academy
  module SandboxLayout
    JAVA_CONFIG = {1501 => '/etc/java-21-openjdk', 1502 => '/etc/java-25-openjdk'}.freeze
    module_function

    def expected_box(root, box_id)
      raise ArgumentError, 'invalid box ID' unless box_id.is_a?(Integer) && box_id.between?(0, 999)
      unless root.is_a?(String) && root.match?(%r{\A/[a-zA-Z0-9_./-]+\z}) &&
             File.expand_path(root) == root && root != '/' && File.directory?(root) &&
             !File.symlink?(root) && File.realpath(root) == root
        raise ArgumentError, 'invalid box root'
      end
      stat = File.stat(root)
      raise ArgumentError, 'box root must be root-owned and not group/world writable' unless stat.uid.zero? && (stat.mode & 0o022).zero?
      File.join(root, box_id.to_s)
    end

    # Only the JVM's fixed configuration directory is added to Isolate's
    # default mount set. Submission input never supplies a mount path.
    def java_etc_option(language_id)
      path = JAVA_CONFIG[language_id]
      return '' unless path && File.directory?(path)
      "-d #{path}:noexec"
    end
  end
end
