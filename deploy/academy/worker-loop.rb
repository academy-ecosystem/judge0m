# frozen_string_literal: true

require_relative "../../lib/academy/submission_queue"
abort "Dedicated VM acceptance only" unless ENV["RINZLER_VM_TEST_ONLY"] == "1"
abort "Academy mode required" unless ENV["JUDGE0_RUNTIME_CATALOG"] == "academy"

stopping = false
%w[TERM INT].each { |signal| Signal.trap(signal) { stopping = true } }
puts "Rinzler worker started (VM acceptance mode)"
until stopping
  begin
    id = Submission.uncached { Academy::SubmissionQueue.next_id }
    if id && !stopping
      IsolateJob.perform_now(id)
    else
      sleep 0.25 unless stopping
    end
  rescue StandardError => error
    Rails.logger.error("Rinzler worker polling error: #{error.class}")
    sleep 2 unless stopping
  end
end
puts "Rinzler worker stopped"
