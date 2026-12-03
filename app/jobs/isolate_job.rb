require_relative "../../lib/academy/sandbox_slots"
require_relative "../../lib/academy/runtime_catalog"
require_relative "../../lib/academy/submission_queue"
require_relative "../../lib/academy/sandbox_files"
require_relative "../../lib/academy/bounded_output"
require_relative "../../lib/academy/sandbox_layout"
require "tmpdir"
require "fileutils"

class IsolateJob < ApplicationJob
  queue_as ENV["JUDGE0_VERSION"].to_sym

  STDIN_FILE_NAME = "stdin.txt"
  STDOUT_FILE_NAME = "stdout.txt"
  STDERR_FILE_NAME = "stderr.txt"
  METADATA_FILE_NAME = "metadata.txt"
  ADDITIONAL_FILES_ARCHIVE_FILE_NAME = "additional_files.zip"

  attr_reader :submission, :cgroups,
              :box_id, :workdir, :boxdir, :tmpdir,
              :source_file, :stdin_file, :stdout_file,
              :stderr_file, :metadata_file, :additional_files_archive_file

  def perform(submission_id)
    @submission = nil
    @slot = nil
    @sandbox_initialized = false
    if ENV.fetch("JUDGE0_RUNTIME_CATALOG", "legacy") == "academy"
      @submission = Academy::SubmissionQueue.claim(submission_id)
      return unless submission
    else
      @submission = Submission.find(submission_id)
      submission.update!(status: Status.process, started_at: DateTime.now, execution_host: ENV["HOSTNAME"])
    end

    if submission.enable_per_process_and_thread_time_limit || submission.enable_per_process_and_thread_memory_limit
      raise "Per-process resource limits are not supported by the cgroups v2 worker."
    end

    if ENV.fetch("JUDGE0_RUNTIME_CATALOG", "legacy") == "academy"
      profiles = Academy::RuntimeCatalog.load_profiles
      enabled = Academy::RuntimeCatalog.enabled_ids(profiles, mode: "academy", selection: ENV["JUDGE0_ENABLED_LANGUAGE_IDS"])
      profile = profiles.find { |entry| entry.fetch("id") == submission.language_id }
      language = submission.language
      unless enabled.include?(submission.language_id) && profile && language && !language.is_archived &&
             language.run_cmd == profile.fetch("run_cmd") && language.compile_cmd == profile.fetch("compile_cmd") &&
             language.source_file == profile.fetch("source_file")
        raise "Submission runtime is not enabled or does not match the reviewed catalog."
      end
      if submission.compiler_options.present? || submission.command_line_arguments.present? ||
         submission.additional_files.present? || submission.callback_url.present? || submission.enable_network
        raise "Optional execution capabilities are disabled in Academy mode."
      end
      Academy::RuntimeCatalog.resource_requirements(profile).each do |attribute, minimum|
        value = submission.public_send(attribute)
        raise "Submission resources below runtime minimum." unless value && value >= minimum
      end
    end

    @slot = Academy::SandboxSlots.acquire
    time = []
    memory = []

    submission.number_of_runs.times do
      initialize_workdir
      if compile == :failure
        cleanup
        return
      end
      run
      verify

      time << submission.time
      memory << submission.memory

      cleanup
      break if submission.status != Status.ac
    end

    submission.time = time.inject(&:+).to_f / time.size
    submission.memory = memory.inject(&:+).to_f / memory.size
    submission.save!

  rescue StandardError => e
    raise unless submission
    Rails.logger.error("Rinzler execution failure for submission #{submission.id}: #{e.class}")
    begin
      cleanup(false)
    ensure
      submission.update_columns(message: "Execution infrastructure error", status_id: 13, finished_at: Time.current, updated_at: Time.current)
    end
  ensure
    begin
      @slot&.release
    ensure
      call_callback
    end
  end

  private

  def initialize_workdir
    @box_id = @slot.id
    @cgroups = "--cg"
    @slot.mark_dirty!
    @sandbox_initialized = false
    if academy_mode?
      expected_box = Academy::SandboxLayout.expected_box(ENV.fetch("JUDGE0_BOX_ROOT"), box_id)
      raise "Existing sandbox requires operator review." if File.exist?(expected_box) || File.symlink?(expected_box)
      # Isolate creates the box parent as root. The child-only umask makes the
      # parent traversable; Isolate creates box/ mode 0700 owned by this worker.
      init_output = IO.popen(["/bin/sh", "-c", 'umask 022; exec isolate --cg -b "$1" --init', "sh", box_id.to_s], &:read)
    else
      init_output = `isolate #{cgroups} -b #{box_id} --init`
    end
    init_status = $?
    raise "Sandbox #{box_id} initialization failed." unless init_status.success?

    candidate = init_output.chomp
    # Isolate returns the absolute path of the allocated box. Never pass an
    # empty or malformed path to privileged filesystem operations.
    unless candidate.match?(%r{\A/[a-zA-Z0-9_./-]+\z}) &&
           File.expand_path(candidate) == candidate &&
           File.basename(candidate) == box_id.to_s &&
           (!academy_mode? || candidate == expected_box) &&
           File.directory?(File.join(candidate, "box"))
      raise "Sandbox #{box_id} returned an invalid work directory."
    end
    @workdir = candidate
    @boxdir = workdir + "/box"
    @sandbox_initialized = true
    @tmpdir = academy_mode? ? Dir.mktmpdir("rinzler-job-", "/tmp") : workdir + "/tmp"
    @source_file = boxdir + "/" + submission.language.source_file.to_s
    control_dir = academy_mode? ? tmpdir : workdir
    @stdin_file = control_dir + "/" + STDIN_FILE_NAME
    @stdout_file = control_dir + "/" + STDOUT_FILE_NAME
    @stderr_file = control_dir + "/" + STDERR_FILE_NAME
    @metadata_file = control_dir + "/" + METADATA_FILE_NAME
    @additional_files_archive_file = boxdir + "/" + ADDITIONAL_FILES_ARCHIVE_FILE_NAME

    [stdin_file, stdout_file, stderr_file, metadata_file].each do |f|
      initialize_file(f)
    end

    unless submission.is_project
      File.open(source_file, "wb") { |f| f.write(submission.source_code) }
      File.chmod(0o644, source_file) if academy_mode?
    end
    File.open(stdin_file, "wb") { |f| f.write(submission.stdin.to_s) }

    extract_archive
  end

  def academy_mode?
    ENV.fetch("JUDGE0_RUNTIME_CATALOG", "legacy") == "academy"
  end

  def sandbox_etc_mount
    return "-d /etc:noexec" unless academy_mode?
    Academy::SandboxLayout.java_etc_option(submission.language_id)
  end

  def initialize_file(file)
    if academy_mode?
      Academy::SandboxFiles.create(file)
    else
      `sudo touch #{file} && sudo chown $(whoami): #{file}`
    end
  end

  def extract_archive
    return unless submission.additional_files?

    File.open(additional_files_archive_file, "wb") { |f| f.write(submission.additional_files) }

    command = "isolate #{cgroups} \
    -s \
    -b #{box_id} \
    --stderr-to-stdout \
    -t 2 \
    -x 1 \
    -w 4 \
    -k #{Config::MAX_STACK_LIMIT} \
    -p#{Config::MAX_MAX_PROCESSES_AND_OR_THREADS} \
    --cg-mem=#{Config::MAX_MEMORY_LIMIT} \
    -f #{Config::MAX_EXTRACT_SIZE} \
    --run \
    -- /usr/bin/unzip -n -qq #{ADDITIONAL_FILES_ARCHIVE_FILE_NAME} \
    "

    puts "[#{DateTime.now}] Extracting archive for submission #{submission.id}:"
    puts command.gsub(/\s+/, " ")
    puts

    `#{command}`
    raise "Sandbox archive extraction failed." unless $?.success?

    File.delete(additional_files_archive_file)
  end

  def compile
    unless submission.is_project
      return :success unless submission.language.compile_cmd
    end

    compile_script = boxdir + "/" + "compile.sh"

    acceptable_project_compile_scripts = [compile_script, boxdir + "/" + "compile"]
    if submission.is_project
      compile_file_exists = false
      acceptable_project_compile_scripts.each do |f|
        if File.file?(f)
          compile_script = f
          compile_file_exists = true
          break
        end
      end

      unless compile_file_exists
        return :success # If compile script does not exist then this project does not need to be compiled.
      end
    else
      # gsub can be skipped if compile script is used, but is kept for additional security.
      compiler_options = submission.compiler_options.to_s.strip.encode("UTF-8", invalid: :replace).gsub(/[$&;<>|`]/, "")
      File.open(compile_script, "w") { |f| f.write("#{submission.language.compile_cmd % compiler_options}") }
      File.chmod(0o644, compile_script) if academy_mode?
    end

    compile_output_file = (academy_mode? ? tmpdir : workdir) + "/" + "compile_output.txt"
    initialize_file(compile_output_file)

    command = "isolate #{cgroups} \
    -s \
    -b #{box_id} \
    -M #{metadata_file} \
    --stderr-to-stdout \
    -i /dev/null \
    -t #{Config::MAX_CPU_TIME_LIMIT} \
    -x 0 \
    -w #{Config::MAX_WALL_TIME_LIMIT} \
    -k #{Config::MAX_STACK_LIMIT} \
    -p#{Config::MAX_MAX_PROCESSES_AND_OR_THREADS} \
    --cg-mem=#{Config::MAX_MEMORY_LIMIT} \
    -f #{Config::MAX_MAX_FILE_SIZE} \
    -E HOME=/tmp \
    -E PATH=\"/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\" \
    -E LANG -E LANGUAGE -E LC_ALL -E JUDGE0_HOMEPAGE -E JUDGE0_SOURCE_CODE -E JUDGE0_MAINTAINER -E JUDGE0_VERSION \
    #{sandbox_etc_mount} \
    --run \
    -- /bin/bash $(basename #{compile_script}) \
    "

    puts "[#{DateTime.now}] Compiling submission #{submission.id}:"
    puts command.gsub(/\s+/, " ")
    puts

    overflow = false
    if academy_mode?
      process_status, overflow = Academy::BoundedOutput.capture(command, stdin: "/dev/null",
        stdout: compile_output_file, stderr: nil, bytes: Academy::BoundedOutput.limit(Config::MAX_MAX_FILE_SIZE))
    else
      `#{command} > #{compile_output_file}`
      process_status = $?
    end

    compile_output = academy_mode? ? File.binread(compile_output_file) : File.read(compile_output_file)
    compile_output = nil if compile_output.empty?
    submission.compile_output = compile_output

    metadata = get_metadata
    validate_isolate_result!(process_status, metadata)

    reset_metadata_file

    files_to_remove = [compile_output_file]
    files_to_remove << compile_script unless submission.is_project
    files_to_remove.each do |f|
      if academy_mode?
        Academy::SandboxFiles.remove(f)
      else
        `sudo rm -rf #{f}`
      end
    end

    return :success if process_status.success? && !overflow

    if overflow
      submission.compile_output = "Compiler output limit exceeded."
    elsif metadata[:status] == "TO"
      submission.compile_output = "Compilation time limit exceeded."
    end

    submission.finished_at = DateTime.now
    submission.time = nil
    submission.wall_time = nil
    submission.memory = nil
    submission.stdout = nil
    submission.stderr = nil
    submission.exit_code = nil
    submission.exit_signal = nil
    submission.message = nil
    submission.status = Status.ce
    submission.save

    return :failure
  end

  def run
    run_script = boxdir + "/" + "run.sh"

    acceptable_project_run_scripts = [run_script, boxdir + "/" + "run"]
    acceptable_project_run_scripts.each do |f|
      if File.file?(f)
        run_script = f
        break
      end
    end

    unless submission.is_project
      # gsub is mandatory!
      command_line_arguments = submission.command_line_arguments.to_s.strip.encode("UTF-8", invalid: :replace).gsub(/[$&;<>|`]/, "")
      File.open(run_script, "w") { |f| f.write("#{submission.language.run_cmd} #{command_line_arguments}")}
      File.chmod(0o644, run_script) if academy_mode?
    end

    command = "isolate #{cgroups} \
    -s \
    -b #{box_id} \
    -M #{metadata_file} \
    #{submission.redirect_stderr_to_stdout ? "--stderr-to-stdout" : ""} \
    #{submission.enable_network ? "--share-net" : ""} \
    -t #{submission.cpu_time_limit} \
    -x #{submission.cpu_extra_time} \
    -w #{submission.wall_time_limit} \
    -k #{submission.stack_limit} \
    -p#{submission.max_processes_and_or_threads} \
    --cg-mem=#{submission.memory_limit} \
    -f #{submission.max_file_size} \
    -E HOME=/tmp \
    -E PATH=\"/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\" \
    -E LANG -E LANGUAGE -E LC_ALL -E JUDGE0_HOMEPAGE -E JUDGE0_SOURCE_CODE -E JUDGE0_MAINTAINER -E JUDGE0_VERSION \
    #{sandbox_etc_mount} \
    --run \
    -- /bin/bash $(basename #{run_script}) \
    "

    puts "[#{DateTime.now}] Running submission #{submission.id}:"
    puts command.gsub(/\s+/, " ")
    puts

    @output_limit_exceeded = false
    if academy_mode?
      @run_status, @output_limit_exceeded = Academy::BoundedOutput.capture(command, stdin: stdin_file,
        stdout: stdout_file, stderr: stderr_file, bytes: Academy::BoundedOutput.limit(submission.max_file_size))
    else
      `#{command} < #{stdin_file} > #{stdout_file} 2> #{stderr_file}`
      @run_status = $?
    end

    unless submission.is_project
      academy_mode? ? Academy::SandboxFiles.remove(run_script) : `sudo rm #{run_script}`
    end
  end

  def verify
    submission.finished_at = DateTime.now

    metadata = get_metadata
    validate_isolate_result!(@run_status, metadata)

    program_stdout = academy_mode? ? File.binread(stdout_file) : File.read(stdout_file)
    program_stdout = nil if program_stdout.empty?

    program_stderr = academy_mode? ? File.binread(stderr_file) : File.read(stderr_file)
    program_stderr = nil if program_stderr.empty?

    submission.time = metadata[:time]
    submission.wall_time = metadata[:"time-wall"]
    submission.memory = metadata[:"cg-mem"]
    submission.stdout = program_stdout
    submission.stderr = program_stderr
    submission.exit_code = metadata[:exitcode].try(:to_i) || 0
    submission.exit_signal = metadata[:exitsig].try(:to_i)
    submission.message = metadata[:message]
    submission.status = determine_status(metadata[:status], submission.exit_signal)
    if academy_mode? && @output_limit_exceeded
      submission.status = Status.nzec
      submission.message = "Execution output limit exceeded"
    end

    # After adding support for compiler_options and command_line_arguments
    # status "Exec Format Error" will no longer occur because compile and run
    # is done inside a dynamically created bash script, thus isolate doesn't call
    # execve directily on submission.language.compile_cmd or submission.langauge.run_cmd.
    # Consequence of running compile and run through bash script is that when
    # target binary is not found then submission gets status "Runtime Error (NZEC)".
    #
    # I think this is for now O.K. behaviour, but I will leave this if block
    # here until I am 100% sure that "Exec Format Error" can be deprecated.
    if submission.status == Status.boxerr &&
       (
         submission.message.to_s.match(/^execve\(.+\): Exec format error$/) ||
         submission.message.to_s.match(/^execve\(.+\): No such file or directory$/) ||
         submission.message.to_s.match(/^execve\(.+\): Permission denied$/)
       )
       submission.status = Status.exeerr
    end
  end

  def cleanup(raise_exception = true)
    return unless @sandbox_initialized

    # Let Isolate own cleanup of the entire allocated sandbox.
    `isolate #{cgroups} -b #{box_id} --cleanup`
    cleanup_status = $?
    if cleanup_status.success? && !Dir.exist?(workdir)
      @sandbox_initialized = false
      if academy_mode? && @tmpdir && File.directory?(@tmpdir)
        FileUtils.remove_entry_secure(@tmpdir)
        @tmpdir = nil
      end
      @slot.mark_clean!
    elsif raise_exception
      raise "Cleanup of sandbox #{box_id} failed."
    end
  end

  def reset_metadata_file
    if academy_mode?
      Academy::SandboxFiles.clear(metadata_file)
    else
      `sudo rm -rf #{metadata_file}`
      initialize_file(metadata_file)
    end
  end

  def call_callback
    return if ENV.fetch("JUDGE0_RUNTIME_CATALOG", "legacy") == "academy"
    return unless submission && submission.callback_url.present?

    serialized_submission = ActiveModelSerializers::SerializableResource.new(
      submission,
      {
        serializer: SubmissionSerializer,
        base64_encoded: true,
        fields: SubmissionSerializer.default_fields
      }
    ).to_json

    Config::CALLBACKS_MAX_TRIES.times do
      begin
        response = HTTParty.put(
          submission.callback_url,
          body: serialized_submission,
          headers: {
            "Content-Type" => "application/json"
          },
          timeout: Config::CALLBACKS_TIMEOUT
        )
        break
      rescue Exception => e
      end
    end
  rescue Exception => e
  end

  def get_metadata
    metadata = File.read(metadata_file).split("\n").collect do |e|
      { e.split(":").first.to_sym => e.split(":")[1..-1].join(":") }
    end.reduce({}, :merge)
    return metadata
  end

  def validate_isolate_result!(process_status, metadata)
    unless process_status && [0, 1].include?(process_status.exitstatus) && metadata &&
           metadata[:time] && metadata[:"time-wall"] && metadata[:"cg-mem"] &&
           (process_status.success? ? metadata[:status].nil? : %w[RE SG TO].include?(metadata[:status]))
      raise "Sandbox execution failed or returned incomplete resource metadata."
    end
  end

  def determine_status(status, exit_signal)
    if status == "TO"
      return Status.tle
    elsif status == "SG"
      return Status.find_runtime_error_by_status_code(exit_signal)
    elsif status == "RE"
      return Status.nzec
    elsif status == "XX"
      return Status.boxerr
    elsif submission.expected_output.nil? || strip(submission.expected_output) == strip(submission.stdout)
      return Status.ac
    else
      return Status.wa
    end
  end

  def strip(text)
    return nil unless text
    text.split("\n").collect(&:rstrip).join("\n").rstrip
  rescue ArgumentError
    return text
  end
end
