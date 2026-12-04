# frozen_string_literal: true

# Fixed trusted database fixtures only. HTTP admission remains closed.
require Rails.root.join("lib/academy/submission_queue").to_s
abort "disposable hosted VM required" unless ENV["GITHUB_ACTIONS"] == "true" &&
  ENV["RUNNER_ENVIRONMENT"] == "github-hosted" && ENV["RINZLER_VM_TEST_ONLY"] == "1" &&
  ENV["RINZLER_USER_CODE_ENABLED"] == "0" && ENV["POSTGRES_DB"] == "rinzler_acceptance" &&
  ENV["MAX_QUEUE_SIZE"] == "16" && ENV["JUDGE0_BOX_COUNT"] == "1"

def fixture(i)
  value = 1000 + i
  id, source = case i % 3
  when 0 then [1401, "print(#{value})\n"]
  when 1 then [1501, "class Main { public static void main(String[] args) { System.out.println(#{value}); } }"]
  else [1701, "#include <iostream>\nint main(){ std::cout << #{value} << std::endl; }"]
  end
  Submission.new(language_id: id, source_code: source, expected_output: "#{value}\n",
    cpu_time_limit: 3, wall_time_limit: 8, memory_limit: 393216,
    max_processes_and_or_threads: 48, max_file_size: 2048, number_of_runs: 1, enable_network: false)
end

case ENV.fetch("RINZLER_REHEARSAL_PHASE")
when "enqueue"
  abort "expected seven trusted native fixtures" unless Submission.unscoped.count == 7 &&
    Submission.unscoped.where(status_id: [1,2]).count.zero?
  rows = (0...16).map { |i| fixture(i) }
  abort "admission failed" unless Academy::SubmissionQueue.admit(rows, limit: 16) == [true] * 16
  begin
    Academy::SubmissionQueue.admit([fixture(16)], limit: 16)
    abort "capacity exceeded"
  rescue Academy::SubmissionQueue::Full
    puts "PASS: full queue rejected seventeenth fixture"
  end
  abort "unexpected row count" unless Submission.unscoped.count == 23
  puts "PASS: sixteen durable pending fixtures"
when "pending"
  abort "pending rows lost" unless Submission.unscoped.count == 23 &&
    Submission.unscoped.where(status_id: 1).count == 16 &&
    Submission.unscoped.where(status_id: 2).count.zero?
  puts "PASS: sixteen pending jobs preserved after API restart"
when "drain", "verify"
  # Rails runner may retain query results for the duration of its executor
  # context. Worker updates happen on another connection/process.
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  deadline = started + 120
  previous = nil
  Submission.uncached do
    loop do
      counts = Submission.unscoped.group(:status_id).count
      if counts != previous
        puts "Queue snapshot (fresh SQL): #{counts.sort.to_h.inspect}"
        STDOUT.flush
        previous = counts
      end
      break if counts.fetch(1, 0).zero? && counts.fetch(2, 0).zero?
      if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
        outstanding = Submission.unscoped.where(status_id: [1,2]).order(:id).pluck(:id, :status_id)
        abort "queue did not drain; outstanding ID/status pairs: #{outstanding.inspect}"
      end
      sleep 0.25
    end
    rows = Submission.unscoped.order(id: :desc).limit(16).to_a.reverse
    abort "unexpected row count" unless Submission.unscoped.count == 23 && rows.length == 16
    abort "invalid or duplicate token" unless rows.all? { |row| row.token.present? } && rows.map(&:token).uniq.length == 16
    rows.each_with_index do |row, i|
      expected_language = [1401, 1501, 1701][i % 3]
      abort "unexpected execution result for ID #{row.id}, status #{row.status_id}" unless
        row.language_id == expected_language && row.status_id == 3 && row.exit_code == 0 &&
        row.stdout == "#{1000+i}\n" && row.time && row.wall_time && row.memory
    end
  end
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  puts "PASS: all sixteen persisted jobs correct, queue drained in %.3f s (phase %s)" % [elapsed, ENV.fetch("RINZLER_REHEARSAL_PHASE")]
else
  abort "unknown rehearsal phase"
end
