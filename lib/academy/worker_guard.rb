# frozen_string_literal: true

require_relative "sandbox_layout"

module Academy
  # Native acceptance uses a single worker process per exclusive pool.
  # Never clear dirty markers, delete locks or retry interrupted jobs here.
  class WorkerGuard
    class Unsafe < StandardError; end

    def initialize(directory:, root:, count:)
      @directory, @root, @count = directory, root, count
      raise Unsafe, "invalid pool count" unless (1..1000).cover?(count)
      stat = File.lstat(directory)
      unless stat.directory? && stat.uid == Process.euid && (stat.mode & 0o077).zero? &&
             File.realpath(directory) == directory
        raise Unsafe, "invalid private slot directory"
      end
      @lease = File.open(File.join(directory, "worker.lock"),
                         File::RDWR | File::CREAT | File::NOFOLLOW, 0o600)
      unless @lease.stat.file? && @lease.stat.uid == Process.euid &&
             (@lease.stat.mode & 0o077).zero? && @lease.flock(File::LOCK_EX | File::LOCK_NB)
        raise Unsafe, "another worker owns the pool or the lock is invalid"
      end
    rescue StandardError
      close
      raise
    end

    def check_clean!
      @count.times do |id|
        box = SandboxLayout.expected_box(@root, id)
        raise Unsafe, "existing sandbox #{id} requires review" if File.exist?(box) || File.symlink?(box)
        marker = File.join(@directory, "#{id}.lock")
        next unless File.exist?(marker) || File.symlink?(marker)
        File.open(marker, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
          info = file.stat
          unless info.file? && info.uid == Process.euid && (info.mode & 0o077).zero? &&
                 file.flock(File::LOCK_EX | File::LOCK_NB) && info.size.zero?
            raise Unsafe, "sandbox slot #{id} requires review"
          end
        end
      end
      true
    end

    def close
      @lease&.close unless @lease&.closed?
    end
  end
end
