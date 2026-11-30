require_relative '../lib/academy/runtime_catalog'

@languages = []
load File.join(__dir__, 'languages', 'archived.rb')
load File.join(__dir__, 'languages', 'active.rb')

catalog = Academy::RuntimeCatalog
profiles = catalog.load_profiles
mode = ENV.fetch("JUDGE0_RUNTIME_CATALOG", "legacy")
enabled = catalog.enabled_ids(profiles, mode: mode, selection: ENV["JUDGE0_ENABLED_LANGUAGE_IDS"])
academy_rows = catalog.seed_rows(profiles, enabled)
raise "Academy profile ID collides with upstream" unless (@languages.map { |row| row.fetch(:id) } & academy_rows.map { |row| row.fetch(:id) }).empty?

ActiveRecord::Base.transaction do
  academy_rows.each do |language|
    existing = Language.unscoped.find_by(id: language.fetch(:id))
    raise "Academy profile ID already assigned: #{language.fetch(:id)}" if existing && existing.name != language.fetch(:name)
  end

  (@languages + academy_rows).each do |language|
    row = Language.unscoped.find_or_initialize_by(id: language[:id])
    row.update!(
      name: language[:name],
      is_archived: mode == "academy" ? !enabled.include?(language[:id]) : language[:is_archived],
      source_file: language[:source_file],
      compile_cmd: language[:compile_cmd],
      run_cmd: language[:run_cmd],
    )
  end
  # Preserve historical records and foreign keys. Only approved profiles
  # may accept new submissions in Academy mode.
  Language.unscoped.where.not(id: enabled).update_all(is_archived: true) if mode == "academy"
end
