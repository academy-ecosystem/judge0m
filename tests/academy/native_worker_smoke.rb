# frozen_string_literal: true

# Only a fixed trusted fixture in a disposable hosted CI DB.
require_relative "../../lib/academy/submission_queue"
abort "hosted CI only" unless ENV["RUNNER_ENVIRONMENT"] == "github-hosted" && ENV["GITHUB_ACTIONS"] == "true"
abort "wrong database or admission mode" unless ENV["POSTGRES_DB"] == "rinzler_acceptance" &&
  ENV["RINZLER_VM_TEST_ONLY"] == "1" && ENV["RINZLER_USER_CODE_ENABLED"] == "0" &&
  ENV["JUDGE0_RUNTIME_CATALOG"] == "academy"
abort "expected empty database" unless Submission.unscoped.count.zero?
fixture = Submission.new(language_id: 1701, source_code: '#include <iostream>
int main() { std::cout << 42 << std::endl; }', expected_output: "42\n",
  cpu_time_limit: 3, wall_time_limit: 8, memory_limit: 393216,
  max_processes_and_or_threads: 48, max_file_size: 2048, number_of_runs: 1,
  enable_network: false)
abort "trusted fixture admission failed" unless Academy::SubmissionQueue.admit([fixture], limit: 1) == [true]
deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 60
loop do
  fixture.reload
  break unless [1, 2].include?(fixture.status_id)
  abort "trusted fixture polling timed out" if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
  sleep 0.25
end
abort "trusted fixture failed: status #{fixture.status_id}" unless fixture.status_id == 3 &&
  fixture.stdout == "42\n" && fixture.exit_code == 0
abort "missing resource accounting" unless fixture.time && fixture.wall_time && fixture.memory
abort "queue not drained" unless Submission.unscoped.where(status_id: [1, 2]).count.zero?
puts "PASS: trusted C++ fixture, output, resource accounting and drained PostgreSQL queue"
