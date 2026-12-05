# frozen_string_literal: true

require_relative "../../lib/academy/student_submission"
require_relative "../../lib/academy/submission_queue"
require_relative "../../lib/academy/execution_admission"

# Hosted acceptance and reviewed service admission have separate capabilities.
# Both modes retain the strict student payload and server-owned limits.
class ExecutionController < ApplicationController
  wrap_parameters false
  before_action :require_execution_mode
  before_action :check_maintenance, only: [:create]

  rescue_from Academy::SubmissionQueue::Full do
    render json: {error: "queue is full"}, status: :service_unavailable
  end
  rescue_from Academy::StudentSubmission::Invalid, JSON::ParserError do
    render json: {error: "invalid execution payload"}, status: :unprocessable_entity
  end

  def capabilities
    render json: {
      mode: @execution_mode,
      language_ids: active_ids,
      source_limit_bytes: Academy::StudentSubmission::SOURCE_LIMIT,
      stdin_limit_bytes: Academy::StudentSubmission::STDIN_LIMIT,
      result_encoding: "base64"
    }
  end

  def create
    return head :bad_request unless request.env["academy.execution.body_checked"] == true
    attributes = Academy::StudentSubmission.parse_json(request.raw_post, active_ids: active_ids)
    row = Submission.new(attributes)
    if Academy::SubmissionQueue.admit([row], limit: Config::MAX_QUEUE_SIZE).first
      render json: {token: row.token}, status: :created
    else
      render json: {error: "invalid submission"}, status: :unprocessable_entity
    end
  end

  private

  def active_ids
    (Academy::StudentSubmission::PROFILES & Language.pluck(:id)).sort
  end

  def require_execution_mode
    if Academy::ExecutionAdmission.installed_service_config?
      @execution_mode = "execution-v1"
      return
    end
    if Academy::ExecutionAdmission.service_config? && Academy::ExecutionAdmission.reviewed_target?
      @execution_mode = "execution-v1"
      return
    end
    required = {
      "RINZLER_EXECUTION_API" => "hosted-ci-v1",
      "RUNNER_ENVIRONMENT" => "github-hosted",
      "GITHUB_ACTIONS" => "true",
      "RINZLER_VM_TEST_ONLY" => "1",
      "RINZLER_USER_CODE_ENABLED" => "0",
      "JUDGE0_RUNTIME_CATALOG" => "academy",
      "POSTGRES_HOST" => "127.0.0.1",
      "POSTGRES_DB" => "rinzler_acceptance",
      "POSTGRES_USER" => "rinzler_acceptance",
      "PORT" => "2359"
    }
    allowed = required.all? { |key, value| ENV[key] == value } &&
      %w[RINZLER_API_ONLY RINZLER_HOST_QA RINZLER_HOST_QA_GROUPS RINZLER_GRID_FIXED].all? { |key| ENV.fetch(key, "0") == "0" }
    if allowed
      @execution_mode = "execution-v1-test"
    else
      head :not_found
    end
  end
end
