# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/academy/student_body_limit"

class StudentBodyLimitTest < Minitest::Test
  Guard = Academy::StudentBodyLimit
  def call(body, headers = {})
    seen = nil
    app = ->(env) { seen = env["rack.input"].read; [200, {}, ["ok"]] }
    env = {"PATH_INFO" => Guard::PATH, "REQUEST_METHOD" => "POST",
           "CONTENT_TYPE" => "application/json", "CONTENT_LENGTH" => body.bytesize.to_s,
           "rack.input" => StringIO.new(body), "QUERY_STRING" => ""}.merge(headers)
    status, _, _ = Guard.new(app).call(env)
    [status, seen]
  end
  def test_valid_body_preserved
    body = '{"source_code":"eA=="}'
    assert_equal [200, body], call(body)
  end
  def test_boundaries
    assert_equal 200, call("x" * Guard::LIMIT).first
    assert_equal [413, nil], call("x" * (Guard::LIMIT + 1))
    assert_equal [400, nil], call("abc", "CONTENT_LENGTH" => "2")
    assert_equal [400, nil], call("abc", "CONTENT_LENGTH" => "4")
  end
  def test_rejects_bad_headers
    assert_equal 411, call("x", "CONTENT_LENGTH" => "").first
    assert_equal 411, call("x", "CONTENT_LENGTH" => "-1").first
    assert_equal 415, call("x", "CONTENT_TYPE" => "text/plain").first
    assert_equal 400, call("x", "QUERY_STRING" => "wait=true").first
  end
  def test_canonical_path_required
    ["/", ".json", "/extra"].each do |suffix|
      assert_equal [404, nil], call("x", "PATH_INFO" => Guard::PATH + suffix)
    end
  end
  def test_validated_body_marked
    app = ->(env) { assert_equal true, env["academy.execution.body_checked"]; [200, {}, []] }
    body = "{}"
    env = {"PATH_INFO" => Guard::PATH, "REQUEST_METHOD" => "POST",
           "CONTENT_TYPE" => "application/json", "CONTENT_LENGTH" => body.bytesize.to_s,
           "rack.input" => StringIO.new(body), "QUERY_STRING" => ""}
    assert_equal 200, Guard.new(app).call(env).first
  end
  def test_other_routes_unchanged
    assert_equal [200, "x"], call("x", "PATH_INFO" => "/submissions", "CONTENT_TYPE" => "text/plain")
  end
end
