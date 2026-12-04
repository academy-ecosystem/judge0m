require "base64"
require_relative "../../lib/academy/submission_queue"
require_relative "../../lib/academy/grid_fixed_admission"

class SubmissionsController < ApplicationController
  before_action :reject_api_only_writes, only: [:create, :batch_create, :destroy]
  before_action :authorize_request, only: [:index, :destroy]
  before_action :check_maintenance, only: [:create, :destroy]
  before_action :check_wait, only: [:create] # Wait in batch_create is not allowed
  before_action :check_batched_submissions, only: [:batch_create, :batch_show]
  before_action :check_queue_size, only: [:create, :batch_create]
  before_action :check_requested_fields, except: [:batch_create] # Fields are ignored in batch_create
  before_action :set_base64_encoded

  def index
    page = params[:page].try(:to_i) || 1
    per_page = params[:per_page].try(:to_i) || Submission.per_page

    if page <= 0
      render json: { error: "invalid page: #{page}" }, status: :bad_request
      return
    elsif per_page < 0
      render json: { error: "invalid per_page: #{per_page}" }, status: :bad_request
      return
    end

    submissions = Submission.paginate(page: page, per_page: per_page)
    serializable_submissions = ActiveModelSerializers::SerializableResource.new(
      submissions, { each_serializer: SubmissionSerializer, base64_encoded: @base64_encoded, fields: @requested_fields }
    )

    render json: {
      submissions: serializable_submissions.as_json,
      meta: pagination_dict(submissions)
    }
  rescue Encoding::UndefinedConversionError => e
    render json: {
      error: "some attributes for one or more submissions cannot be converted to UTF-8, use base64_encoded=true query parameter"
    }, status: :bad_request
  end

  def destroy
    if !Config::ENABLE_SUBMISSION_DELETE
      render json: { error: "delete not allowed" }, status: :bad_request
      return
    end

    submission = Submission.find_by!(token: params[:token])
    if submission.status == Status.queue || submission.status == Status.process
      render json: {
        error: "submission cannot be deleted because its status is #{submission.status.id} (#{submission.status.name})"
      }, status: :bad_request
      return
    end

    submission.delete

    # Forcing base64_encoded=true because it guarantees user will get requested data after delete.
    render json: submission, base64_encoded: true, fields: @requested_fields
  end

  def show
    token = params[:token]
    submission = if academy_queue?
      Submission.find_by!(token: token)
    else
      Rails.cache.fetch("#{token}", expires_in: Config::SUBMISSION_CACHE_DURATION, race_condition_ttl: 0.1*Config::SUBMISSION_CACHE_DURATION) { Submission.find_by!(token: token) }
    end
    render json: submission, base64_encoded: @base64_encoded, fields: @requested_fields
  rescue Encoding::UndefinedConversionError
    render_conversion_error(:bad_request)
  end

  def batch_show
    tokens = (request.headers[:tokens] || params[:tokens]).to_s.strip.split(",")

    if tokens.length > Config::MAX_SUBMISSION_BATCH_SIZE
      render json: {
        error: "number of submissions in a batch should be less than or equal to #{Config::MAX_SUBMISSION_BATCH_SIZE}"
      }, status: :bad_request
      return
    elsif tokens.length == 0
      render json: {
        error: "there should be at least one submission in a batch"
      }, status: :bad_request
      return
    end

    existing_submissions = Hash[Submission.where(token: tokens).collect{ |s| [s.token, s] }]

    submissions = []
    tokens.each do |token|
      if existing_submissions.has_key?(token)
        serialized_submission  = ActiveModelSerializers::SerializableResource.new(
          existing_submissions[token], { serializer: SubmissionSerializer, base64_encoded: @base64_encoded, fields: @requested_fields }
        )
        submissions << serialized_submission.as_json
      else
        submissions << nil
      end
    end

    render json: { submissions: submissions }
  rescue Encoding::UndefinedConversionError => e
    render json: {
      error: "some attributes for one or more submissions cannot be converted to UTF-8, use base64_encoded=true query parameter"
    }, status: :bad_request
  end

  rescue_from Academy::SubmissionQueue::Full do
    render json: { error: "queue is full" }, status: :service_unavailable
  end

  def create
    if host_qa_enabled? || Academy::GridFixedAdmission.enabled?
      submission = host_qa_submission
      return render json: { error: "Only reviewed QA fixtures are allowed" }, status: :unprocessable_entity unless submission
    else
      submission = Submission.new(submission_params(params))
    end

    saved = academy_queue? ? Academy::SubmissionQueue.admit([submission], limit: host_qa_enabled? ? 4 : Config::MAX_QUEUE_SIZE).first : submission.save
    if saved
      IsolateRunner.perform_later(submission) unless academy_queue?
      render json: submission, status: :created, fields: [:token]
    else
      render json: submission.errors, status: :unprocessable_entity
    end
  end

  # Batch Create does not support sync (wait=true) mode.
  def batch_create
    number_of_submissions = params[:submissions].try(:size).to_i

    if number_of_submissions > Config::MAX_SUBMISSION_BATCH_SIZE
      render json: {
        error: "number of submissions in a batch should be less than or equal to #{Config::MAX_SUBMISSION_BATCH_SIZE}"
      }, status: :bad_request
      return
    elsif number_of_submissions == 0
      render json: {
        error: "there should be at least one submission in a batch"
      }, status: :bad_request
      return
    end

    submissions = params[:submissions].each.collect{ |p| Submission.new(submission_params(p)) }

    response = []
    has_valid_submission = false

    saved = Academy::SubmissionQueue.admit(submissions, limit: Config::MAX_QUEUE_SIZE) if academy_queue?
    submissions.each_with_index do |submission, index|
      if academy_queue? ? saved[index] : submission.save
        IsolateRunner.perform_later(submission) unless academy_queue?
        response << { token: submission.token }
        has_valid_submission = true
      else
        response << submission.errors
      end
    end

    render json: response, status: has_valid_submission ? :created : :unprocessable_entity
  end

  private

  def host_qa_enabled?
    ENV["RINZLER_API_ONLY"] == "1" && ENV["RINZLER_HOST_QA"] == "1" && academy_queue? && ENV["POSTGRES_DB"] == "rinzler_qa"
  end

  def host_qa_submission
    return unless @base64_encoded
    ids = ENV["RINZLER_HOST_QA_JAVA"] == "1" ? (ENV["RINZLER_HOST_QA_CPP"] == "1" ? [1401,1501,1502,1601,1602,1603,1701,1702,1703] : [1401,1501,1502]) : [1401]
    ids = Academy::GridFixedAdmission::IDS if Academy::GridFixedAdmission.enabled?
    id = ids.find { |value| value.to_s == params[:language_id].to_s }
    return unless id && params[:source_code].is_a?(String) && params[:stdin].is_a?(String)
    return if params[:source_code].bytesize > 1024 || params[:stdin].bytesize > 64
    profile = JSON.parse(File.read(Rails.root.join("config/academy/host_qa_fixtures.json"))).find { |p| p.fetch("id") == id }
    return unless profile && Base64.strict_decode64(params[:source_code]) == profile.fetch("source")
    input = Base64.strict_decode64(params[:stdin])
    pair = profile.fetch("cases").find { |p| p.fetch("input") == input }
    return unless pair
    # Native Isolate uses a shell launcher as well as the runtime. The old
    # host QA Python single-process budget is not the native worker budget.
    if Academy::GridFixedAdmission.enabled?
      return Submission.new(language_id: id, source_code: profile.fetch("source"), stdin: input,
        expected_output: pair.fetch("output"), number_of_runs: 1,
        cpu_time_limit: 3, wall_time_limit: 8, memory_limit: 393216,
        max_processes_and_or_threads: 48, max_file_size: 2048, enable_network: false)
    end
    compiled = id != 1401
    Submission.new(language_id: id, source_code: profile.fetch("source"), stdin: input, expected_output: pair.fetch("output"),
      number_of_runs: 1, cpu_time_limit: compiled ? 8 : 2, wall_time_limit: compiled ? 15 : 5,
      memory_limit: compiled ? 393216 : 131072, stack_limit: 8192,
      max_processes_and_or_threads: compiled ? 48 : 1, max_file_size: compiled ? 2048 : 128, enable_network: false)
  rescue ArgumentError
    nil
  end

  def reject_api_only_writes
    if ENV["RINZLER_GRID_FIXED"] == "1"
      return if action_name == "create" && Academy::GridFixedAdmission.enabled?
      return render json: { error: "Grid fixed mode: operation disabled" }, status: :service_unavailable
    end
    return if action_name == "create" && host_qa_enabled?
    if ENV["RINZLER_API_ONLY"] == "1" || ENV["RINZLER_HOST_QA"] == "1"
      render json: { error: "API-only QA: execution disabled" }, status: :service_unavailable
    elsif %w[create batch_create].include?(action_name) && academy_queue? && ENV["RINZLER_USER_CODE_ENABLED"] != "1"
      # An Academy deployment must deliberately opt in after its worker and
      # isolation configuration have been reviewed. This flag is not an
      # isolation guarantee and does not change legacy or Host QA behavior.
      render json: { error: "Academy user-code execution is disabled" }, status: :service_unavailable
    end
  end

  def submission_params(params)
    submission_params = params.permit(
      :source_code,
      :language_id,
      :compiler_options,
      :command_line_arguments,
      :number_of_runs,
      :stdin,
      :expected_output,
      :cpu_time_limit,
      :cpu_extra_time,
      :wall_time_limit,
      :memory_limit,
      :stack_limit,
      :max_processes_and_or_threads,
      :enable_per_process_and_thread_time_limit,
      :enable_per_process_and_thread_memory_limit,
      :max_file_size,
      :redirect_stderr_to_stdout,
      :callback_url,
      :additional_files,
      :enable_network
    )

    submission_params[:additional_files] = Base64Service.decode(submission_params[:additional_files])

    if @base64_encoded
      submission_params[:source_code] = Base64Service.decode(submission_params[:source_code])
      submission_params[:stdin] = Base64Service.decode(submission_params[:stdin])
      submission_params[:expected_output] = Base64Service.decode(submission_params[:expected_output])
    end

    submission_params
  end

  def check_wait
    @wait = params[:wait] == "true"
    if @wait
      render json: { error: "wait not allowed" }, status: :bad_request
    end
  end

  def check_batched_submissions
    unless Config::ENABLE_BATCHED_SUBMISSIONS
      render json: { error: "batched submissions are not allowed" }, status: :bad_request
    end
  end

  def academy_queue?
    ENV.fetch("JUDGE0_RUNTIME_CATALOG", "legacy") == "academy"
  end

  def check_queue_size
    return if academy_queue?
    number_of_submissions = params[:submissions].try(:size).presence || 1
    if Resque.size(ENV["JUDGE0_VERSION"]) + number_of_submissions > Config::MAX_QUEUE_SIZE
      render json: { error: "queue is full" }, status: :service_unavailable
    end
  end

  def check_requested_fields
    fields_service = Fields::Submission.new(params[:fields])
    render json: { error: "invalid fields: [#{fields_service.invalid_fields.join(", ")}]" }, status: :bad_request if fields_service.has_invalid_fields?
    @requested_fields = fields_service.requested_fields
  end

  def set_base64_encoded
    if Config::DISABLE_IMPLICIT_BASE64_ENCODING
      @base64_encoded = params[:base64_encoded] == "true"
    else
      @base64_encoded = params[:base64_encoded] != "false"
    end
  end

  def render_conversion_error(status, token = nil)
    response_json = {
      error: "some attributes for this submission cannot be converted to UTF-8, use base64_encoded=true query parameter",
    }
    response_json[:token] = token if token

    render json: response_json, status: status
  end
end
