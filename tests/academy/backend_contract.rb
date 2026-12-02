# Run with Rails runner against a disposable test DB/Redis only.
# No submissions are executed and no Isolate privileges are needed.
require "json"
raise "Test environment required" unless Rails.env.test?
raise "Disposable test database required" unless ENV["POSTGRES_DB"] == "judge0_test"

session = ActionDispatch::Integration::Session.new(Rails.application)
def expect_status(session, expected, label)
  raise "#{label}: expected HTTP #{expected}, got #{session.response.status}: #{session.response.body}" unless session.response.status == expected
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

# Fixed-pair API uses the existing durable queue and is off unless explicitly enabled.
group_env = %w[POSTGRES_DB JUDGE0_RUNTIME_CATALOG JUDGE0_ENABLED_LANGUAGE_IDS RINZLER_API_ONLY RINZLER_HOST_QA RINZLER_HOST_QA_JAVA RINZLER_HOST_QA_CPP RINZLER_HOST_QA_GROUPS].to_h { |key| [key, ENV[key]] }
begin
  Language.transaction do
    ENV['JUDGE0_RUNTIME_CATALOG'] = 'academy'
    ENV['JUDGE0_ENABLED_LANGUAGE_IDS'] = '1501'
    load Rails.root.join('db/seeds.rb')
    ENV['POSTGRES_DB'] = 'rinzler_qa' # Existing connection remains the disposable test DB.
    %w[RINZLER_API_ONLY RINZLER_HOST_QA RINZLER_HOST_QA_JAVA RINZLER_HOST_QA_CPP].each { |key| ENV[key] = '1' }
    ENV.delete('RINZLER_HOST_QA_GROUPS')
    session.post('/academy/v1/qa/groups', headers: headers, params: { language_id: 1501 }, as: :json)
    expect_status(session, 404, 'group mode defaults off')
    ENV['RINZLER_HOST_QA_GROUPS'] = '1'
    session.post('/academy/v1/qa/groups', params: { language_id: 1501 }, as: :json)
    expect_status(session, 401, 'group API requires authentication')
    session.get('/academy/v1/qa/groups/capabilities', headers: headers)
    expect_status(session, 200, 'group capability marker')
    capabilities = JSON.parse(session.response.body)
    raise 'incorrect group capability' unless capabilities['mode'] == 'fixed-pair-v1' && capabilities['language_ids'] == [1501]
    session.post('/academy/v1/qa/groups', headers: headers, params: { language_id: 1501, source_code: 'untrusted' }, as: :json)
    expect_status(session, 422, 'group API rejects submitted code')
    session.post('/academy/v1/qa/groups', headers: headers, params: { language_id: 1401 }, as: :json)
    expect_status(session, 422, 'group API rejects unsupported profile')
    session.post('/academy/v1/qa/groups', headers: headers, params: { language_id: 1501 }, as: :json)
    expect_status(session, 201, 'fixed group admitted')
    token = JSON.parse(session.response.body).fetch('token')
    row = Submission.unscoped.find_by!(token: token)
    raise 'fixed group marker missing' unless Academy::QaGroup.group?(row) && row.status_id == 1 && row.queued_at
    session.get("/academy/v1/qa/groups/#{token}", headers: headers)
    expect_status(session, 200, 'group status visible')
    raise 'group not pending' unless JSON.parse(session.response.body)['status_id'] == 1
    # Load the bridge definitions without entering its stdin protocol loop.
    bridge = File.read(Rails.root.join('deploy/academy/host-live-qa-bridge.rb')).split("STDOUT.sync = true").first
    eval(bridge, TOPLEVEL_BINDING, 'host-live-qa-bridge.rb')
    claimed = Academy::SubmissionQueue.claim(row.id)
    raise 'group claim failed' unless claimed
    raise 'group fixture rejected' unless HostLiveBridge.fixture(claimed).first == 'group'
    metrics = { 'time' => 0.1, 'wall_time' => 0.2, 'memory' => 1024 }
    result = { 'language_id' => 1501, 'compile_count' => 1, 'compile' => metrics,
      'cases' => [metrics.merge('fixture' => 'positive', 'stdout' => "30\n"),
                  metrics.merge('fixture' => 'negative', 'stdout' => "3\n")] }
    bad = Marshal.load(Marshal.dump(result))
    bad['cases'][1]['stdout'] = 'wrong'
    begin
      HostLiveBridge.call('finish', { 'id' => row.id, 'result' => bad })
      raise 'bad group result accepted'
    rescue RuntimeError => e
      raise unless e.message == 'invalid group case'
    end
    raise 'invalid result changed status' unless row.reload.status_id == 2
    HostLiveBridge.call('finish', { 'id' => row.id, 'result' => result })
    session.get("/academy/v1/qa/groups/#{token}", headers: headers)
    expect_status(session, 200, 'completed group status')
    returned = JSON.parse(session.response.body)
    raise 'completed group result missing' unless returned['status_id'] == 3 && returned.dig('result', 'compile_count') == 1 && returned.dig('result', 'cases').size == 2
    other = Submission.create!(language_id: 1501, source_code: 'class Main {}')
    session.get("/academy/v1/qa/groups/#{other.token}", headers: headers)
    expect_status(session, 404, 'ordinary submissions excluded')
    raise ActiveRecord::Rollback
  end
ensure
  group_env.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
end

# User-code admission in Academy mode requires an explicit deployment opt-in.
policy_env = %w[JUDGE0_RUNTIME_CATALOG RINZLER_API_ONLY RINZLER_HOST_QA RINZLER_USER_CODE_ENABLED].to_h { |key| [key, ENV[key]] }
begin
  ENV['JUDGE0_RUNTIME_CATALOG'] = 'academy'
  %w[RINZLER_API_ONLY RINZLER_HOST_QA RINZLER_USER_CODE_ENABLED].each { |key| ENV.delete(key) }
  session.post('/submissions?base64_encoded=true', headers: headers, params: {}, as: :json)
  expect_status(session, 503, 'Academy user-code admission defaults off')
  ENV['RINZLER_USER_CODE_ENABLED'] = '1'
  session.post('/submissions?base64_encoded=true', headers: headers, params: {}, as: :json)
  expect_status(session, 422, 'Academy explicit opt-in still validates submission')
  ENV['RINZLER_API_ONLY'] = '1'
  session.post('/submissions?base64_encoded=true', headers: headers, params: {}, as: :json)
  expect_status(session, 503, 'API-only mode overrides user-code opt-in')
ensure
  policy_env.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
end
