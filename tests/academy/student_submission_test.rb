# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/academy/student_submission"

class StudentSubmissionTest < Minitest::Test
  Parser = Academy::StudentSubmission
  def body(source = "print(42)\n", input = "")
    {"language_id" => 1401, "source_code" => Base64.strict_encode64(source),
     "stdin" => Base64.strict_encode64(input)}
  end
  def parse(value, ids = Parser::PROFILES)
    Parser.parse(value, active_ids: ids)
  end
  def test_strict_json
    assert_equal "print(42)\n", Parser.parse_json(JSON.generate(body), active_ids: Parser::PROFILES)[:source_code]
    [
      '{"language_id":1401,"language_id":1501,"source_code":"eA=="}',
      '{"language_id":1401,"source_code":"eA==","source_code":"eQ=="}',
      '{"language_id":1401,"source_code":"eA==","stdin":"","stdin":""}',
      '{"language_id":1401,"source_code":"eA==","\\u0073tdin":"","stdin":""}',
      '{"language_id":1401,',
      '[]'
    ].each do |raw|
      assert_raises(Parser::Invalid) { Parser.parse_json(raw, active_ids: Parser::PROFILES) }
    end
  end
  def test_all_profiles
    Parser::PROFILES.each do |id|
      result = parse(body.merge("language_id" => id))
      assert_equal id, result[:language_id]
      assert_equal false, result[:enable_network]
      assert_equal 1, result[:number_of_runs]
      assert_equal 48, result[:max_processes_and_or_threads]
      assert_equal 393216, result[:memory_limit]
    end
  end
  def test_preserves_unicode_and_input
    result = parse(body("print('Привет')\n", "42\r\n"))
    assert_equal "print('Привет')\n", result[:source_code]
    assert_equal "42\r\n", result[:stdin]
    assert_equal "", parse(body.reject { |k, _| k == "stdin" })[:stdin]
  end
  def test_limits
    limit = Parser::SOURCE_LIMIT
    assert_equal limit, parse(body("x" * limit, "a" * limit))[:source_code].bytesize
    assert_raises(Parser::Invalid) { parse(body("x" * (limit + 1))) }
    assert_raises(Parser::Invalid) { parse(body("x", "a" * (Parser::STDIN_LIMIT + 1))) }
  end
  def test_invalid_input
    [nil, [], {}, body(""), body(" \n"), body("\0"), body("\xff".b),
     body.merge("source_code" => "!"), body.merge("source_code" => ["eA=="]),
     body.merge("stdin" => nil), body.merge("language_id" => "1401"),
     body.merge("language_id" => 99999)].each do |value|
      assert_raises(Parser::Invalid) { parse(value) }
    end
    assert_raises(Parser::Invalid) { parse(body, [1501]) }
  end
  def test_rejects_all_client_controlled_execution_options
    %w[enable_network callback_url additional_files compiler_options command_line_arguments
       memory_limit cpu_time_limit wall_time_limit max_processes_and_or_threads
       max_file_size number_of_runs expected_output redirect_stderr_to_stdout
       enable_per_process_and_thread_time_limit enable_per_process_and_thread_memory_limit].each do |key|
      assert_raises(Parser::Invalid) { parse(body.merge(key => false)) }
    end
  end
end
