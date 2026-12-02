# frozen_string_literal: true
require "minitest/autorun"
require_relative "../../lib/academy/submission_queue"

# Pure Ruby contract tests with an in-memory adapter double.
# PostgreSQL locking semantics are covered separately by backend_contract.rb.
class Time
  def self.current = now
end unless Time.respond_to?(:current)

class SubmissionQueueTest < Minitest::Test
  QueueModule = Academy::SubmissionQueue

  class Row
    attr_accessor :id, :status_id, :queued_at, :started_at, :execution_host, :updated_at
    def initialize(model, valid: true)
      @model = model
      @valid = valid
      @status_id = 1
    end
    def save
      return false unless @valid
      @id = @model.rows.length + 1
      @model.rows << self
      true
    end
    def update_columns(**fields)
      fields.each { |key, value| public_send("#{key}=", value) }
      true
    end
  end

  class Relation
    def initialize(rows)
      @rows = rows
    end
    def where(**conditions)
      Relation.new(@rows.select do |row|
        conditions.all? { |key, values| Array(values).include?(row.public_send(key)) }
      end)
    end
    def count = @rows.size
    def lock(sql)
      raise "row lock missing" unless sql == "FOR UPDATE SKIP LOCKED"
      self
    end
    def first = @rows.first
    def order(*keys) = Relation.new(@rows.sort_by { |row| keys.map { |key| row.public_send(key) } })
    def pick(key) = @rows.first&.public_send(key)
  end

  class Model
    attr_reader :rows, :statements
    def initialize
      @rows = []
      @statements = []
      @in_transaction = false
    end
    def transaction
      @in_transaction = true
      yield
    ensure
      @in_transaction = false
    end
    def connection = self
    def execute(sql)
      raise "lock outside transaction" unless @in_transaction
      @statements << sql
    end
    def unscoped = Relation.new(@rows)
  end

  def setup
    @model = Model.new
  end

  def row(valid: true) = Row.new(@model, valid: valid)
  def admit(rows, limit: 2) = QueueModule.admit(rows, limit: limit, model: @model)
  def claim(id) = QueueModule.claim(id, model: @model)

  def test_admit_and_record_timestamp
    a = row
    assert_equal [true], admit([a])
    assert a.queued_at
    assert_match(/pg_advisory_xact_lock/, @model.statements.first)
  end

  def test_queue_capacity_includes_running
    a = row
    assert_equal [true], admit([a], limit: 1)
    assert claim(a.id)
    assert_raises(QueueModule::Full) { admit([row], limit: 1) }
    a.status_id = 3
    assert_equal [true], admit([row], limit: 1)
  end

  def test_batch_full_does_not_save_partial_rows
    assert_raises(QueueModule::Full) { admit([row, row, row]) }
    assert_empty @model.rows
  end

  def test_invalid_submission_keeps_per_item_result
    assert_equal [true, false], admit([row, row(valid: false)])
    assert_equal 1, @model.rows.size
  end

  def test_claim_once_and_fifo
    a, b = row, row
    admit([a, b])
    assert_equal a.id, QueueModule.next_id(model: @model)
    assert_equal 2, claim(a.id).status_id
    assert a.started_at
    assert_nil claim(a.id)
    assert_equal b.id, QueueModule.next_id(model: @model)
  end

  def test_invalid_arguments_rejected
    assert_raises(ArgumentError) { admit([]) }
    assert_raises(ArgumentError) { admit([row], limit: 0) }
  end
end
