# frozen_string_literal: true

module Academy
  # Host-side files are created only within an already validated workdir.
  # The worker must have explicit ownership/access; no sudo fallback.
  module SandboxFiles
    module_function

    def create(path)
      File.open(path, File::RDWR | File::CREAT | File::EXCL | File::NOFOLLOW, 0o600) do |file|
        raise "invalid sandbox file" unless file.stat.file? && file.stat.uid == Process.euid
      end
    end

    def clear(path)
      File.open(path, File::WRONLY | File::NOFOLLOW) do |file|
        raise "invalid sandbox file" unless file.stat.file? && file.stat.uid == Process.euid
        file.truncate(0)
      end
    end

    def remove(path)
      File.unlink(path)
    end
  end
end
