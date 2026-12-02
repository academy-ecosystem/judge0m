# Run with Rails runner against a disposable test DB/Redis only.
# No submissions are executed and no Isolate privileges are needed.
require "json"
raise "Test environment required" unless Rails.env.test?
raise "Disposable test database required" unless ENV["POSTGRES_DB"] == "judge0_test"

session = ActionDispatch::Integration::Session.new(Rails.application)
def expect_status(session, expected, label)
  raise "#{label}: expected HTTP #{expected}, got #{session.response.status}" unless session.response.status == expected
  puts "PASS: #{label}"
end

headers = { "X-Auth-Token" => ENV.fetch("AUTHN_TOKEN") }
admin = headers.merge("X-Auth-User" => ENV.fetch("AUTHZ_TOKEN"))
session.post("/authenticate")
expect_status(session, 401, "no token")
session.post("/authenticate", params: { "X-Auth-Token" => ENV.fetch("AUTHN_TOKEN") })
expect_status(session, 401, "query or body token rejected")
session.post("/authenticate", headers: headers)
expect_status(session, 200, "valid header")
session.post("/authorize", headers: headers)
expect_status(session, 403, "ordinary token cannot authorize")
session.post("/authorize", headers: admin)
expect_status(session, 200, "admin header")
session.get("/languages", headers: headers)
expect_status(session, 200, "language registry")
languages = JSON.parse(session.response.body)
raise "Missing historical language IDs" unless [54, 62, 71].all? { |id| languages.any? { |l| l.fetch("id") == id } }
session.get("/statuses", headers: headers)
expect_status(session, 200, "status registry")
session.post("/submissions?wait=true", headers: headers, params: {}, as: :json)
expect_status(session, 400, "synchronous execution forbidden")
session.get("/submissions", headers: headers)
expect_status(session, 403, "submission listing requires authorization")
session.get("/submissions", headers: admin)
expect_status(session, 200, "authorized submission listing")
# Test seeding without mutating existing rows or deleting custom registrations.
Language.transaction do
  row = Language.unscoped.create!(id: 9000, name: "CI test language", is_archived: true, source_file: "test.txt", run_cmd: "/bin/cat test.txt")
  2.times { load Rails.root.join("db/seeds.rb") }
  raise "Language seed deleted custom record" unless Language.unscoped.exists?(row.id)
  raise ActiveRecord::Rollback
end
puts "PASS: repeated language seed preserves custom entries"

# The legacy seed retains new IDs but keeps them archived. Academy mode
# activates only selected reviewed profiles and preserves historical rows.
raise "New profiles unexpectedly active" unless Language.unscoped.where(id: [1301, 1401], is_archived: true).count == 2
previous_mode = ENV["JUDGE0_RUNTIME_CATALOG"]
previous_ids = ENV["JUDGE0_ENABLED_LANGUAGE_IDS"]
begin
  Language.transaction do
    ENV["JUDGE0_RUNTIME_CATALOG"] = "academy"
    ENV["JUDGE0_ENABLED_LANGUAGE_IDS"] = "1401"
    load Rails.root.join("db/seeds.rb")
    raise "Unexpected Academy active IDs" unless Language.pluck(:id) == [1401]
    raise "Historical Python missing" unless Language.unscoped.exists?(71)
    raise ActiveRecord::Rollback
  end
ensure
  ENV["JUDGE0_RUNTIME_CATALOG"] = previous_mode
  ENV["JUDGE0_ENABLED_LANGUAGE_IDS"] = previous_ids
end
puts "PASS: explicit Python activation and historical ID preservation"

# Exercise Java defaults and explicit lower-bound rejection without enqueueing.
begin
  Language.transaction do
    ENV["JUDGE0_RUNTIME_CATALOG"] = "academy"
    ENV["JUDGE0_ENABLED_LANGUAGE_IDS"] = "1501,1502"
    load Rails.root.join("db/seeds.rb")
    raise "Unexpected Java registry" unless Language.pluck(:id).sort == [1501, 1502]
    java = Submission.new(language_id: 1501, source_code: "class Main {}")
    java.valid?
    raise "Java memory default too low" unless java.memory_limit >= 262144
    raise "Java process default too low" unless java.max_processes_and_or_threads >= 32
    too_small = Submission.new(language_id: 1502, source_code: "class Main {}", memory_limit: 65536, max_processes_and_or_threads: 4)
    too_small.valid?
    raise "Low Java memory accepted" if too_small.errors[:memory_limit].empty?
    raise "Low Java process limit accepted" if too_small.errors[:max_processes_and_or_threads].empty?
    raise ActiveRecord::Rollback
  end
