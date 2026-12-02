# frozen_string_literal: true

# Read-only report: no submission code, tokens, credentials or automatic retries.
abort "Academy mode required" unless ENV["JUDGE0_RUNTIME_CATALOG"] == "academy"
pending = Submission.unscoped.where(status_id: 1)
running = Submission.unscoped.where(status_id: 2)
puts "Pending: #{pending.count}"
puts "Running: #{running.count}"
puts "Running submission IDs and start timestamps (review interrupted jobs manually):"
running.order(:started_at, :id).limit(100).pluck(:id, :started_at).each do |id, started|
  puts "#{id}\t#{started&.utc&.iso8601 || 'unknown'}"
end
puts "No jobs or sandbox slots were changed."
