# frozen_string_literal: true
# Persistent stdin/stdout bridge; no listener, no shell execution, no host access.
require "json"
require Rails.root.join("lib/academy/submission_queue").to_s
require Rails.root.join("lib/academy/qa_group").to_s

abort "Host QA only" unless ENV["POSTGRES_DB"] == "rinzler_qa" &&
  ENV["RINZLER_API_ONLY"] == "1" && ENV["RINZLER_HOST_QA"] == "1" &&
  ENV["JUDGE0_RUNTIME_CATALOG"] == "academy"

module HostLiveBridge
  PROFILES = JSON.parse(File.read(Rails.root.join("config/academy/host_qa_fixtures.json"))).to_h { |p| [p.fetch("id"), p] }.freeze
  IDS = ENV["RINZLER_HOST_QA_JAVA"] == "1" ? (ENV["RINZLER_HOST_QA_CPP"] == "1" ? [1401,1501,1502,1601,1602,1603,1701,1702,1703] : [1401,1501,1502]) : [1401]
  QUEUE = Academy::SubmissionQueue
  module_function

  def fixture(row)
    return unless IDS.include?(row.language_id) && !row.enable_network && !row.is_project &&
      row.compiler_options.blank? && row.command_line_arguments.blank? &&
      row.additional_files.blank? && row.callback_url.blank?
    profile = PROFILES.fetch(row.language_id)
    return unless row.source_code == profile.fetch("source")
    return ["group", nil] if Academy::QaGroup.enabled? && Academy::QaGroup.group?(row)
    index = profile.fetch("cases").find_index { |pair| row.stdin == pair.fetch("input") && row.expected_output == pair.fetch("output") }
    index.nil? ? nil : [index.zero? ? "positive" : "negative", profile.fetch("cases").fetch(index)]
  end

  def call(action, payload)
    case action
    when "ready"
      raise "unfinished running job" if Submission.unscoped.where(status_id: 2).exists?
      {ready: true}
    when "claim_next"
      raise "unfinished running job" if Submission.unscoped.where(status_id: 2).exists?
      id = QUEUE.next_id
      return {id: nil} unless id
      row = QUEUE.claim(id)
      raise "claim failed" unless row
      pair = fixture(row)
      unless pair
        fail_job(id)
        raise "unapproved submission"
      end
      {id: id, fixture: pair[0], language_id: row.language_id}
    when "finish"
      id = Integer(payload.fetch("id"))
      row = Submission.unscoped.find(id)
      raise "not processing" unless row.status_id == 2
      pair = fixture(row)
      raise "unapproved result target" unless pair
      if pair[0] == "group"
        result = payload.fetch("result")
        raise "invalid group result" unless result.is_a?(Hash) && result["language_id"] == row.language_id && result["compile_count"] == 1
        cases = result.fetch("cases")
        expected = PROFILES.fetch(row.language_id).fetch("cases")
        raise "invalid group cases" unless cases.is_a?(Array) && cases.size == 2
        cases.each_with_index do |item, i|
          raise "invalid group case" unless item.is_a?(Hash) && item["fixture"] == ["positive", "negative"][i] && item["stdout"] == expected[i]["output"]
          time, wall, memory = Float(item.fetch("time")), Float(item.fetch("wall_time")), Integer(item.fetch("memory"))
          raise "invalid group metrics" unless time.finite? && wall.finite? && time.between?(0, 10) && wall.between?(0, 16) && memory.between?(0, 393216)
        end
        compile = result.fetch("compile")
        time, wall, memory = Float(compile.fetch("time")), Float(compile.fetch("wall_time")), Integer(compile.fetch("memory"))
        raise "invalid compile metrics" unless time.finite? && wall.finite? && time.between?(0, 10) && wall.between?(0, 16) && memory.between?(0, 393216)
        row.stdout = JSON.generate({compile_count: 1, compile: compile.slice("time", "wall_time", "memory"), cases: cases.map { |c| c.slice("fixture", "stdout", "time", "wall_time", "memory") }})
        row.stderr = ""
        row.assign_attributes(status_id: 3, exit_code: 0, finished_at: Time.current)
        row.save!
        return {id: id, status: 3}
      end
      stdout = payload.fetch("stdout")
      elapsed = Float(payload.fetch("time"))
      wall = Float(payload.fetch("wall_time"))
      memory = Integer(payload.fetch("memory"))
      raise "invalid metrics" unless elapsed.finite? && wall.finite? && elapsed.between?(0,20) && wall.between?(0,32) && memory.between?(0,row.language_id == 1401 ? 131072 : 393216)
      raise "unexpected stdout" unless stdout == pair[1].fetch("output")
      row.stdout = stdout
      row.stderr = ""
      row.assign_attributes(status_id: 3, exit_code: 0, time: elapsed, wall_time: wall, memory: memory, finished_at: Time.current)
      row.save!
      {id: id, status: 3}
    when "fail"
      {updated: fail_job(Integer(payload.fetch("id")))}
    else
      raise "unknown action"
    end
  end

  def fail_job(id)
    Submission.unscoped.where(id: id, status_id: 2).update_all(
      status_id: 13, message: "Controlled QA worker failed", finished_at: Time.current, updated_at: Time.current)
  end
end

STDOUT.sync = true
STDIN.each_line(8192) do |line|
  seq = nil
  begin
    raise "oversized request" unless line.end_with?("\n") && line.bytesize <= 8192
    request = JSON.parse(line)
    seq = request.fetch("seq")
    raise "invalid sequence" unless seq.is_a?(Integer) && seq.positive?
    payload = request.fetch("payload")
    raise "invalid payload" unless payload.is_a?(Hash)
    result = ActiveRecord::Base.uncached do
      HostLiveBridge.call(request.fetch("action"), payload)
    end
    puts "RINZLER_RPC=" + JSON.generate(seq: seq, result: result)
  rescue StandardError => error
    warn "Host QA bridge stopped: #{error.class}"
    puts "RINZLER_RPC=" + JSON.generate(seq: seq, error: "Host QA bridge failure")
    break
  end
end
