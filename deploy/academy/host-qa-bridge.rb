# frozen_string_literal: true
# One-shot root-operated QA bridge. Run only inside the dedicated API container.
# No host filesystem, Docker socket or sudo access is granted to Rails.
require "json"
require Rails.root.join("lib/academy/submission_queue").to_s
abort "Wrong QA database" unless ENV["POSTGRES_DB"] == "rinzler_qa"
abort "API gate must remain closed" unless ENV["RINZLER_API_ONLY"] == "1"
abort "Wrong runtime mode" unless ENV["JUDGE0_RUNTIME_CATALOG"] == "academy"
queue = Academy::SubmissionQueue
source = "print(sum(map(int, input().split())))"
fixtures = {"positive" => ["10 20\n", "30\n"], "negative" => ["-2 5\n", "3\n"]}
payload = JSON.parse(ENV.fetch("RINZLER_QA_PAYLOAD", "{}"))
case ENV.fetch("RINZLER_QA_ACTION")
when "next"
  abort "Host live mode required" unless ENV["RINZLER_HOST_QA"] == "1"
  abort "Unfinished running job requires operator review" if Submission.unscoped.where(status_id: 2).exists?
  result = {id: queue.next_id}
when "enqueue"
  input, expected = fixtures.fetch(payload.fetch("fixture"))
  abort "Existing unfinished submissions" if Submission.unscoped.where(status_id: [1,2]).exists?
  row = Submission.new(language_id: 1401, source_code: source, stdin: input,
    expected_output: expected, number_of_runs: 1, cpu_time_limit: 2,
    wall_time_limit: 5, memory_limit: 131072, stack_limit: 8192,
    max_processes_and_or_threads: 1, max_file_size: 128, enable_network: false)
  abort "Admission failed: #{row.errors.full_messages.join('; ')}" unless queue.admit([row], limit: 20) == [true]
  result = {id: row.id, token: row.token}
when "claim"
  id = Integer(payload.fetch("id"))
  abort "Unexpected queue order" unless queue.next_id == id
  row = queue.claim(id)
  abort "Claim failed" unless row
  fixture = fixtures.find { |_, pair| row.source_code == source && row.stdin == pair[0] && row.expected_output == pair[1] }
  abort "Unapproved submission" unless fixture && row.language_id == 1401 && !row.enable_network && !row.is_project &&
    row.compiler_options.blank? && row.command_line_arguments.blank? && row.additional_files.blank? && row.callback_url.blank?
  abort "Duplicate claim" if queue.claim(id)
  result = {id: id, fixture: fixture[0]}
when "finish"
  id = Integer(payload.fetch("id"))
  row = Submission.unscoped.find(id)
  abort "Not processing" unless row.status_id == 2
  fixture = fixtures.find { |_, pair| row.source_code == source && row.stdin == pair[0] && row.expected_output == pair[1] }
  abort "Unapproved result target" unless fixture && row.language_id == 1401
  stdout = payload.fetch("stdout")
  elapsed = Float(payload.fetch("time"))
  wall = Float(payload.fetch("wall_time"))
  memory = Integer(payload.fetch("memory"))
  abort "Invalid metrics" unless elapsed.finite? && wall.finite? && elapsed.between?(0, 5) && wall.between?(0, 6) && memory.between?(0, 131072)
  abort "Unexpected output" unless stdout == fixture[1][1]
  row.stdout = stdout
  row.stderr = ""
  row.assign_attributes(status_id: 3, exit_code: 0, time: elapsed, wall_time: wall, memory: memory, finished_at: Time.current)
  row.save!
  result = {id: id, status: row.status_id}
when "fail"
  id = Integer(payload.fetch("id"))
  count = Submission.unscoped.where(id: id, status_id: 2).update_all(status_id: 13, message: "Controlled QA worker failed", finished_at: Time.current, updated_at: Time.current)
  result = {updated: count}
else
  abort "Unknown QA action"
end
puts "RINZLER_QA_RESULT=" + JSON.generate(result)
