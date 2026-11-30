# frozen_string_literal: true

require "fileutils"

module Academy
  # One pool per worker VM and Isolate box_root. Never share a box_root
  # across independently configured pools. Lock files must not be deleted.
  class SandboxSlots
    class Unavailable < StandardError; end

    attr_reader :id

    def self.acquire(directory: ENV.fetch("JUDGE0_SLOT_DIR", "/api/tmp/isolate-slots"),
                     count: Integer(ENV.fetch("JUDGE0_BOX_COUNT", "32")), timeout: 10)
      raise ArgumentError, "box count must be between 1 and 1000" unless (1..1000).cover?(count)
      FileUtils.mkdir_p(directory, mode: 0o700)
      stat = File.lstat(directory)
      unless stat.directory? && stat.uid == Process.euid && (stat.mode & 0o077).zero?
        raise Unavailable, "slot directory must be private and worker-owned"
      end
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      loop do
        count.times do |id|
          lock = File.open(File.join(directory, "#{id}.lock"), File::RDWR | File::CREAT | File::NOFOLLOW, 0o600)
          leased = false
          begin
            if lock.flock(File::LOCK_EX | File::LOCK_NB) && lock.read.empty?
              leased = true
              return new(id, lock)
            end
          ensure
            lock.close unless leased
          end
        end
        break if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
        sleep 0.1
      end
      raise Unavailable, "no clean Isolate slot available"
    end

    def initialize(id, lock)
      @id = id
      @lock = lock
    end

    def mark_dirty!
      @lock.rewind
      @lock.write("dirty\n")
      @lock.flush
      @lock.fsync
    end

    def mark_clean!
      @lock.truncate(0)
      @lock.rewind
      @lock.fsync
    end

    def release
      @lock.close unless @lock.closed?
    end
  end
end