ensure
  ENV["JUDGE0_RUNTIME_CATALOG"] = previous_mode
  ENV["JUDGE0_ENABLED_LANGUAGE_IDS"] = previous_ids
end
puts "PASS: Java profile defaults and explicit resource limits"

# The same resource and activation policy applies to C++ profiles.
begin
  Language.transaction do
    ENV["JUDGE0_RUNTIME_CATALOG"] = "academy"
    ENV["JUDGE0_ENABLED_LANGUAGE_IDS"] = "1301,1401,1501,1502,1601,1602,1603"
    load Rails.root.join("db/seeds.rb")
    raise "Unexpected mixed language registry" unless Language.pluck(:id).sort == [1301,1401,1501,1502,1601,1602,1603]
    raise "Historical C++ ID missing" unless Language.unscoped.exists?(54)
    cpp = Submission.new(language_id: 1603, source_code: "int main(){}")
    cpp.valid?
    raise "C++ memory default too low" unless cpp.memory_limit >= 65536
    raise "C++ process default too low" unless cpp.max_processes_and_or_threads >= 8
    low = Submission.new(language_id: 1603, source_code: "int main(){}", memory_limit: 2048, max_processes_and_or_threads: 1)
    low.valid?
    raise "Low C++ memory accepted" if low.errors[:memory_limit].empty?
    raise "Low C++ process limit accepted" if low.errors[:max_processes_and_or_threads].empty?
    inactive = Submission.new(language_id: 1703, source_code: "int main(){}")
    inactive.valid?
    raise "Inactive compiler profile accepted" if inactive.errors[:language_id].empty?
    raise ActiveRecord::Rollback
  end
ensure
  ENV["JUDGE0_RUNTIME_CATALOG"] = previous_mode
  ENV["JUDGE0_ENABLED_LANGUAGE_IDS"] = previous_ids
end
puts "PASS: mixed registry, C++ resource policy and inactive compiler rejection"

# Real PostgreSQL queue contract (no sandbox execution).
require_relative "../../lib/academy/submission_queue"
queue = Academy::SubmissionQueue
raise "Expected clean test queue" unless Submission.unscoped.where(status_id: [1, 2]).count.zero?
begin
  Language.transaction do
    ENV["JUDGE0_RUNTIME_CATALOG"] = "academy"
    ENV["JUDGE0_ENABLED_LANGUAGE_IDS"] = "1401"
    load Rails.root.join("db/seeds.rb")
    a = Submission.new(language_id: 1401, source_code: "print(1)")
    b = Submission.new(language_id: 1401, source_code: "print(2)")
    raise "Admission failed" unless queue.admit([a,b], limit: 2) == [true,true]
    raise "Missing queue timestamp" unless a.reload.queued_at
    raise "FIFO order violated" unless queue.next_id == a.id
    begin
      queue.admit([Submission.new(language_id: 1401, source_code: "print(3)")], limit: 2)
      raise "Queue admitted beyond capacity"
    rescue Academy::SubmissionQueue::Full
      # Expected rejection.
    end
    claimed = queue.claim(a.id)
    raise "Claim did not transition" unless claimed && claimed.status_id == 2 && claimed.started_at
    raise "Duplicate claim succeeded" if queue.claim(a.id)
    raise "Next pending row incorrect" unless queue.next_id == b.id
    claimed.update_columns(status_id: 3, finished_at: Time.current)
    c = Submission.new(language_id: 1401, source_code: "print(3)")
    raise "Capacity not released" unless queue.admit([c], limit: 2) == [true]
    raise ActiveRecord::Rollback
  end
ensure
  ENV["JUDGE0_RUNTIME_CATALOG"] = previous_mode
  ENV["JUDGE0_ENABLED_LANGUAGE_IDS"] = previous_ids
end
puts "PASS: PostgreSQL queue admission, FIFO, claim, duplicate prevention and capacity release"
