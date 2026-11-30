require_relative 'languages/archived'
require_relative 'languages/active'

ActiveRecord::Base.transaction do
  @languages.each do |language|
    row = Language.unscoped.find_or_initialize_by(id: language[:id])
    row.update!(
      name: language[:name],
      is_archived: language[:is_archived],
      source_file: language[:source_file],
      compile_cmd: language[:compile_cmd],
      run_cmd: language[:run_cmd],
    )
  end
end
