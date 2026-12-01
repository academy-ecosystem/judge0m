# frozen_string_literal: true

module Academy
  # The Academy queue uses PostgreSQL as the durable source of truth.
  # All admissions must pass through this transaction on the primary DB.
  module SubmissionQueue
    class Full < StandardError; end
    ADMISSION_LOCK = 7_430_822_001
    PENDING = 1
    RUNNING = 2
    module_function

    def admit(submissions, limit:, model: Submission)
      raise ArgumentError, "invalid queue capacity" unless limit.is_a?(Integer) && limit.positive?
      raise ArgumentError, "empty batch" if submissions.empty?
      model.transaction do
        model.connection.execute("SELECT pg_advisory_xact_lock(#{ADMISSION_LOCK})")
        outstanding = model.unscoped.where(status_id: [PENDING, RUNNING]).count
        raise Full, "queue is full" if outstanding + submissions.size > limit
        submissions.map do |submission|
          submission.queued_at = Time.current
          submission.save
        end
      end
    end

    # Atomic transition, with a row lock. Duplicate delivery is harmless.
    def claim(id, model: Submission)
      model.transaction do
        row = model.unscoped.where(id: id, status_id: PENDING).lock("FOR UPDATE SKIP LOCKED").first
        if row
          raise "worker claim failed" unless row.update_columns(status_id: RUNNING, started_at: Time.current, execution_host: ENV["HOSTNAME"], updated_at: Time.current)
        end
        row
      end
    end

    def next_id(model: Submission)
      model.unscoped.where(status_id: PENDING).order(:queued_at, :id).pick(:id)
    end
  end
end
