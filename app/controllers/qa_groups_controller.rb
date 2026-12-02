# frozen_string_literal: true

require_relative '../../lib/academy/qa_group'
require_relative '../../lib/academy/submission_queue'

# This version deliberately accepts only a language ID and runs reviewed fixtures.
class QaGroupsController < ApplicationController
  wrap_parameters false
  before_action :require_group_mode
  before_action :check_maintenance, only: [:create]

  rescue_from Academy::SubmissionQueue::Full do
    render json: { error: 'queue is full' }, status: :service_unavailable
  end

  def capabilities
    render json: { mode: 'fixed-pair-v1', language_ids: Academy::QaGroup::COMPILED_IDS & Language.pluck(:id) }
  end

  def create
    allowed = %w[controller action language_id format]
    return render json: { error: 'only language_id is accepted' }, status: :unprocessable_entity if (params.keys - allowed).any?
    raw = params[:language_id]
    id = Academy::QaGroup::COMPILED_IDS.find { |value| raw.to_s == value.to_s }
    return render json: { error: 'unsupported profile' }, status: :unprocessable_entity unless id

    profile = JSON.parse(File.read(Rails.root.join('config/academy/host_qa_fixtures.json'))).find { |p| p.fetch('id') == id }
    raise 'missing reviewed profile' unless profile
    marker = Academy::QaGroup::MARKER
    row = Submission.new(language_id: id, source_code: profile.fetch('source'), stdin: marker,
      expected_output: marker, number_of_runs: 1, cpu_time_limit: 8, wall_time_limit: 15,
      memory_limit: 393216, stack_limit: 8192, max_processes_and_or_threads: 48,
      max_file_size: 2048, enable_network: false)
    if Academy::SubmissionQueue.admit([row], limit: 4).first
      render json: { token: row.token, status: 'queued' }, status: :created
    else
      render json: { error: 'profile unavailable', details: row.errors }, status: :unprocessable_entity
    end
  end

  def show
    row = Submission.unscoped.find_by!(token: params[:token])
    return head :not_found unless Academy::QaGroup.group?(row)
    body = { token: row.token, language_id: row.language_id, status_id: row.status_id }
    body[:result] = JSON.parse(row.stdout) if row.status_id == 3
    body[:error] = 'controlled QA execution failed' if row.status_id == 13
    render json: body
  end

  private

  def require_group_mode
    head :not_found unless Academy::QaGroup.enabled?
  end
end
