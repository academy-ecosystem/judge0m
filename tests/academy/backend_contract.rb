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
