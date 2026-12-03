# frozen_string_literal: true

module Academy
  # The host-side capture files are outside Isolate's file-size accounting.
  # Drain pipes throughout execution, retain only the configured byte prefix,
  # and report overflow even when the sandbox itself exits successfully.
  module BoundedOutput
    MAX_BYTES = 64 * 1024
    CHUNK_BYTES = 16 * 1024
    module_function

    def limit(kib)
      raise ArgumentError, "invalid output limit" unless kib.is_a?(Integer) && kib >= 0
      [kib * 1024, MAX_BYTES].min
    end

    def capture(command, stdin:, stdout:, stderr:, bytes:)
      raise ArgumentError, "invalid capture limit" unless bytes.is_a?(Integer) && bytes.between?(0, MAX_BYTES)
      files = []
      pipes = []
      pid = nil
      begin
        [stdout, stderr].compact.each do |path|
          file = File.open(path, File::WRONLY | File::NOFOLLOW | File::NONBLOCK)
          files << file
          info = file.stat
          raise "invalid capture file" unless info.file? && info.uid == Process.euid && (info.mode & 0o077).zero?
          file.binmode
          file.truncate(0)
          file.sync = true
          pipes << IO.pipe.map(&:binmode)
        end
        pid = Process.spawn("/bin/sh", "-c", command, in: stdin,
                            out: pipes[0][1], err: stderr ? pipes[1][1] : pipes[0][1])
        pipes.each { |_, writer| writer.close }
        streams = pipes.each_with_index.to_h { |(reader, _), i| [reader, [files[i], 0]] }
        overflow = false
        until streams.empty?
          ready = IO.select(streams.keys).first
          ready.each do |reader|
            chunk = reader.read_nonblock(CHUNK_BYTES, exception: false)
            next if chunk == :wait_readable
            if chunk.nil?
              reader.close
              streams.delete(reader)
              next
            end
            file, retained = streams.fetch(reader)
            keep = [bytes - retained, chunk.bytesize].min
            file.write(chunk.byteslice(0, keep)) if keep.positive?
            streams[reader][1] += keep
            overflow ||= keep < chunk.bytesize
          end
        end
        _, status = Process.wait2(pid)
        pid = nil
        [status, overflow]
      ensure
        pipes.flatten.each { |io| io.close unless io.closed? }
        files.each { |file| file.close unless file.closed? }
        Process.wait(pid) if pid
      end
    end
  end
end
