# frozen_string_literal: true

# Explicit operator-assisted reconciliation for the disposable hosted VM only.
# Keep the API admission closed and all workers stopped.
require "json"
require "open3"
require_relative "../../lib/academy/worker_guard"
require_relative "../../lib/academy/sandbox_layout"

abort "Disposable hosted VM only" unless ENV["GITHUB_ACTIONS"] == "true" &&
  ENV["RUNNER_ENVIRONMENT"] == "github-hosted" && ENV["RINZLER_VM_TEST_ONLY"] == "1" &&
  ENV["RINZLER_USER_CODE_ENABLED"] == "0" && ENV["JUDGE0_RUNTIME_CATALOG"] == "academy" &&
  ENV["POSTGRES_DB"] == "rinzler_acceptance" && ENV["JUDGE0_BOX_COUNT"] == "1" &&
  ENV["RINZLER_RECONCILE"] == "confirmed-crash-fixture"

guard = nil
begin
  directory = ENV.fetch("JUDGE0_SLOT_DIR")
  root = ENV.fetch("JUDGE0_BOX_ROOT")
  guard = Academy::WorkerGuard.new(directory: directory, root: root, count: 1)
  tokens = JSON.parse(File.read(File.join(ENV.fetch("RUNNER_TEMP"), "rinzler-crash-state.json")))
  abort "Invalid recovery state" unless tokens.is_a?(Array) && tokens.size == 2 &&
    tokens.uniq.size == 2 && tokens.all? { |t| t.is_a?(String) && t.match?(/\A[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z/) }
  interrupted = Submission.unscoped.find_by!(token: tokens[0])
  pending = Submission.unscoped.find_by!(token: tokens[1])
  abort "Unexpected queue state" unless interrupted.status_id == 2 && pending.status_id == 1 &&
    Submission.unscoped.where(status_id: 2).count == 1 && Submission.unscoped.where(status_id: 1).count == 1
  box = Academy::SandboxLayout.expected_box(root, 0)
  abort "Expected quarantined box" unless File.directory?(box) && !File.symlink?(box)
  cg_root, status = Open3.capture2("isolate", "--print-cg-root")
  cg_root = cg_root.strip
  abort "Invalid cgroup root" unless status.success? && cg_root.start_with?("/sys/fs/cgroup/") &&
    File.realpath(cg_root) == cg_root && File.directory?(cg_root)
  cg = File.join(cg_root, "box-0")
  File.open(File.join(directory, "0.lock"), File::RDWR | File::NOFOLLOW | File::NONBLOCK) do |slot|
    info = slot.stat
    abort "Invalid dirty slot" unless info.file? && info.uid == Process.euid &&
      (info.mode & 0o077).zero? && slot.flock(File::LOCK_EX | File::LOCK_NB) && slot.read == "dirty\n"
    # Isolate owns the child runtime and cgroup. Wait for the bounded fixture
    # to exit, then require an empty cgroup before invoking official cleanup.
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 25
    loop do
      abort "Expected crash cgroup missing" unless File.directory?(cg)
      events = File.read(File.join(cg, "cgroup.events"))
      break if events.lines.any? { |line| line.strip == "populated 0" }
      abort "Crash cgroup still populated" if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
      sleep 0.25
    end
    puts "PASS: interrupted sandbox cgroup contains no live processes"
    abort "Isolate cleanup failed" unless system("isolate", "--cg", "-b", "0", "--cleanup")
    abort "Sandbox cleanup incomplete" if File.exist?(box) || File.symlink?(box) ||
      File.exist?(cg) || File.symlink?(cg)
    puts "PASS: official Isolate cleanup removed box and cgroup"
    # Preserve the token and source. No retry; mark only the interrupted row.
    Submission.transaction do
      row = Submission.unscoped.lock.find(interrupted.id)
      abort "Interrupted row changed" unless row.status_id == 2
      abort "Pending row changed" unless Submission.unscoped.find(pending.id).status_id == 1
      abort "Could not reconcile row" unless row.update_columns(status_id: 13,
        message: "Execution interrupted; operator reconciled sandbox", finished_at: Time.current, updated_at: Time.current)
    end
    # Clear the marker only after physical cleanup and durable terminal status.
    slot.truncate(0)
    slot.fsync
  end
  guard.check_clean!
  puts "PASS: interrupted job finalized; original pending job preserved; pool clean"
ensure
  guard&.close
end
