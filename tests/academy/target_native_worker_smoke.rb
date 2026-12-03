# frozen_string_literal: true

# Fixed trusted fixtures on the owner-approved, clean local VPS installation.
# No user-supplied source, HTTP admission or production data.
require "etc"
require Rails.root.join("lib/academy/submission_queue").to_s
abort "explicit local acceptance approval required" unless ENV["RINZLER_TARGET_ACCEPTANCE"] == "controlled-fixtures"
abort "wrong service identity or application path" unless Etc.getpwuid(Process.euid).name == "rinzler-api" &&
  Rails.root.to_s == "/opt/rinzler-acceptance/api"
abort "unexpected database connection" unless
  ActiveRecord::Base.connection.select_value("SELECT current_database()") == "rinzler_acceptance" &&
  ActiveRecord::Base.connection.select_value("SELECT current_user") == "rinzler_acceptance" &&
  ENV["POSTGRES_HOST"] == "127.0.0.1" && ENV["PORT"] == "2359" &&
  ENV["MAX_QUEUE_SIZE"] == "16" && ENV["JUDGE0_BOX_COUNT"] == "1"
# The staging package intentionally has mode 0700 and belongs to root.
# Publish only its non-secret revision marker in the installed application base.
require "digest"
def reviewed_file?(path)
  info = File.lstat(path)
  info.file? && info.uid.zero? && (info.mode & 0o022).zero? && File.readable?(path)
rescue SystemCallError
  false
end

base = "/opt/rinzler-acceptance"
marker = File.join(base, "SOURCE_REVISION")
abort "installed source revision marker missing or invalid" unless
  reviewed_file?(marker) &&
  File.read(marker).strip == "2c0e22905b4c54fbd47d3aa5c369368ee86ce460"

expected = {
  "Gemfile.academy" => "b97c4c223949bb1da4a57c6759ba29f5537d1cdb76a017ca222d8cebc323d526",
  "Gemfile.academy.lock" => "b7dbc8910043c3c71101d015a4820137cbb589c9b1ff5fa381672c3bc5c9e77b"
}
%w[api worker].each do |tree|
  expected.each do |name, digest|
    path = File.join(base, tree, name)
    abort "installed dependency verification failed: #{tree}/#{name}" unless
      reviewed_file?(path) && Digest::SHA256.file(path).hexdigest == digest
  end
end
puts "PASS: installed revision marker and both dependency manifests verified"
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

Submission.uncached do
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
puts "RINZLER TARGET NATIVE WORKER MULTILANGUAGE: #{cases.length}/#{cases.length} PASS"
end
