# Read-only startup gate, executed through rails runner.
require_relative "../../lib/academy/runtime_catalog"
catalog = Academy::RuntimeCatalog
profiles = catalog.load_profiles
enabled = catalog.enabled_ids(profiles, mode: ENV.fetch("JUDGE0_RUNTIME_CATALOG"), selection: ENV.fetch("JUDGE0_ENABLED_LANGUAGE_IDS"))
expected = profiles.select { |profile| enabled.include?(profile.fetch("id")) }
rows = Language.all.to_a
abort "Active runtime registry differs from configured profiles; review and run db:seed." unless rows.map(&:id).sort == enabled.sort
expected.each do |profile|
  row = rows.find { |language| language.id == profile.fetch("id") }
  abort "Runtime profile differs from reviewed catalog: #{profile.fetch('id')}" unless
    row.name == profile.fetch("name") &&
    row.source_file == profile.fetch("source_file") &&
    row.compile_cmd == profile.fetch("compile_cmd") &&
    row.run_cmd == profile.fetch("run_cmd")
end
puts "PASS: active runtime registry matches reviewed profiles"
