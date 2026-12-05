# frozen_string_literal: true

require_relative "../../lib/academy/submission_queue"
require_relative "../../lib/academy/worker_guard"
abort "Native deployment mode required" unless ENV["RINZLER_VM_TEST_ONLY"] == "1" || ENV["RINZLER_DEPLOYMENT"] == "grid-1.0"
abort "Academy mode required" unless ENV["JUDGE0_RUNTIME_CATALOG"] == "academy"

stopping = false
%w[TERM INT].each { |signal| Signal.trap(signal) { stopping = true } }
guard = nil
begin
  guard = Academy::WorkerGuard.new(directory: ENV.fetch("JUDGE0_SLOT_DIR"),
    root: ENV.fetch("JUDGE0_BOX_ROOT"), count: Integer(ENV.fetch("JUDGE0_BOX_COUNT")))
  guard.check_clean!
  abort "Recovery required: interrupted running submissions" if Submission.unscoped.where(status_id: 2).exists?
  puts "Rinzler native worker started"
  until stopping
    begin
      id = Submission.uncached { Academy::SubmissionQueue.next_id }
      if id && !stopping
        guard.check_clean!
        IsolateJob.perform_now(id)
        guard.check_clean!
      else
        sleep 0.25 unless stopping
      end
    rescue Academy::WorkerGuard::Unsafe
      raise
    rescue StandardError => error
      Rails.logger.error("Rinzler worker polling error: #{error.class}")
      # A failed claim/execution may leave a running row. Do not consume more
      # work until an operator has verified the queue and sandbox state.
      guard.check_clean!
      abort "Recovery required: interrupted running submissions" if Submission.unscoped.where(status_id: 2).exists?
      sleep 2 unless stopping
    end
  end
  puts "Rinzler worker stopped"
rescue Academy::WorkerGuard::Unsafe => error
  abort "Recovery required: #{error.message}"
ensure
  guard&.close
end
