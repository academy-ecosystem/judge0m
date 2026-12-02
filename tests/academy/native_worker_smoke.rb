# frozen_string_literal: true

# Only a fixed trusted fixture in a disposable hosted CI DB.
require_relative "../../lib/academy/submission_queue"
abort "hosted CI only" unless ENV["RUNNER_ENVIRONMENT"] == "github-hosted" && ENV["GITHUB_ACTIONS"] == "true"
abort "wrong database or admission mode" unless ENV["POSTGRES_DB"] == "rinzler_acceptance" &&
  ENV["RINZLER_VM_TEST_ONLY"] == "1" && ENV["RINZLER_USER_CODE_ENABLED"] == "0" &&
  ENV["JUDGE0_RUNTIME_CATALOG"] == "academy"
abort "expected empty database" unless Submission.unscoped.count.zero?
# Sequential trusted fixtures exercise reuse of the same single Isolate slot.
cases = [
  { label: "Python stdin", id: 1401, source: "a, b = map(int, input().split())\nprint(a + b)\n", input: "17 25\n", output: "42\n", status: 3 },
  { label: "Java stdin", id: 1501, source: 'import java.util.Scanner; class Main { public static void main(String[] args) { Scanner s = new Scanner(System.in); System.out.println(s.nextInt() + s.nextInt()); } }', input: "17 25\n", output: "42\n", status: 3 },
  { label: "C++ stdin", id: 1701, source: '#include <iostream>
int main() { int a,b; std::cin >> a >> b; std::cout << a+b << std::endl; }', input: "17 25\n", output: "42\n", status: 3 },
  { label: "Python no stdin", id: 1401, source: "print(42)\n", output: "42\n", status: 3 },
  { label: "C++ compilation error", id: 1701, source: 'int main( {', status: 6 },
  { label: "Python timeout", id: 1401, source: "while True:\n    pass\n", status: 5, cpu: 1, wall: 5 },
  { label: "Python wrong answer", id: 1401, source: "print(41)\n", output: "42\n", actual: "41\n", status: 4 }
].freeze

cases.each do |item|
  fixture = Submission.new(language_id: item.fetch(:id), source_code: item.fetch(:source),
    stdin: item[:input], expected_output: item[:output],
    cpu_time_limit: item.fetch(:cpu, 3), wall_time_limit: item.fetch(:wall, 8),
    memory_limit: 393216, max_processes_and_or_threads: 48, max_file_size: 2048,
    number_of_runs: 1, enable_network: false)
  abort "#{item[:label]} admission failed" unless Academy::SubmissionQueue.admit([fixture], limit: 1) == [true]
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 60
  loop do
    fixture.reload
    break unless [1, 2].include?(fixture.status_id)
    abort "#{item[:label]} polling timed out" if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
    sleep 0.25
  end
  abort "#{item[:label]}: unexpected status #{fixture.status_id}" unless fixture.status_id == item.fetch(:status)
  if [3, 4].include?(fixture.status_id)
    abort "#{item[:label]}: incorrect output" unless fixture.stdout == item.fetch(:actual, item[:output]) && fixture.exit_code == 0
    abort "#{item[:label]}: missing resource accounting" unless fixture.time && fixture.wall_time && fixture.memory
  elsif fixture.status_id == 6
    abort "#{item[:label]}: missing compiler diagnostics" unless fixture.compile_output.present?
  end
  abort "queue not drained" unless Submission.unscoped.where(status_id: [1, 2]).count.zero?
  puts "PASS: #{item[:label]}"
end
abort "unexpected submission count" unless Submission.unscoped.count == cases.length
puts "RINZLER NATIVE WORKER MULTILANGUAGE: #{cases.length}/#{cases.length} PASS"
