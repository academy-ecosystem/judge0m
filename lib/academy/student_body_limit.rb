# frozen_string_literal: true

require "json"
require "stringio"

module Academy
  # Scope the body budget to the versioned student endpoint before Rails parses
  # any parameters. Existing fixed and legacy endpoints remain unchanged.
  class StudentBodyLimit
    PATH = "/academy/v1/execution/submissions"
    LIMIT = 280_000

    def initialize(app)
      @app = app
    end

    def call(env)
      return @app.call(env) unless env["REQUEST_METHOD"] == "POST" && env["PATH_INFO"].to_s.start_with?(PATH)
      return reject(404, "canonical execution path required") unless env["PATH_INFO"] == PATH
      return reject(400, "query parameters forbidden") unless env.fetch("QUERY_STRING", "").empty?
      return reject(415, "application/json required") unless env["CONTENT_TYPE"].to_s.split(";").first == "application/json"
      length = env["CONTENT_LENGTH"].to_s
      return reject(411, "content length required") unless length.match?(/\A[0-9]{1,9}\z/)
      length = length.to_i
      return reject(413, "request too large") if length > LIMIT
      body = env.fetch("rack.input").read(length + 1).to_s
      return reject(400, "invalid body length") unless body.bytesize == length
      env["rack.input"] = StringIO.new(body)
      env["academy.execution.body_checked"] = true
      @app.call(env)
    end

    private

    def reject(status, message)
      body = JSON.generate(error: message)
      [status, {"content-type" => "application/json", "content-length" => body.bytesize.to_s}, [body]]
    end
  end
end
